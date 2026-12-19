"""Disposable signed managed-update fixture server; bind IPv4 loopback only."""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import re
import socket
import time

CUT = 98304
VERS = {"1.5.0.6", "1.5.0.99"}
PART = re.compile(r"/part/(v1\.5\.0\.(?:6|99))/(tq-v2-[0-9a-f]{64}\.part-000)\Z")
FEED = re.compile(r"/feed/(1\.5\.0\.(?:6|99))\.(json|sig)\Z")


def serve(wire):
    wire = wire.resolve(strict=True)
    journal = wire / "requests.jsonl"
    journal.touch(exist_ok=False)
    state = {"checks": 0, "cut": False}

    def record(data):
        with journal.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(data, separators=(",", ":")) + "\n")
            stream.flush()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
                self.send_error(403)
                return
            if self.path == "/latest":
                state["checks"] += 1
                version = "1.5.0.6" if state["checks"] == 1 else "1.5.0.99"
                record({"kind": "latest", "version": version})
                body = json.dumps({"version": version}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            manifest = FEED.fullmatch(self.path)
            if manifest:
                ext = manifest[2]
                source = wire / (manifest[1] + "." + ext)
                if source.is_symlink() or not source.is_file() or source.stat().st_size > (32768 if ext == "json" else 8192):
                    self.send_error(404)
                    return
                body = source.read_bytes()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            part = PART.fullmatch(self.path)
            if not part:
                self.send_error(404)
                return
            source = wire / (part[1] + "-" + part[2])
            if source.is_symlink() or not source.is_file() or not 0 < source.stat().st_size <= 524288:
                self.send_error(404)
                return
            size = source.stat().st_size
            header = self.headers.get("Range", "")
            match = re.fullmatch(r"bytes=([0-9]{1,6})-", header)
            if header and (not match or int(match[1]) >= size):
                self.send_error(416)
                return
            start = int(match[1]) if header else 0
            corrupt = not state["cut"] and part[1] == "v1.5.0.99" and size > CUT and not header
            count = CUT if corrupt else size - start
            self.send_response(206 if header else 200)
            self.send_header("Content-Length", str(size - start))
            self.send_header("Content-Encoding", "identity")
            if header:
                self.send_header("Content-Range", f"bytes {start}-{size-1}/{size}")
            self.end_headers()
            written = 0
            with source.open("rb") as stream:
                stream.seek(start)
                while written < count:
                    block = stream.read(min(32768, count - written))
                    if not block:
                        break
                    written += self.wfile.write(block)
            self.wfile.flush()
            record({"kind": "part", "path": self.path, "range": header, "written": written})
            if corrupt:
                state["cut"] = True
                time.sleep(0.10)
                self.close_connection = True
                self.connection.shutdown(socket.SHUT_WR)

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        (wire / "port.txt").write_text(str(server.server_port), encoding="ascii")
        server.serve_forever()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wire", required=True, type=Path)
    args = parser.parse_args()
    serve(args.wire)
