"""Noon Partner API client — only the calls this project needs.

Authentication (Noon docs "Authenticating Your Requests"): a service-account JSON file
(private_key, key_id, project_code) signs an RS256 JWT, which is exchanged for a session cookie.

Safety: every request goes through `_call`, which allows only the endpoints listed in ALLOWED.
None of them changes seller data on Noon. CreateExport only asks Noon to prepare a report file.
The credentials are never printed or logged.
"""
from __future__ import annotations

import json
import time
import urllib.parse
import uuid
from dataclasses import dataclass
from typing import Any

import requests

BASE_URL = "https://noon-api-gateway.noon.partners"
USER_AGENT = "NoonSmartCostCatalog/1.0"

# (method, path) → why it is allowed. Anything else is refused before it leaves the machine.
LOGIN_PATH = "/identity/public/v1/api/login"
ALLOWED = {
    ("POST", LOGIN_PATH): "login (session cookie)",
    ("GET", "/impex/v1/export/category/list"): "list report types (read)",
    ("POST", "/impex/v1/export/create"): "ask Noon to prepare a report file (no seller data changes)",
    ("POST", "/impex/v1/export/status"): "report status + download link (read)",
    ("POST", "/content/v1/product/content/get"): "one product's content status: QC, missing attributes, errors (read)",
    ("POST", "/pricing/v1/pricing/get"): "active or not + price by Partner SKU, in the body (read)",
}
# (method, path prefix) → a partner SKU after it: one path segment, or two when the SKU itself has a "/"
# (e.g. 8700216564489/88). Read-only.
ALLOWED_PREFIXES = {
    ("GET", "/offer/v1/product/"): "one product's offers: live or not + Noon's reasons (read)",
}


def allowed(method: str, path: str) -> bool:
    if (method, path) in ALLOWED:
        return True
    for (m, prefix) in ALLOWED_PREFIXES:
        rest = path[len(prefix):] if path.startswith(prefix) else None
        if m == method and rest and rest.count("/") <= 1 and all(rest.split("/")) and ".." not in rest \
                and "?" not in rest and "#" not in rest:
            return True
    return False


class NoonError(RuntimeError):
    """Errors explained in Arabic, never containing the credentials."""


@dataclass
class NoonCredentials:
    private_key: str
    key_id: str
    project_code: str

    @classmethod
    def from_json(cls, text: str) -> "NoonCredentials":
        try:
            data = json.loads(text)
        except (TypeError, ValueError):
            raise NoonError("NOON_CREDENTIALS_JSON مش ملف JSON صحيح — انسخ محتوى ملف .json اللي نزل من نون كله") from None
        missing = [k for k in ("private_key", "key_id", "project_code") if not str(data.get(k) or "").strip()]
        if missing:
            raise NoonError(f"ملف مفتاح نون ناقص فيه: {', '.join(missing)}")
        return cls(data["private_key"], str(data["key_id"]), str(data["project_code"]))


class NoonClient:
    def __init__(self, creds: NoonCredentials, session: requests.Session | None = None, base_url: str = BASE_URL):
        self.creds = creds
        self.base_url = base_url.rstrip("/")
        self.session = session or requests.Session()
        self.session.headers.update({"User-Agent": USER_AGENT})
        self.calls: list[tuple[str, str]] = []

    # ------------------------------------------------------------------ low level
    def _jwt(self) -> str:
        import jwt  # PyJWT[crypto]
        try:
            return jwt.encode({"sub": self.creds.key_id, "iat": int(time.time()), "jti": str(uuid.uuid4())},
                              self.creds.private_key, algorithm="RS256")
        except Exception as exc:  # bad key format
            raise NoonError(f"تعذر توقيع طلب الدخول بالمفتاح ({type(exc).__name__}) — تأكد إن private_key منسوخ كامل") from None

    def _call(self, method: str, path: str, body: dict | None = None, _retry: bool = True) -> Any:
        if not allowed(method, path):
            raise NoonError(f"طلب غير مسموح في هذا المشروع: {method} {path}")
        self.calls.append((method, path))
        try:
            res = self.session.request(method, self.base_url + path, json=body, timeout=60)
        except requests.RequestException as exc:
            raise NoonError(f"تعذر الاتصال بنون: {type(exc).__name__}") from None
        if res.status_code == 401 and _retry and path != LOGIN_PATH:  # session ended during a long run → log in again once
            self.login()
            return self._call(method, path, body, _retry=False)
        if res.status_code >= 400:
            text = (res.text or "")[:300]
            hint = ""
            if res.status_code in (401, 403):
                hint = " — المفتاح مش شغال أو الصلاحية (Role) مش كفاية للتقارير"
            raise NoonError(f"نون رد بخطأ {res.status_code} على {path}{hint}: {text}")
        if not res.content:
            return {}
        try:
            return res.json()
        except ValueError:
            return {"raw": res.text[:500]}

    # ------------------------------------------------------------------ API
    def login(self) -> "NoonClient":
        self._call("POST", LOGIN_PATH,
                   {"token": self._jwt(), "default_project_code": self.creds.project_code})
        return self

    def export_categories(self) -> list[dict]:
        return self._call("GET", "/impex/v1/export/category/list").get("export_categories", [])

    def create_export(self, category: str, params: dict) -> str:
        out = self._call("POST", "/impex/v1/export/create", {"export_category_code": category, "params": params})
        code = out.get("export_code")
        if not code:
            raise NoonError(f"نون مارجّعش رقم للتقرير {category}: {str(out)[:200]}")
        return code

    def export_status(self, export_code: str) -> dict:
        return self._call("POST", "/impex/v1/export/status", {"export_code": export_code})

    def product_offers(self, partner_sku: str, slash_as_is: bool = False) -> dict:
        """Live or not in each country + Noon's reasons (offer_issues). A "/" inside the Partner SKU is sent
        encoded (%2F); with slash_as_is=True it is sent as it is (Noon answered 404 to the encoded form)."""
        return self._call("GET", "/offer/v1/product/" + urllib.parse.quote(partner_sku, safe="/" if slash_as_is else ""))

    def product_content(self, sku_parent: str) -> dict:
        """Content status: QC, missing / invalid attributes, content errors, image issues."""
        return self._call("POST", "/content/v1/product/content/get", {"sku_parent": sku_parent})

    def pricing_get(self, partner_skus: list[str]) -> list[dict]:
        """Active or not + price (Saudi) for Partner SKUs sent in the body — works for SKUs with "/" too."""
        out = self._call("POST", "/pricing/v1/pricing/get",
                         {"items": [{"partner_sku": p, "country_code": "sa"} for p in partner_skus]})
        return out.get("items", []) if isinstance(out, dict) else []

    def download(self, url: str) -> bytes:
        """The download link is a ready-made link from Noon; it is fetched without the session cookie."""
        try:
            res = requests.get(url, timeout=180, headers={"User-Agent": USER_AGENT})
        except requests.RequestException as exc:
            raise NoonError(f"تعذر تنزيل ملف التقرير: {type(exc).__name__}") from None
        if res.status_code >= 400:
            raise NoonError(f"تنزيل ملف التقرير رجّع {res.status_code}")
        return res.content
