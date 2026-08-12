#!/usr/bin/env python3
"""Preview server: HTTP/1.1, clean URLs, Vercel-style 404."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import sys

ROOT = Path(__file__).resolve().parent


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def log_message(self, fmt, *args):
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))
        sys.stderr.flush()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()

    def translate_path(self, path):
        raw = path.split("?", 1)[0]
        candidate = super().translate_path(path)
        if os.path.isdir(candidate):
            index = os.path.join(candidate, "index.html")
            if os.path.isfile(index):
                return index
        if not os.path.exists(candidate) and not raw.endswith("/"):
            html = ROOT / f"{raw.lstrip('/')}.html"
            if html.is_file():
                return str(html)
        return candidate

    def send_error(self, code, message=None, explain=None):
        if code == 404:
            not_found = ROOT / "404.html"
            if not_found.is_file():
                try:
                    body = not_found.read_bytes()
                    self.send_response(404)
                    self.send_header("Content-Type", "text/html; charset=utf-8")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    if self.command != "HEAD":
                        self.wfile.write(body)
                    return
                except OSError:
                    pass
        super().send_error(code, message, explain)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "4173"))
    httpd = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print("", flush=True)
    print(f"  ➜  Local:   http://localhost:{port}/", flush=True)
    print(f"  ➜  Network: http://0.0.0.0:{port}/", flush=True)
    print("", flush=True)
    httpd.serve_forever()
