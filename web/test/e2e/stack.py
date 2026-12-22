"""Serves the built site and stands in for Supabase: /rest/v1 → PostgREST, /auth/v1 → a test session for any password,
/functions/v1/<name> → the server function started on its own port (E2E_FUNCTIONS = {"name": port}), else 503.

    python3 stack.py <dist>          serve
    python3 stack.py --service-key   print a service-role key for the functions
"""
import base64, hashlib, hmac, http.server, json, os, sys, time, urllib.request, functools
SECRET = b"e2e-test-secret-e2e-test-secret-e2e-test-secret"
def b64(x): return base64.urlsafe_b64encode(x).rstrip(b"=").decode()
def sign(claims):
    h = b64(json.dumps({"alg": "HS256", "typ": "JWT"}).encode()); p = b64(json.dumps(claims).encode())
    return f"{h}.{p}.{b64(hmac.new(SECRET, f'{h}.{p}'.encode(), hashlib.sha256).digest())}"
def jwt(sub, email):
    return sign({"sub": sub, "email": email, "role": "authenticated", "aud": "authenticated", "exp": int(time.time()) + 86400})
if sys.argv[1] == "--service-key":
    print(sign({"role": "service_role", "iss": "e2e", "exp": int(time.time()) + 86400})); sys.exit(0)
DIST = sys.argv[1]
USERS = json.loads(os.environ["E2E_USERS"])   # email -> uuid
FUNCTIONS = json.loads(os.environ.get("E2E_FUNCTIONS") or "{}")
def user(sub, email): return {"id": sub, "aud": "authenticated", "role": "authenticated", "email": email, "app_metadata": {}, "user_metadata": {}, "created_at": "2026-12-01T00:00:00Z"}
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*"); self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET,POST,PATCH,DELETE,PUT,OPTIONS"); self.send_header("Access-Control-Expose-Headers", "*")
    def do_OPTIONS(self): self.send_response(204); self._cors(); self.end_headers()
    def _json(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code); self._cors(); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def _proxy(self, url=None):
        n = int(self.headers.get("Content-Length") or 0); body = self.rfile.read(n) if n else None
        url = url or "http://127.0.0.1:3300" + self.path[len("/rest/v1"):]
        hdr = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "content-length", "apikey", "connection", "accept-encoding")}
        auth = hdr.get("Authorization") or hdr.get("authorization") or ""
        if not auth.count(".") == 2: hdr.pop("Authorization", None); hdr.pop("authorization", None)   # the publishable key is not a JWT here
        req = urllib.request.Request(url, data=body, headers=hdr, method=self.command)
        try: r = urllib.request.urlopen(req); code, data, rh = r.status, r.read(), r.headers
        except urllib.error.HTTPError as e: code, data, rh = e.code, e.read(), e.headers
        self.send_response(code); self._cors()
        for k in ("Content-Type", "Content-Range", "Preference-Applied"):
            if rh.get(k): self.send_header(k, rh[k])
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def _auth(self):
        n = int(self.headers.get("Content-Length") or 0); body = json.loads(self.rfile.read(n) or b"{}") if n else {}
        if self.path.startswith("/auth/v1/token"):
            email = body.get("email") or (body.get("refresh_token") or "")[2:] or "admin@test"; sub = USERS.get(email)
            if not sub: return self._json(400, {"error": "invalid_grant", "error_description": "Invalid login credentials"})
            return self._json(200, {"access_token": jwt(sub, email), "token_type": "bearer", "expires_in": 86400, "expires_at": int(time.time()) + 86400, "refresh_token": "r-" + email, "user": user(sub, email)})
        if self.path.startswith("/auth/v1/user"):
            a = self.headers.get("Authorization", "").split(" ")[-1]
            try: p = json.loads(base64.urlsafe_b64decode(a.split(".")[1] + "=="))
            except Exception: return self._json(401, {"msg": "no session"})
            return self._json(200, user(p["sub"], p["email"]))
        if self.path.startswith("/auth/v1/logout"): return self._json(204, {})
        return self._json(200, {})
    def _route(self):
        if self.path.startswith("/rest/v1"): return self._proxy()
        if self.path.startswith("/auth/v1"): return self._auth()
        if self.path.startswith("/functions/v1/"):
            name = self.path[len("/functions/v1/"):].split("?")[0].split("/")[0]
            if name in FUNCTIONS:
                if self.command == "OPTIONS": return self.do_OPTIONS()
                return self._proxy(f"http://127.0.0.1:{FUNCTIONS[name]}/" + self.path.split(name, 1)[1].lstrip("/"))
            return self._json(503, {"error": f"the function {name} is not part of this test"})
        return None
    def do_GET(self):
        if self._route() is None: super().do_GET()
    def do_POST(self): self._route()
    def do_PATCH(self): self._route()
    def do_DELETE(self): self._route()
    def do_PUT(self): self._route()
http.server.ThreadingHTTPServer(("127.0.0.1", 4180), functools.partial(H, directory=DIST)).serve_forever()
