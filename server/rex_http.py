"""
[INPUT]: depends on Python stdlib (http.server, socketserver, json, os, urllib.parse), web_index.html path, and a RexPiPState instance
[OUTPUT]: exports ThreadingHTTPServer and make_handler() serving `/`, `/api/state`, `/api/target`, `/api/preview.png`, and Range-aware `/hls/*`
[POS]: HTTP transport layer for server/rex_pip_server.py
[PROTOCOL]: Update this header on change, then check AGENTS.md
"""

import http.server
import json
import os
import socketserver
import sys
from pathlib import Path
from typing import Any, Dict
from urllib.parse import urlparse


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(state: Any, web_index_html: Path):
    class RexPiPHandler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args: Any) -> None:
            if args and isinstance(args[0], str) and ("/hls/" in args[0] or "/api/preview.png" in args[0]):
                return
            sys.stdout.write(f"[HTTP] {self.address_string()} - {fmt % args}\n")
            sys.stdout.flush()

        def _send_cors(self) -> None:
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")

        def _send_json(self, obj: Dict[str, Any], code: int = 200) -> None:
            body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self._send_cors()
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_OPTIONS(self) -> None:
            self.send_response(204)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self) -> None:
            path = urlparse(self.path).path

            if path == "/" or path == "/index.html":
                if not web_index_html.exists():
                    self._send_json({"error": "web_index.html missing"}, 404)
                    return
                data = web_index_html.read_bytes()
                self.send_response(200)
                self._send_cors()
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return

            if path == "/api/state":
                self._send_json(state.get_public_state(self.headers.get("Host", "")))
                return

            if path == "/api/preview.png":
                if not state.preview_png.exists():
                    self._send_json({"error": "preview not ready"}, 404)
                    return
                try:
                    data = state.preview_png.read_bytes()
                except OSError:
                    self._send_json({"error": "read error"}, 404)
                    return
                self.send_response(200)
                self._send_cors()
                self.send_header("Content-Type", "image/png")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return

            if path.startswith("/hls/"):
                self._serve_hls(path)
                return

            self._send_json({"error": "not found"}, 404)

        def _serve_hls(self, path: str) -> None:
            rel = os.path.basename(path[len("/hls/") :])
            if not rel or "/" in rel or ".." in rel:
                self._send_json({"error": "invalid path"}, 400)
                return
            fpath = state.hls_dir / rel
            if not fpath.exists():
                self._send_json({"error": "segment not ready"}, 404)
                return
            try:
                data = fpath.read_bytes()
            except OSError:
                self._send_json({"error": "read error"}, 404)
                return

            ctype = (
                "application/vnd.apple.mpegurl"
                if rel.endswith(".m3u8")
                else "video/mp2t"
                if rel.endswith(".ts")
                else "application/octet-stream"
            )
            total = len(data)
            range_hdr = self.headers.get("Range")
            if range_hdr and range_hdr.startswith("bytes="):
                try:
                    spec = range_hdr[len("bytes=") :].split(",")[0].strip()
                    start_s, end_s = spec.split("-", 1)
                    start = int(start_s) if start_s else 0
                    end = int(end_s) if end_s else total - 1
                    end = min(end, total - 1)
                    if start > end or start >= total:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{total}")
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
                    chunk = data[start : end + 1]
                    self.send_response(206)
                    self._send_cors()
                    self.send_header("Content-Type", ctype)
                    self.send_header("Accept-Ranges", "bytes")
                    self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
                    self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
                    self.send_header("Content-Length", str(len(chunk)))
                    self.end_headers()
                    self.wfile.write(chunk)
                    return
                except Exception:
                    pass

            self.send_response(200)
            self._send_cors()
            self.send_header("Content-Type", ctype)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
            self.send_header("Content-Length", str(total))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self) -> None:
            path = urlparse(self.path).path
            length = int(self.headers.get("Content-Length") or "0")
            raw = self.rfile.read(length) if length > 0 else b"{}"
            try:
                body = json.loads(raw.decode("utf-8"))
            except Exception:
                self._send_json({"ok": False, "error": "invalid json"}, 400)
                return

            if path == "/api/target":
                self._send_json(state.update_config(body))
                return

            self._send_json({"error": "not found"}, 404)

    return RexPiPHandler
