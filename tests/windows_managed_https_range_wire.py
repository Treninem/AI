"""Short owned loopback fixture for the Godot managed Range - no public bind."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import socket
import sys
import time

DATA = b"c" * 32

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        if self.path != "/owned-fixture" or self.headers.get("Host", "") != f"127.0.0.1:{self.server.server_port}":
            self.send_error(404)
            return
        header = self.headers.get("Range")
        if header is None:
            self.send_response(200)
            self.send_header("Content-Length", str(len(DATA)))
            self.end_headers()
            self.wfile.write(DATA[:11])
            self.wfile.flush()
            time.sleep(.15)
            self.close_connection = True
            self.connection.shutdown(socket.SHUT_WR)
        elif header == "bytes=11-":
            self.send_response(206)
            self.send_header("Content-Length", "21")
            self.send_header("Content-Range", "bytes 11-31/32")
            self.end_headers()
            self.wfile.write(DATA[11:])
            self.wfile.flush()
        else:
            self.send_error(416)

with HTTPServer(("127.0.0.1", 0), Handler) as server:
    ready = Path(sys.argv[1])
    temp = ready.with_name(ready.name + ".pending")
    temp.write_text(str(server.server_port), encoding="ascii")
    temp.rename(ready)  # Publish only after closing the file, including on Windows.
    server.serve_forever()
