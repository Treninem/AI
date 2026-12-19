"""Contract for the *evidence* from a Windows update acceptance run.

This verifier does not start Windows or verify a signature. The synthetic rows
below test the receipt contract, not the updater. Collect native rows on a
disposable Windows runner/account (no real user profile), with a space in
install and profile paths. For 1.5.0.3 use the exact installed legacy app,
its discovery button and pinned release trust, never a fixture key or rewritten
endpoint. If a staged signed artifact cannot be discovered by that app without
publishing, leave step 1 unverified. Run the existing native helper and actual
HTTP resume runner separately; neither one proves this two-update chain.
"""

import ntpath
import re
import unittest
from copy import deepcopy


class InvalidUpdateEvidence(ValueError):
    pass


def require(condition, reason):
    if not condition:
        raise InvalidUpdateEvidence(reason)


def check_sha(value):
    return isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) is not None


def check_version(value):
    require(isinstance(value, str) and re.fullmatch(r"[0-9]+(?:\.[0-9]+){3}", value), "four-part version")
    return tuple(map(int, value.split(".")))


def windows_path(path):
    drive, tail = ntpath.splitdrive(path)
    require(re.fullmatch(r"[A-Za-z]:", drive) and tail.startswith("\\") and " " in tail
            and not {"..", "."}.intersection(tail.split("\\")), "absolute Windows path with spaces required")
    return ntpath.normcase(ntpath.normpath(path))


def check_snapshot(row, version):
    require(row["version"] == version, "running version must match expected version")
    for key in ("exe_sha256", "settings_sha256", "model_sha256"):
        require(check_sha(row[key]), "missing observed artifact digest")
    require(row["mode"] == "standby" and not row["job_launched"], "must return to standby without starting work")
    return row


def verify_resume_sweep(rows):
    require([r["percent"] for r in rows] == list(range(1, 100)), "resume requires every percent 1–99")
    for row in rows:
        total = row["asset_bytes"]
        cut = total * row["percent"] // 100
        require(total >= 100 and row["initial_body_bytes"] == cut, "wrong initial partial transfer")
        require(row["resume_range"] == f"bytes={cut}-" and row["resume_status"] == 206
                and row["resume_content_range"] == f"bytes {cut}-{total - 1}/{total}"
                and row["resumed_body_bytes"] == total - cut
                and row["final_sha256"] == row["expected_sha256"] and check_sha(row["expected_sha256"]),
                "resume restarted, yielded wrong bytes, or did not match the digest")


def verify_transfer(step):
    expected = step["selected"]
    require(expected and sum(1 for a in expected if a["kind"] == "app") == 1, "one selected app payload required")
    require(all(a["kind"] in {"app", "model"} and type(a["size"]) is int and a["size"] > 0
                and check_sha(a["sha256"]) for a in expected), "invalid selected artifact")
    events = step["http_body"]
    require(all(0 <= r["asset_index"] < len(expected) for r in events), "unexpected download scope")
    for i, asset in enumerate(expected):
        entries = [r for r in events if r["asset_index"] == i]
        require(entries and entries[0]["range_start"] == 0, "missing first body segment")
        cursor = 0
        for r in entries:
            require(type(r["bytes"]) is int and r["bytes"] > 0 and r["range_start"] == cursor,
                    "transfer restarted or skipped bytes")
            require(r["status"] == (200 if cursor == 0 else 206), "unexpected transfer response")
            cursor += r["bytes"]
        require(cursor == asset["size"], "number of transferred bytes must equal selected artifact sizes")
        require(step["verified_sha256"][i] == asset["sha256"], "downloaded bytes failed verification")


def validate_evidence(row):
    """Validate consistency only. A passing fixture is never native acceptance."""
    require(row["origin"] in {"synthetic_fixture", "disposable_windows_runner"}, "unknown evidence origin")
    install = windows_path(row["install_dir"])
    profile = windows_path(row["profile_dir"])
    require(install != profile and ntpath.commonpath([install, profile]) not in {install, profile},
            "install and disposable profile must be separate")
    require(row["os"] == "Windows" and row["profile_was_empty"], "requires empty disposable Windows profile")
    first, second = row["updates"]
    require(first["entry"] == "installed_discovery_button" and second["entry"] == "installed_discovery_button",
            "helper-only test does not exercise installed entry point")
    require(first["from"] == "1.5.0.3" and first["to"] == second["from"]
            and check_version(first["from"]) < check_version(first["to"]) < check_version(second["to"]),
            "required exact start and two increasing linked versions")
    require(first["scope"] == "full_zip_with_model" and second["scope"] == "component_only",
            "full transition and then component-only update required")
    require(first["bundled_model_bytes"] > 0 and second["bundled_model_bytes"] == 0
            and second["model_network_bytes"] == 0, "second update transferred the model again")
    for step in (first, second):
        require(step["signed_manifest"] == "verified_by_running_client", "client signature verification missing")
        require(step["legacy_manifest_readable"], "running client did not read the supported manifest")
        require(step["process_replaced"] and step["fresh_readiness"] and step["window_visible"],
                "replacement must launch and report fresh readiness")
        require(step["transaction_id"] and check_sha(step["package_sha256"]), "no transaction/artifact identity")
        verify_transfer(step)
    before = check_snapshot(row["before"], first["from"])
    middle = check_snapshot(first["after"], first["to"])
    after = check_snapshot(second["after"], second["to"])
    require(len({before["exe_sha256"], middle["exe_sha256"], after["exe_sha256"]}) == 3,
            "all three distinct executables must be observed")
    require(first["transaction_id"] != second["transaction_id"], "duplicate update transaction")
    require(before["settings_sha256"] == middle["settings_sha256"] == after["settings_sha256"],
            "disposable fixture settings changed")
    require(middle["model_sha256"] == after["model_sha256"], "component update changed the staged model")
    require(second["selected"] == [a for a in second["selected"] if a["kind"] == "app"], "second update selected model")
    refusal = row["refusals"]
    require(set(refusal) == {"bad_signature", "bad_scope", "stale_scope", "stale_readiness"},
            "all refusal classes need evidence")
    for key in refusal:
        case = refusal[key]
        require(case["rejected"] and not case["committed"] and case["before"] == case["after"],
                "refusal mutated install/profile: " + key)
        require(not case["payload_performed"] if key != "stale_readiness" else case["rollback_completed"],
                "unexpected payload for preflight failure or no rollback on stale readiness")
    rb = row["rollback"]
    require(rb["candidate_started"] and not rb["fresh_readiness"] and rb["old_process_restarted"]
            and rb["before"] == rb["after"] and rb["verified_payload_retained"], "rollback not proved")
    verify_resume_sweep(row["resume"])
    return row["origin"]


def synthetic_evidence():
    """Invented observations only: no files, packages, keys or host changes."""
    one, two, three, settings, model = (c * 64 for c in "123ab")
    snapshots = [
        {"version": v, "exe_sha256": h, "settings_sha256": settings, "model_sha256": model,
         "mode": "standby", "job_launched": False}
        for v, h in zip(("1.5.0.3", "1.5.0.4", "1.5.0.5"), (one, two, three))
    ]
    common = dict(entry="installed_discovery_button", signed_manifest="verified_by_running_client",
                  legacy_manifest_readable=True, process_replaced=True, fresh_readiness=True, window_visible=True)
    updates = []
    for i, (scope, bundled, size, digest) in enumerate((
        ("full_zip_with_model", 700, 1000, two), ("component_only", 0, 100, three),
    )):
        updates.append(dict(common, scope=scope, bundled_model_bytes=bundled, model_network_bytes=0,
                            transaction_id=f"fixture-{i}", package_sha256=digest, after=snapshots[i+1],
                            selected=[dict(kind="app", size=size, sha256=digest)], verified_sha256=[digest],
                            http_body=[dict(asset_index=0, range_start=0, status=200, bytes=size)],
                            **{"from": snapshots[i]["version"], "to": snapshots[i+1]["version"]}))
    return dict(origin="synthetic_fixture", os="Windows", install_dir=r"C:\Test Runner\Installed App",
                profile_dir=r"C:\Test Runner\Isolated Profile", profile_was_empty=True,
                before=snapshots[0], updates=updates, refusals={
                    k: dict(rejected=True, committed=False, before=snapshots[1], after=snapshots[1],
                            payload_performed=k == "stale_readiness", rollback_completed=k == "stale_readiness")
                    for k in ("bad_signature", "bad_scope", "stale_scope", "stale_readiness")},
                rollback=dict(candidate_started=True, fresh_readiness=False, old_process_restarted=True,
                              before=snapshots[1], after=snapshots[1], verified_payload_retained=True),
                resume=[dict(percent=p, asset_bytes=1000, initial_body_bytes=p*10,
                             resume_range=f"bytes={p*10}-", resume_status=206,
                             resume_content_range=f"bytes {p*10}-999/1000", resumed_body_bytes=1000-p*10,
                             final_sha256=three, expected_sha256=three) for p in range(1, 100)])


class WindowsTwoUpdateAcceptanceTest(unittest.TestCase):
    def test_synthetic_chain_is_not_native_acceptance(self):
        self.assertEqual(validate_evidence(synthetic_evidence()), "synthetic_fixture")

    def test_reject_incomplete_or_inconsistent_evidence(self):
        mutations = [
            ("step1 entry", lambda r: r["updates"][0].update(entry="updater_helper")),
            ("bad signature", lambda r: r["updates"][0].update(signed_manifest="unchecked")),
            ("step1 missing legacy manifest", lambda r: r["updates"][0].update(legacy_manifest_readable=False)),
            ("stale readiness", lambda r: r["updates"][1].update(fresh_readiness=False)),
            ("wrong step version", lambda r: r["updates"][1].update(**{"from": "1.5.0.2"})),
            ("duplicate transaction", lambda r: r["updates"][1].update(transaction_id=r["updates"][0]["transaction_id"])),
            ("second model requested", lambda r: r["updates"][1].update(model_network_bytes=1)),
            ("second model bundled", lambda r: r["updates"][1].update(bundled_model_bytes=1)),
            ("wrong received size", lambda r: r["updates"][1]["http_body"][0].update(bytes=99)),
            ("no resume at 99%", lambda r: r["resume"].pop()),
            ("restart at 21%", lambda r: r["resume"][20].update(resume_status=200)),
            ("wrong resume range", lambda r: r["resume"][19].update(resume_content_range="bytes 100-999/1000")),
            ("stale scope changed state", lambda r: r["refusals"]["stale_scope"].update(after=r["before"])),
            ("rollback did not restore old app", lambda r: r["rollback"].update(old_process_restarted=False)),
            ("same install/profile", lambda r: r.update(profile_dir=r["install_dir"])),
        ]
        for description, mutate in mutations:
            fixture = deepcopy(synthetic_evidence())
            with self.subTest(description=description):
                mutate(fixture)
                with self.assertRaises(InvalidUpdateEvidence):
                    validate_evidence(fixture)


if __name__ == "__main__":
    unittest.main()
