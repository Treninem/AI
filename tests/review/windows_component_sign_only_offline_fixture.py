"""Ephemeral simulation only. No Github calls, connectors, workflow or real-key input.

Run this with Python 3.11+, OpenSSL and an independently source-reviewed build/
copy of the existing Trenvoq unsigned release preflight. The synthetic authority
records here model a validated attestation result, not a way to accept self-claims.
Every signature is made with an ephemeral private key generated in this process.
"""
from argparse import ArgumentParser
import copy
from hashlib import sha256
from pathlib import Path
import tempfile
import json
import stat
import subprocess
import sys
import zipfile

GATES = frozenset({
    "stock04_regular_button", "stock04_interrupt_resume_profile", "native05_provider_activation",
    "native05_two_managed_generations", "native05_rollback_reject", "old_platform_policy",
})
SOURCE = "9" * 40
OLD_ASSETS = {"AuroraFox-Windows.zip": b"synthetic previous Windows", "AuroraFox-Android.apk": b"synthetic previous APK",
              "update.json": b'{"version":"1.5.0.2","fixture":true}'}
APP = "AuroraFox.exe"

def digest(data):
    return sha256(data).hexdigest()

def canonical(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True) + "\n").encode()

def need(value, detail):
    if not value:
        raise ValueError(detail)

def files(directory):
    need(directory.is_dir() and not directory.is_symlink(), "invalid synthetic directory")
    result = {}
    for p in directory.iterdir():
        need(p.is_file() and not p.is_symlink(), "nonregular fixture artifact")
        data = p.read_bytes()
        result[p.name] = {"size": len(data), "sha256": digest(data)}
    return result

def openssl(*args, expect_ok=True):
    p = subprocess.run(["openssl", *map(str, args)], capture_output=True, timeout=30)
    need((p.returncode == 0) is expect_ok, "synthetic OpenSSL result not as expected")
    return p.stdout

def public_pin(pub):
    return digest(openssl("pkey", "-pubin", "-in", pub, "-pubout", "-outform", "DER"))

def admit(review, proofs, archive, candidate, previous, public, preflight):
    """Fixture model of admissions AFTER verified independent provenance, no key."""
    need(review["kind"] == "synthetic_independent_owner_record"
         and review["reviewed_older_layout_effect"] == "no_new_generic_package_keep_prior",
         "missing required independent synthetic policy")
    need(public_pin(public) == review["pinned_public_der_sha256"], "wrong pinned public identity")
    need(digest(archive.read_bytes()) == review["exact_archive_digest"], "wrong immutable candidate archive")
    assets = review["exact_candidate_asset_table"]
    with zipfile.ZipFile(archive) as z:
        records = z.infolist()
        need(len(records) == len(assets) and {r.filename for r in records} == set(assets), "archive asset allowlist differs")
        for record in records:
            expected = assets[record.filename]
            need(not stat.S_ISLNK(record.external_attr >> 16) and expected["size"] == record.file_size <= 4 * 1024 * 1024,
                 "oversize, linked or unexpected archive member")
            need(digest(z.read(record)) == expected["sha256"], "archive member digest differs")
    need(files(candidate) == assets, "candidate bytes or allowlist differ")
    need(files(previous) == review["previous_asset_table"], "previous stable assets changed")
    need(set(proofs) == GATES, "required real one-click/product evidence missing")
    for gate, record in proofs.items():
        # These hashes stand in for proof rows already authenticated by a trusted
        # verifier. Production must not deserialize equivalent booleans from a
        # candidate's unauthenticated artifact and trust them.
        need(digest(canonical(record)) == review["independent_proof_digests"].get(gate),
             "gate evidence diverges from independent attestation")
        need(record["effective_mode"] == "required_real_route_simulated_for_fixture"
             and record["source"] == review["source"]
             and record["target_exe_sha256"] == review["target_exe_sha256"]
             and record["result"] == "verified", "fixture-only evidence cannot satisfy production gate policy")
    result = preflight.check(candidate / "update.json", candidate, review["source"],
                             review["golden04_inventory"], review["target_exe_sha256"])
    need(result["version"] == "1.5.0.5" and result["model_payload_bytes"] == 0
         and result["older_platforms"] == "no_new_generic_package"
         and not result["managed_v2_present"], "bootstrap scope differs")
    expected = {"update.json", *result["legacy_chunks"]}
    need(set(review["exact_candidate_asset_table"]) == expected, "non-allowlisted asset")
    return result["manifest_sha256"]

def stage_private_draft(draft, candidate, signature, expected_manifest, expected_assets, pub):
    """Local stand-in for private upload; no key input, no remote access."""
    need(files(candidate) == expected_assets, "bytes changed since approval")
    draft.mkdir(exist_ok=False)
    for name in sorted(expected_assets):
        with (draft / name).open("xb") as f:
            f.write((candidate / name).read_bytes())
    with (draft / "update.sig").open("xb") as f:
        f.write(signature)
    return verify_draft(draft, expected_manifest, expected_assets, pub)

def verify_draft(draft, expected_manifest, expected_assets, pub):
    got = files(draft)
    need(set(got) == set(expected_assets) | {"update.sig"}, "unexpected draft asset")
    need(all(got[k] == v for k, v in expected_assets.items()), "draft readback byte mismatch")
    need(got["update.json"]["sha256"] == expected_manifest, "wrong draft manifest")
    openssl("dgst", "-sha256", "-verify", pub, "-signature", draft / "update.sig", draft / "update.json")
    return digest(canonical(got))

def simulated_promotion(previous_snapshot, expected_previous, draft_table_digest, owner_approval):
    """Returns a fictional transition receipt only; it cannot change GitHub or local latest."""
    need(previous_snapshot == expected_previous, "previous latest changed before promotion")
    need(owner_approval == {"scope": "synthetic_separate_latest_approval",
                            "previous": expected_previous, "draft_table_sha256": draft_table_digest},
         "separate exact promotion authorization missing")
    return {"fixture_only": True, "would_promote": True, "network": False}

def rejected(callback, expected_error):
    try:
        callback()
    except (ValueError, FileExistsError) as e:
        need(expected_error in str(e), f"unexpected rejection: {e}")
        return
    raise AssertionError(f"unapproved fixture operation accepted: {expected_error}")

def make_zip(path, exe):
    with zipfile.ZipFile(path, "x") as z:
        z.writestr(APP, exe)
        z.writestr("core_runtime/engine/llama-server.exe", b"fixture engine - not distributed")
        z.writestr("core_runtime/engine/aurorafox-core.gguf", b"fixture marker - no weights")

def run(package, preflight):
    with tempfile.TemporaryDirectory(prefix="tq-signer-fixture-") as directory:
        root = Path(directory)
        old, nxt = root / "old.zip", root / "next.zip"
        next_exe = b"fixture target executable data (never execute)"
        make_zip(old, b"fixture old exe")
        make_zip(nxt, next_exe)
        generated = root / "generated"
        package.build_component_artifact(old, nxt, generated, base_version="1.5.0.4", target_version="1.5.0.5",
                                         base_commit="a"*40, target_commit=SOURCE, component_feed=True)
        candidate = root / "reviewed-input"
        candidate.mkdir()
        legacy = json.loads((generated / "component-feed.unsigned.json").read_bytes())
        raw = canonical({"schema_version": 2, "channel": "stable", "mandatory": False,
                         "version": "1.5.0.5", "windows_components": legacy})
        (candidate / "update.json").write_bytes(raw)
        for part in legacy["asset"]["parts"]:
            name = part["name"]
            (candidate / name).write_bytes((generated / name).read_bytes())
        archive = root / "synthetic-immutable-artifact.zip"
        with zipfile.ZipFile(archive, "x") as z:
            for path in sorted(candidate.iterdir()):
                z.write(path, path.name)
        previous = root / "previous-stable"
        previous.mkdir()
        for name, blob in OLD_ASSETS.items():
            (previous / name).write_bytes(blob)
        # Entirely synthetic key. The only private-key path is allocated here.
        key_path, pub = root / "fixture-only-key.pem", root / "fixture-only-pub.pem"
        openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", key_path)
        openssl("pkey", "-in", key_path, "-pubout", "-out", pub)
        proofs = {gate: {"effective_mode": "required_real_route_simulated_for_fixture",
                         "source": SOURCE, "target_exe_sha256": digest(next_exe), "result": "verified"}
                  for gate in GATES}
        review = {"kind": "synthetic_independent_owner_record",
                  "reviewed_older_layout_effect": "no_new_generic_package_keep_prior",
                  "source": SOURCE, "target_exe_sha256": digest(next_exe),
                  "golden04_inventory": legacy["descriptor"]["base_inventory_sha256"],
                  "pinned_public_der_sha256": public_pin(pub),
                  "exact_archive_digest": digest(archive.read_bytes()),
                  "exact_candidate_asset_table": files(candidate),
                  "previous_asset_table": files(previous),
                  "independent_proof_digests": {gate: digest(canonical(r)) for gate, r in proofs.items()}}
        validate = lambda r, p: admit(r, p, archive, candidate, previous, pub, preflight)
        missing = dict(proofs)
        del missing["stock04_regular_button"]
        rejected(lambda: validate(review, missing), "one-click")
        bad = copy.deepcopy(proofs)
        bad["stock04_regular_button"]["effective_mode"] = "fixture_only"
        rejected(lambda: validate(review, bad), "independent attestation")
        r = copy.deepcopy(review)
        r["independent_proof_digests"]["stock04_regular_button"] = digest(canonical(bad["stock04_regular_button"]))
        rejected(lambda: validate(r, bad), "fixture-only")
        rejected(lambda: validate(dict(review, pinned_public_der_sha256="0"*64), proofs), "pinned public")
        rejected(lambda: validate(dict(review, exact_archive_digest="0"*64), proofs), "archive")
        bad_archive = root / "synthetic-archive-with-wrong-content.zip"
        with zipfile.ZipFile(bad_archive, "x") as z:
            for path in sorted(candidate.iterdir()):
                data = path.read_bytes()
                if path.name == "update.json":
                    data = bytes([data[0] ^ 1]) + data[1:]
                z.writestr(path.name, data)
        poisoned_review = dict(review, exact_archive_digest=digest(bad_archive.read_bytes()))
        rejected(lambda: admit(poisoned_review, proofs, bad_archive, candidate, previous, pub, preflight),
                 "archive member digest")
        original = (previous / "AuroraFox-Android.apk").read_bytes()
        (previous / "AuroraFox-Android.apk").write_bytes(b"changed")
        rejected(lambda: validate(review, proofs), "previous stable")
        (previous / "AuroraFox-Android.apk").write_bytes(original)
        (candidate / "extra.ps1").write_text("candidate data; must not be executed")
        rejected(lambda: validate(review, proofs), "allowlist")
        (candidate / "extra.ps1").unlink()
        manifest_digest = validate(review, proofs)
        need(manifest_digest == digest(raw), "preflight recomputed manifest incorrectly")
        # No signature until all gates in this synthetic model pass. Only these
        # generated fixture bytes and the generated scratch RSA key are used.
        signature = openssl("dgst", "-sha256", "-sign", key_path, candidate / "update.json")
        key_path.unlink()
        expected_assets = review["exact_candidate_asset_table"]
        draft = root / "private-draft-stub"
        draft_digest = stage_private_draft(draft, candidate, signature, manifest_digest, expected_assets, pub)
        rejected(lambda: stage_private_draft(draft, candidate, signature, manifest_digest, expected_assets, pub), "File exists")
        (draft / "update.json").write_bytes(raw + b"\n")
        rejected(lambda: verify_draft(draft, manifest_digest, expected_assets, pub), "readback")
        openssl("dgst", "-sha256", "-verify", pub, "-signature", draft / "update.sig", draft / "update.json", expect_ok=False)
        (draft / "update.json").write_bytes(raw)
        need(verify_draft(draft, manifest_digest, expected_assets, pub) == draft_digest, "draft digest mismatch")
        newest = {"id": 1291, "tag": "v1.5.0.2", "asset_table_sha256": digest(canonical(files(previous)))}
        rejected(lambda: simulated_promotion(newest, newest, draft_digest, None), "separate exact")
        approval = {"scope": "synthetic_separate_latest_approval", "previous": newest, "draft_table_sha256": draft_digest}
        rejected(lambda: simulated_promotion(dict(newest, id=1292), newest, draft_digest, approval), "previous latest")
        rejected(lambda: simulated_promotion(newest, newest, "0"*64, approval), "separate exact")
        need(simulated_promotion(newest, newest, draft_digest, approval)["fixture_only"], "not a simulation")
    print("COMPONENT_RELEASE_SIGNER_OFFLINE_FIXTURE_OK fixture_only=true no_production_keys=true no_remote=true")

if __name__ == "__main__":
    p = ArgumentParser(description=__doc__)
    p.add_argument("--reviewed-build", type=Path, required=True, help="directory with the independently reviewed preflight helpers")
    a = p.parse_args()
    sys.path.insert(0, str(a.reviewed_build.resolve()))
    import windows_component_artifact
    import windows_release_publication_preflight
    run(windows_component_artifact, windows_release_publication_preflight)
