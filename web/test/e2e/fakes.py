"""Stand-ins on 127.0.0.1:4290 for what the server functions talk to outside our own server.

  POST /repos/<owner>/<repo>/actions/workflows/<file>/dispatches   GitHub: start a workflow → 204 (E2E_GITHUB_STATUS to change)
  POST /push/<anything>                                            a phone's push service → 201 (/push/gone/... → 410)
  GET  /calls                                                      everything received, for the test to read
  POST /reset                                                      forget it
"""
import http.server, json, os, threading
CALLS, LOCK = [], threading.Lock()


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def _send(self, code, obj=None):
        b = json.dumps(obj).encode() if obj is not None else b""
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        if self.path == "/calls":
            with LOCK: return self._send(200, CALLS)
        self._send(404, {})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0); body = self.rfile.read(n) if n else b""
        if self.path == "/reset":
            with LOCK: CALLS.clear()
            return self._send(200, {})
        call = {"path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}, "size": len(body)}
        if self.path.startswith("/repos/"):
            call["kind"] = "github"; call["workflow"] = self.path.split("/workflows/")[1].split("/")[0]
            call["body"] = json.loads(body or b"{}")
            with LOCK: CALLS.append(call)
            return self._send(int(os.environ.get("E2E_GITHUB_STATUS", "204")))
        if self.path.startswith("/push/"):
            call["kind"] = "push"; call["body_hex"] = body.hex()
            with LOCK: CALLS.append(call)
            return self._send(410 if self.path.startswith("/push/gone") else 201)
        self._send(404, {})


http.server.ThreadingHTTPServer(("127.0.0.1", 4290), H).serve_forever()
