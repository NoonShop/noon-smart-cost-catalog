"""Read-only Odoo client.

Supports the two external APIs Odoo offers:
  * JSON-RPC  (/jsonrpc, execute_kw)        — Odoo <= 19
  * JSON-2    (/json/2/<model>/<method>)    — Odoo >= 19

The protocol is chosen from the server version (or forced with ODOO_PROTOCOL).

Safety: only the methods in READ_ONLY_METHODS can ever be sent. There is no
code path that creates, writes or deletes anything in Odoo.
"""
from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Any

import requests

READ_ONLY_METHODS = frozenset({"fields_get", "search_read", "search_count"})


class OdooError(RuntimeError):
    """Raised for any Odoo / transport failure. Messages never contain the API key."""


class ReadOnlyViolation(OdooError):
    """Raised when code tries to call a method that is not on the read-only allowlist."""


@dataclass(frozen=True)
class OdooConfig:
    url: str
    db: str
    login: str
    api_key: str
    protocol: str = "auto"   # auto | jsonrpc | json2
    timeout: int = 60

    def __repr__(self) -> str:  # never print the key
        return f"OdooConfig(url={self.url!r}, db={self.db!r}, login={self.login!r}, protocol={self.protocol!r})"


class OdooClient:
    def __init__(self, config: OdooConfig, session: requests.Session | None = None):
        self.cfg = config
        self.base = config.url.rstrip("/")
        self.http = session or requests.Session()
        self.version_info: dict[str, Any] | None = None
        self.protocol: str | None = None
        self.uid: int | None = None

    # ------------------------------------------------------------------ transport
    def _post(self, path: str, payload: dict, headers: dict | None = None) -> Any:
        last_exc: Exception | None = None
        for attempt in range(3):
            try:
                resp = self.http.post(self.base + path, json=payload, headers=headers or {}, timeout=self.cfg.timeout)
            except requests.RequestException as exc:  # network: retry
                last_exc = exc
                time.sleep(2 * (attempt + 1))
                continue
            if resp.status_code >= 500 and attempt < 2:
                time.sleep(2 * (attempt + 1))
                continue
            return resp
        raise OdooError(f"تعذر الاتصال بـ Odoo ({path}): {type(last_exc).__name__}")

    def _jsonrpc(self, path: str, params: dict) -> Any:
        resp = self._post(path, {"jsonrpc": "2.0", "method": "call", "params": params, "id": 1})
        if resp.status_code != 200:
            raise OdooError(f"Odoo رد بـ HTTP {resp.status_code} على {path}")
        data = resp.json()
        if data.get("error"):
            err = data["error"]
            msg = (err.get("data") or {}).get("message") or err.get("message") or "unknown error"
            raise OdooError(f"خطأ من Odoo: {msg}")
        return data.get("result")

    # ------------------------------------------------------------------ setup
    def detect_version(self) -> dict[str, Any]:
        try:
            info = self._jsonrpc("/web/webclient/version_info", {})
        except OdooError:
            info = self._jsonrpc("/jsonrpc", {"service": "common", "method": "version", "args": []})
        if not isinstance(info, dict) or "server_version_info" not in info:
            raise OdooError("لم أستطع قراءة إصدار Odoo")
        self.version_info = info
        return info

    @property
    def major_version(self) -> int:
        if not self.version_info:
            self.detect_version()
        return int(self.version_info["server_version_info"][0])  # type: ignore[index]

    def connect(self) -> "OdooClient":
        self.detect_version()
        proto = self.cfg.protocol
        if proto == "auto":
            proto = "json2" if self.major_version >= 19 else "jsonrpc"
        if proto not in ("jsonrpc", "json2"):
            raise OdooError(f"بروتوكول غير معروف: {proto}")
        self.protocol = proto
        if proto == "jsonrpc":
            uid = self._jsonrpc("/jsonrpc", {
                "service": "common", "method": "authenticate",
                "args": [self.cfg.db, self.cfg.login, self.cfg.api_key, {}],
            })
            if not uid:
                raise OdooError("فشل تسجيل الدخول في Odoo: تأكد من اسم قاعدة البيانات والمستخدم والمفتاح")
            self.uid = int(uid)
        else:
            # JSON-2 authenticates every call with the key; verify it now with a harmless read.
            self.call("res.users", "search_count", domain=[["id", "=", -1]])
        return self

    # ------------------------------------------------------------------ calls
    def call(self, model: str, method: str, **kwargs: Any) -> Any:
        if method not in READ_ONLY_METHODS:
            raise ReadOnlyViolation(f"الطريقة {method!r} غير مسموحة — النظام يقرأ من Odoo فقط")
        if self.protocol is None:
            raise OdooError("connect() لازم يتنفذ الأول")

        if self.protocol == "jsonrpc":
            return self._jsonrpc("/jsonrpc", {
                "service": "object", "method": "execute_kw",
                "args": [self.cfg.db, self.uid, self.cfg.api_key, model, method, [], kwargs],
            })

        resp = self._post(f"/json/2/{model}/{method}", kwargs, headers={
            "Authorization": f"bearer {self.cfg.api_key}",
            "X-Odoo-Database": self.cfg.db,
        })
        if resp.status_code != 200:
            try:
                msg = resp.json().get("message") or resp.text[:200]
            except ValueError:
                msg = resp.text[:200]
            raise OdooError(f"خطأ من Odoo ({model}.{method}, HTTP {resp.status_code}): {msg}")
        return resp.json()

    # ------------------------------------------------------------------ helpers
    def fields_get(self, model: str) -> dict[str, dict]:
        return self.call(model, "fields_get", attributes=["string", "type", "relation", "required", "store"])

    def search_read(self, model: str, domain: list, fields: list[str], limit: int | None = None,
                    order: str | None = None) -> list[dict]:
        kwargs: dict[str, Any] = {"domain": domain, "fields": fields}
        if limit is not None:
            kwargs["limit"] = limit
        if order:
            kwargs["order"] = order
        return self.call(model, "search_read", **kwargs)

    def model_exists(self, model: str) -> bool:
        return bool(self.search_read("ir.model", [["model", "=", model]], ["model"], limit=1))
