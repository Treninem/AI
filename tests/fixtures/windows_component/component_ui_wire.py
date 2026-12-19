"""Disposable loopback feeder. Never use as a release/feed publisher."""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import re
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "build"))
import windows_component_artifact as package

APP = "AuroraFox.exe"
MODEL = "core_runtime/engine/aurorafox-core.gguf"
ENGINE = "core_runtime/engine/llama-server.exe"
PART = re.compile(r"TRENVOQ-AI-Windows-components\.zip\.chunk-[0-9]{3}\Z")

def manifest(base, target, out, commit):
    out.mkdir(parents=True, exist_ok=True)
    old = {name.lower(): {"path": name, **package._describe_file(base / name)}
           for name in (APP, ENGINE, MODEL)}
    assert old[MODEL]["sha256"] == "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
    new = {**old, APP.lower(): {"path": APP, **package._describe_file(target)}}
    assert new[APP.lower()]["sha256"] != old[APP.lower()]["sha256"]
    overlay = out / package.FEED_OVERLAY_NAME
    with zipfile.ZipFile(overlay, "x", compression=zipfile.ZIP_DEFLATED) as z:
        z.write(target, APP)
    summary = package._describe_file(overlay)
    d = {"schema": package.SCHEMA, "base_version":"1.5.0.4", "target_version":"1.5.0.5",
         "target_commit":commit, "base_inventory_sha256":package._inventory_digest(old),
         "target_inventory_sha256":package._inventory_digest(new),
         "files":[new[k] for k in sorted(new)], "overlay":summary}
    package._write_feed(out, overlay, d, old)
    w = json.loads((out / "component-feed.unsigned.json").read_text())
    package._write_json(out / "update.json", {
        "version":"1.5.0.5", "channel":"stable", "windows_components":w
    })

def serve(folder):
    m = json.loads((folder / "update.json").read_text())
    files = {r["name"]:r for r in m["windows_components"]["asset"]["parts"]}
    if not files or any(PART.fullmatch(n) is None for n in files):
        raise ValueError("Non-component content rejected")
    journal = folder / "wire.jsonl"
    journal.touch(exist_ok=False)
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            name = self.path.removeprefix("/")
            if name not in files:
                self.send_error(404)
                return
            p = folder / name
            count = files[name]["size"]
            if not p.is_file() or p.stat().st_size != count:
                self.send_error(404)
                return
            start = 0
            raw_range = self.headers.get("Range")
            if raw_range:
                m = re.fullmatch(r"bytes=([0-9]+)-", raw_range)
                if m is None or int(m.group(1)) >= count:
                    self.send_error(416)
                    return
                start = int(m.group(1))
            self.send_response(206 if raw_range else 200)
            self.send_header("Content-Type","application/octet-stream")
            self.send_header("Content-Length",str(count-start))
            if raw_range:
                self.send_header("Content-Range",f"bytes {start}-{count-1}/{count}")
            self.end_headers()
            written = 0
            with p.open("rb") as f:
                f.seek(start)
                while b := f.read(1024 * 1024):
                    written += self.wfile.write(b)
            with journal.open("a", encoding="utf-8") as j:
                j.write(json.dumps({"name":name,"start":start,"bytes":written})+"\n")
    with HTTPServer(("127.0.0.1",0), Handler) as server:
        (folder / "port.txt").write_text(str(server.server_port),encoding="ascii")
        server.serve_forever()

if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    sp=p.add_subparsers(dest="command", required=True)
    mp=sp.add_parser("manifest")
    for n in ("base","target","out"): mp.add_argument("--"+n,type=Path,required=True)
    mp.add_argument("--commit",required=True)
    ep=sp.add_parser("serve")
    ep.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    if a.command=="manifest": manifest(a.base,a.target,a.out,a.commit)
    else: serve(a.out)
