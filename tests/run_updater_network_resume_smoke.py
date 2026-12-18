"""Exercise the actual Godot update downloader via an isolated loopback fixture."""

import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import os
from pathlib import Path
import socket
import subprocess
import tempfile
from threading import Thread

ROOT = Path(__file__).resolve().parents[1]
PAYLOAD = hashlib.shake_256(b"trenvoq-update-network-fixture").digest(256 * 1024)
FIRST, SECOND = 160 * 1024, 220 * 1024


class Handler(BaseHTTPRequestHandler):
    def log_message(self, _format, *args):
        pass

    def do_GET(self):
        if self.path.startswith("/sweep/"):
            percent = int(self.path.rsplit("/", 1)[1])
            cut = len(PAYLOAD) * percent // 100
            received_range = self.headers.get("Range")
            self.server.sweep_requests.append((percent, received_range))
            if received_range is not None and received_range != f"bytes={cut}-":
                self.send_error(416)
                return
            start = cut if received_range else 0
            self.send_response(206 if received_range else 200)
            self.send_header("Content-Length", str(len(PAYLOAD) - start))
            if received_range:
                self.send_header("Content-Range", f"bytes {start}-{len(PAYLOAD)-1}/{len(PAYLOAD)}")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(PAYLOAD[start:] if received_range else PAYLOAD[:cut])
            self.wfile.flush()
            self.connection.shutdown(socket.SHUT_WR)
            return
        requests = self.server.fixture_requests
        requests.append((self.path, self.headers.get("Range")))
        step = len(requests)
        if step == 2:
            self.send_response(307)
            self.send_header("Location", "/asset")
            self.end_headers()
            return
        expected = {1: None, 3: f"bytes={FIRST}-", 4: f"bytes={SECOND}-", 5: f"bytes={SECOND}-"}
        if step not in expected or self.headers.get("Range") != expected[step]:
            self.send_error(416)
            return
        start = {1: 0, 3: FIRST, 4: SECOND, 5: SECOND}[step]
        end = {1: FIRST, 3: SECOND, 4: len(PAYLOAD), 5: len(PAYLOAD)}[step]
        self.send_response(200 if step == 1 else 206)
        self.send_header("Content-Length", str(len(PAYLOAD) - start))
        if step != 1:
            reported = start - 1 if step == 4 else start
            self.send_header("Content-Range", f"bytes {reported}-{len(PAYLOAD)-1}/{len(PAYLOAD)}")
        self.send_header("Connection", "close")
        self.end_headers()
        if step == 4:
            return  # the client must reject before touching the partial file
        self.wfile.write(PAYLOAD[start:end])
        self.wfile.flush()
        self.connection.shutdown(socket.SHUT_WR)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as profile, HTTPServer(("127.0.0.1", 0), Handler) as server:
        server.fixture_requests = []
        server.sweep_requests = []
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            env = dict(os.environ, XDG_DATA_HOME=profile, XDG_CONFIG_HOME=profile, APPDATA=profile,
                       TRENVOQ_UPDATE_FIXTURE_PORT=str(server.server_port),
                       TRENVOQ_UPDATE_FIXTURE_SHA256=hashlib.sha256(PAYLOAD).hexdigest())
            result = subprocess.run([str(args.godot.resolve()), "--headless", "--path", str(ROOT),
                                     "--script", "tests/updater_network_resume_smoke.gd"],
                                    capture_output=True, timeout=50, env=env)
        finally:
            server.shutdown()
            thread.join()
        print(result.stdout.decode("utf-8", errors="replace"), end="")
        print(result.stderr.decode("utf-8", errors="replace"), end="")
        expected = [("/part", None), ("/part", f"bytes={FIRST}-"), ("/asset", f"bytes={FIRST}-"),
                    ("/part", f"bytes={SECOND}-"), ("/part", f"bytes={SECOND}-")]
        sweep_expected = [(p, value) for p in range(1, 100)
                          for value in (None, f"bytes={len(PAYLOAD) * p // 100}-")]
        print(f"observed_requests={server.fixture_requests}; sweep_attempts={len(server.sweep_requests)}")
        return 0 if (result.returncode == 0 and b"TRENVOQ_UPDATE_NETWORK_RESUME_OK" in result.stdout
                     and server.fixture_requests == expected and server.sweep_requests == sweep_expected) else 1


if __name__ == "__main__":
    raise SystemExit(main())
