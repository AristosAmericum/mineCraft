#!/usr/bin/env python3
"""One-purpose receiver: accepts POSTed diag reports on :8124, appends to a file."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import datetime

OUT = "/Users/user/Developer/mineCraft/diag-reports.txt"


class H(BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        data = self.rfile.read(min(n, 1_000_000))
        stamp = datetime.datetime.now().isoformat()
        with open(OUT, "ab") as f:
            f.write(f"\n===== report {stamp} from {self.client_address[0]} =====\n".encode())
            f.write(data)
            f.write(b"\n===== end =====\n")
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, *a):
        pass


HTTPServer(("0.0.0.0", 8124), H).serve_forever()
