#!/usr/bin/env python3
"""Serve the Flutter release build (build/web).

Environment:
  PORT        port to listen on (default 4200)
  HOST        address to bind (default 127.0.0.1). Keep it on 127.0.0.1 and put nginx
              (HTTPS) in front; see deploy/nginx-cageapp.conf. Only set HOST=0.0.0.0
              if you really mean to expose plain HTTP to the network.
  API_ORIGIN  backend the app talks to (default https://infcage.3core21.com); allowed in the CSP.
"""
import base64
import hashlib
import os
import re
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "build", "web")
PORT = int(os.environ.get("PORT", "4200"))
HOST = os.environ.get("HOST", "127.0.0.1")
API_ORIGIN = os.environ.get("API_ORIGIN", "https://infcage.3core21.com").rstrip("/")
API_WS_ORIGIN = "wss://" + urlsplit(API_ORIGIN).netloc

_INLINE_SCRIPT_RE = re.compile(r"<script(?![^>]*\bsrc\s*=)[^>]*>(.*?)</script>", re.S | re.I)
_csp_cache = {"mtime": None, "value": None}


def _inline_script_hashes():
    """CSP hashes for the inline <script> blocks in index.html.

    scripts/cache-bust-web.sh rewrites the inline script on every build, so the hash is
    computed from the file actually being served (and recomputed when it changes).
    """
    index = os.path.join(ROOT, "index.html")
    try:
        with open(index, "rb") as f:
            html = f.read().decode("utf-8")
    except OSError:
        return []
    hashes = []
    for body in _INLINE_SCRIPT_RE.findall(html):
        digest = hashlib.sha256(body.encode("utf-8")).digest()
        hashes.append("'sha256-%s'" % base64.b64encode(digest).decode("ascii"))
    return hashes


def content_security_policy():
    index = os.path.join(ROOT, "index.html")
    try:
        mtime = os.path.getmtime(index)
    except OSError:
        mtime = None
    if _csp_cache["mtime"] != mtime or _csp_cache["value"] is None:
        script_src = ["'self'", "'wasm-unsafe-eval'", "https://www.gstatic.com"] + _inline_script_hashes()
        _csp_cache["value"] = "; ".join([
            "default-src 'self'",
            "script-src " + " ".join(script_src),
            # Flutter injects <style> elements at runtime.
            "style-src 'self' 'unsafe-inline'",
            "connect-src 'self' %s %s https://www.gstatic.com https://fonts.gstatic.com https://fonts.googleapis.com"
            % (API_ORIGIN, API_WS_ORIGIN),
            "font-src 'self' data: https://fonts.gstatic.com",
            "img-src 'self' data: blob:",
            "worker-src 'self' blob:",
            "manifest-src 'self'",
            "object-src 'none'",
            "base-uri 'self'",
            "form-action 'self'",
            "frame-ancestors 'none'",
        ])
        _csp_cache["mtime"] = mtime
    return _csp_cache["value"]


class Handler(SimpleHTTPRequestHandler):
    # Don't advertise the Python version.
    server_version = "web"
    sys_version = ""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".js": "text/javascript",
        ".mjs": "text/javascript",
        ".wasm": "application/wasm",
        ".json": "application/json",
        ".otf": "font/otf",
        ".ttf": "font/ttf",
        ".woff": "font/woff",
        ".woff2": "font/woff2",
    }

    def end_headers(self):
        # Flutter web filenames aren't content-hashed, so always revalidate
        # (unchanged files still come back as a cheap 304 via Last-Modified).
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Security-Policy", content_security_policy())
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        super().end_headers()

    def do_GET(self):
        req_path = self.path.split("?", 1)[0]
        fs_path = self.translate_path(req_path)
        if not os.path.isfile(fs_path):
            self.path = "/index.html"
        return super().do_GET()

    def log_message(self, fmt, *args):
        print("[%s] %s" % (self.log_date_time_string(), fmt % args))


if __name__ == "__main__":
    if not os.path.isdir(ROOT):
        raise SystemExit("Missing %s — run: flutter pub get && flutter build web --release" % ROOT)
    httpd = ThreadingHTTPServer((HOST, PORT), Handler)
    print("Serving Flutter web on http://%s:%s from %s" % (HOST, PORT, ROOT))
    httpd.serve_forever()
