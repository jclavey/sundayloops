#!/usr/bin/env python3
"""Serves the spike on http://localhost:8123 (WebGPU needs a secure context;
localhost counts) and saves what pages POST to results/<name>."""
import http.server, os, sys

ROOT = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(ROOT, "results")

class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=ROOT, **k)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def do_POST(self):
        name = self.path.split("/results/", 1)[-1]
        if "/results/" not in self.path or ".." in name:
            self.send_error(404); return
        path = os.path.join(RESULTS, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(self.rfile.read(int(self.headers["Content-Length"])))
        self.send_response(204); self.end_headers()

    def log_message(self, fmt, *args):
        if self.command == "POST": sys.stderr.write("saved %s\n" % self.path)

# serve.py [port] [host]: host 0.0.0.0 makes it reachable from other machines.
port = int(sys.argv[1]) if len(sys.argv) > 1 else 8123
host = sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1"
print(f"Serving {ROOT} on http://{host}:{port}", flush=True)
http.server.ThreadingHTTPServer((host, port), Handler).serve_forever()
