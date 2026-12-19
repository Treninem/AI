"""Simulate publisher retention without GitHub access or an upload."""
import copy
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "build"))
from windows_managed_release_plan import plan_references

def main():
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        (root / "api").mkdir()
        (root / "computer").mkdir()
        files = {"AuroraFox.exe": b"old app", "api/install_api.ps1": b"maint a", "computer/install_computer.ps1": b"maint b"}
        for path, data in files.items():
            (root / path).write_bytes(data)
        first = plan_references("1.5.0.6", "a" * 40, root, {})
        assert len(first["upload"]) == 3 and not first["retain"]
        descriptors = first["manifest"]["windows_managed"]
        historical = {r["sha256"]: {**descriptors["blobs"][r["sha256"]], "immutable": True, "size": r["size"]}
                      for r in descriptors["managed_files"] if r["path"] != "AuroraFox.exe"}
        (root / "AuroraFox.exe").write_bytes(b"latest app")
        out = plan_references("1.5.0.99", "b" * 40, root, historical)
        assert [x["managed_path"] for x in out["upload"].values()] == ["AuroraFox.exe"]
        assert out["retain"] == {k: "v1.5.0.6" for k in historical}
        rows = out["manifest"]["windows_managed"]
        assert len(rows["managed_files"]) == 3
        assert all(rows["blobs"][k]["parts"] == historical[k]["parts"] for k in historical)

        for mode in ("immutable", "future", "url", "hash"):
            bad = copy.deepcopy(historical)
            row = next(iter(bad.values()))
            if mode == "immutable":
                row["immutable"] = False
            elif mode == "future":
                row["release_ref"] = "v1.5.0.100"
            elif mode == "url":
                row["parts"][0]["url"] = "https://example.invalid/x"
            else:
                row["parts"][0]["sha256"] = "0" * 64
            try:
                plan_references("1.5.0.99", "b" * 40, root, bad)
            except ValueError:
                pass
            else:
                raise RuntimeError(f"unverified retention accepted: {mode}")

        (root / "computer/install_computer.ps1").write_bytes(files["api/install_api.ps1"])
        rows = plan_references("1.5.0.99", "b" * 40, root, historical)["manifest"]["windows_managed"]
        assert len(rows["managed_files"]) == 3 and len(rows["blobs"]) == 2
        (root / "computer/install_computer.ps1").unlink()
        try:
            plan_references("1.5.0.99", "b" * 40, root, historical)
        except ValueError:
            pass
        else:
            raise RuntimeError("missing package file accepted")
    print("WINDOWS_MANAGED_RELEASE_PLAN_OK uploads=1 retained=2 deduplicated=true invalid_reuse_rejected=true")

if __name__ == "__main__":
    main()
