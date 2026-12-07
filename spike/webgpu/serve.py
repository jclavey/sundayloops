#!/usr/bin/env python3
"""Serves the spike on http://localhost:8123 (WebGPU needs a secure context;
localhost counts) and saves what pages POST to results/<name>.

With --https it serves over TLS with certs/server.crt, signed by the local CA
in certs/ (for the iPad, which has no way to treat plain HTTP as secure).
/ca.crt serves that CA's certificate, to install on the device. Nothing else
in certs/ is ever served: it holds the private keys."""
import http.server, os, ssl, sys

ROOT = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(ROOT, "results")

class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=ROOT, **k)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/ca.crt":
            data = open(os.path.join(ROOT, "certs", "ca.crt"), "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "application/x-x509-ca-cert")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers(); self.wfile.write(data); return
        if path.startswith("/certs") or path.endswith((".key", ".csr", ".srl")) or ".." in path:
            self.send_error(404); return
        super().do_GET()

    def do_HEAD(self):
        self.send_error(405)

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

# serve.py [port] [host] [--https]: host 0.0.0.0 makes it reachable from other machines.
args = [a for a in sys.argv[1:] if a != "--https"]
https = "--https" in sys.argv
port = int(args[0]) if args else 8123
host = args[1] if len(args) > 1 else "127.0.0.1"
server = http.server.ThreadingHTTPServer((host, port), Handler)
if https:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(os.path.join(ROOT, "certs", "server.crt"), os.path.join(ROOT, "certs", "server.key"))
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
print(f"Serving {ROOT} on {'https' if https else 'http'}://{host}:{port}", flush=True)
server.serve_forever()
