"""Plan unsigned managed-file references; no upload, GitHub access, or signing."""
from hashlib import sha256
import re

SCHEMA = "trenvoq.windows.managed.v2"
LAYOUT = "trenvoq.windows.managed-core.v1"
ROOT = "https://github.com/Treninem/AI/releases/download/"
COMPAT = (1, 5, 0, 5)
PART = 16 * 1024 * 1024
MAX_TOTAL = 272 * 1024 * 1024
MAX_REVIEWED = 4096
POLICY = {"AuroraFox.exe": 256 * 1024 * 1024,
          "api/install_api.ps1": 8 * 1024 * 1024,
          "computer/install_computer.ps1": 8 * 1024 * 1024}
VERSION = re.compile(r"(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){3}")
HEX = re.compile(r"[0-9a-f]{64}")

def require(ok, message):
    if not ok:
        raise ValueError(message)

def version(raw):
    require(isinstance(raw, str) and VERSION.fullmatch(raw), "invalid version")
    return tuple(map(int, raw.split(".")))

def content_rows(path, cap):
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= cap, "invalid staged app leaf")
    whole = sha256()
    parts = []
    size = 0
    with path.open("rb") as stream:
        while block := stream.read(PART):
            size += len(block)
            require(size <= cap, "staged app leaf exceeds file limit")
            whole.update(block)
            parts.append((len(block), sha256(block).hexdigest()))
    require(size > 0 and size == path.stat().st_size, "staged app leaf moved during inspection")
    return whole.hexdigest(), size, parts

def plan_references(latest, commit, stage, reviewed_catalog, minimum="1.5.0.5"):
    """Caller supplies only existing *verified immutable release* records.

    Catalog entries come from a separately audited same-repo historical release
    inventory; do not construct catalog proof from this target manifest.
    The returned upload items prescribe expected bytes; their consumer must
    re-hash managed source bytes before uploading. This function never uploads.
    """
    top = version(latest)
    require(top > COMPAT and COMPAT <= version(minimum) < top, "invalid cumulative target or minimum")
    require(isinstance(commit, str) and re.fullmatch(r"[a-f0-9]{40}", commit), "require exact target commit")
    require(isinstance(reviewed_catalog, dict) and len(reviewed_catalog) <= MAX_REVIEWED, "invalid reviewed catalog size")
    require(stage.is_dir() and not stage.is_symlink() and not any((stage / d).is_symlink() for d in ("api", "computer")), "invalid staging tree")
    rows, blobs, uploads, retained = [], {}, {}, {}
    total = 0
    for name in sorted(POLICY):
        digest, size, parts = content_rows(stage / name, POLICY[name])
        total += size
        require(total <= MAX_TOTAL, "managed aggregate exceeds byte cap")
        rows.append({"path": name, "sha256": digest, "size": size})
        if digest in blobs:
            continue
        if digest in reviewed_catalog:
            historical = reviewed_catalog[digest]
            require(isinstance(historical, dict) and set(historical) == {"immutable", "release_ref", "size", "parts"}
                    and historical["immutable"] is True and historical["size"] == size, "historical blob is not verified/immutable")
            ref = historical["release_ref"]
            require(isinstance(ref, str) and ref.startswith("v") and version(ref[1:]) < top, "historical blob must precede latest")
        else:
            historical = None
            ref = "v" + latest
        descriptors = []
        for i, (n, sha) in enumerate(parts):
            filename = f"tq-v2-{digest}.part-{i:03d}"
            descriptors.append({"name": filename, "url": ROOT + ref + "/" + filename, "size": n, "sha256": sha})
        if historical is not None:
            require(historical["parts"] == descriptors, "historical part mismatch; do not silently re-upload")
            retained[digest] = ref
        else:
            uploads[digest] = {"managed_path": name, "size": size, "sha256": digest, "parts": descriptors}
        blobs[digest] = {"release_ref": ref, "parts": descriptors}
    return {"manifest": {"schema_version": 2, "channel": "stable", "version": latest, "mandatory": False,
        "windows_managed": {"schema": SCHEMA, "target_version": latest, "target_commit": commit,
        "min_compatible_version": minimum, "layout": LAYOUT, "managed_files": rows, "blobs": blobs}},
        "upload": uploads, "retain": retained}
