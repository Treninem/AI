"""Run with the path to Godot; starts only a synthetic loopback fixture."""
import json
import os
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

posts = []


class Fixture(BaseHTTPRequestHandler):
    def answer(self, data):
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path != "/api/tags":
            return self.send_error(404)
        self.answer({"models": [
            {"name": "fixture:q4", "digest": "fixture-digest", "size": 1},
            {"name": "qwen3:8b", "digest": "wrong-digest", "size": 5225374496},
        ]})

    def do_POST(self):
        if self.path != "/api/chat":
            return self.send_error(404)
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        posts.append(payload)
        self.answer({"message": {"content": "synthetic optional result"}})


def main():
    root = Path(__file__).resolve().parents[1]
    godot = str(Path(sys.argv[1]).resolve())
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory() as data:
        env = os.environ | {
            "AURORA_TEST_OLLAMA_LOOPBACK": f"http://127.0.0.1:{server.server_port}",
            "XDG_DATA_HOME": data,
            "XDG_CONFIG_HOME": data,
        }
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            subprocess.run(
                [godot, "--headless", "--path", str(root), "--script", "res://tests/ollama_optional_toggle_fixture.gd"],
                env=env, check=True, timeout=30,
            )
        finally:
            server.shutdown()
    assert len(posts) == 2, posts
    assert posts[0]["model"] == "fixture:q4"
    assert posts[0]["messages"] == [{"role": "user", "content": "synthetic explicit route"}]
    assert posts[1]["model"] == "fixture:q4"
    assert posts[1]["keep_alive"] == 0
    assert posts[1]["messages"] == [{"role": "user", "content": "synthetic UI question only"}]
    print("OLLAMA_LOOPBACK_EXPLICIT_ONLY_POSTS_PASS")


if __name__ == "__main__":
    main()
