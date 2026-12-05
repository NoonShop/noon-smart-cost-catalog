"""Noon client + discovery against an in-memory Noon (no network)."""
from __future__ import annotations

import datetime as dt
import io
import json

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from noon_catalog import noon_discovery as nd
from noon_catalog.noon_client import ALLOWED, NoonClient, NoonCredentials, NoonError


def _key() -> str:
    k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    return k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                           serialization.NoEncryption()).decode()


CREDS = NoonCredentials(_key(), "kid-1", "PRJ1")


class Res:
    def __init__(self, status=200, body=None, content=b""):
        self.status_code = status
        self._body = body
        self.content = content or (json.dumps(body).encode() if body is not None else b"")
        self.text = self.content.decode(errors="replace")

    def json(self):
        return self._body


class FakeNoon:
    """Implements login + Impex the way the docs describe."""

    def __init__(self):
        self.headers = {}
        self.requests = []
        self.exports = {}
        self.logged_in = False
        self.busy = {}          # category → export still being prepared (Noon allows one at a time)
        self.busy_refusals = 0

    def request(self, method, url, json=None, timeout=None):
        path = url.split("noon.partners", 1)[1]
        self.requests.append((method, path, json))
        if path == "/identity/public/v1/api/login":
            assert json["default_project_code"] == "PRJ1" and json["token"].count(".") == 2
            self.logged_in = True
            return Res(body={})
        assert self.logged_in
        if path == "/impex/v1/export/category/list":
            return Res(body={"export_categories": [
                {"export_category_code": "noon_catalog_catalogexport", "params": {"fields": {"country": {"required": True}, "brand_code": {"required": False}, "noon_status": {"required": True}}}},
                {"export_category_code": "noon_catalog_reports_productviewsandsalesdata", "params": {"fields": {"lang": {"required": True}, "country": {"required": True}, "to_date": {"required": True}, "from_date": {"required": True}}}},
                {"export_category_code": "finance_broken", "params": {"fields": {}}},
                {"export_category_code": "noon_financeweb_invoicesandcreditnotes", "params": {"fields": {"start_date": {"required": True}, "end_date": {"required": True}, "contract_order_nrs": {"required": True}}}},
                {"export_category_code": "fbn_inventoryv2_aging", "params": {"fields": {"sku": {"required": False}}}},
            ]})
        if path == "/impex/v1/export/create":
            if json["export_category_code"] == "finance_broken":
                return Res(400, body={"message": "not allowed"})
            if json["params"].get("noon_status") == "all":     # Noon wants another value → next guess
                return Res(400, body={"error": {"code": "INVALID_ARGUMENT", "message": "bad noon_status"}})
            assert "brand_code" not in json["params"], "optional fields are left out"
            cat = json["export_category_code"]
            if self.busy.get(cat):
                self.busy_refusals += 1
                return Res(400, body={"error": {"code": "INVALID_ARGUMENT",
                                                "message": "AssertionError('Export is already running. Cannot start a new one.')"}})
            code = f"EX{len(self.exports) + 1}"
            self.exports[code] = json
            self.busy[cat] = code
            return Res(body={"export_code": code})
        if path == "/impex/v1/export/status":
            cat = self.exports[json["export_code"]]["export_category_code"]
            if self.busy.get(cat) == json["export_code"]:
                self.busy[cat] = None
            return Res(body={"export_code": json["export_code"], "export_status": "COMPLETE",
                             "download_url": f"https://files.example/{json['export_code']}"})
        raise AssertionError(path)


def _csv(params) -> bytes:
    if "from_date" in params:
        start = dt.date.fromisoformat(params["from_date"])
        if (dt.date(2026, 11, 30) - start).days > 400:      # Noon keeps ~1 year in this fake
            return "sku,date,units_sold,views\n".encode()
        return f"sku,date,units_sold,views\nN1,{params['from_date']},3,40\nN2,{params['to_date']},1,9\n".encode()
    return "﻿sku,partner_sku,title,status,price\nN1,P1,Item 1,live,10\nN2,P2,Item 2,live,12\nN2,P2,Item 2,live,12\n".encode()


@pytest.fixture()
def client(monkeypatch):
    fake = FakeNoon()
    c = NoonClient(CREDS, session=fake)
    monkeypatch.setattr(nd.time, "sleep", lambda s: None)
    monkeypatch.setattr(c, "download", lambda url: _csv(fake.exports[url.rsplit("/", 1)[1]]["params"]))
    return c, fake


def test_only_allowed_endpoints(client):
    c, fake = client
    with pytest.raises(NoonError, match="غير مسموح"):
        c._call("POST", "/stock/v1/update", {})
    assert not fake.requests, "refused before sending"
    assert all(m in ("GET", "POST") for m, _ in ALLOWED)
    assert not any("update" in p or "delete" in p for _, p in ALLOWED)


def test_credentials_errors():
    with pytest.raises(NoonError, match="JSON"):
        NoonCredentials.from_json("not json")
    with pytest.raises(NoonError, match="private_key"):
        NoonCredentials.from_json('{"key_id": "x", "project_code": "y"}')


def test_discovery(client):
    c, fake = client
    report = nd.discover(c.login(), today=dt.date(2026, 11, 30), skip={"fbn_inventoryv2_aging"})
    cats = {e["code"]: e for e in report["categories"]}
    cat = cats["noon_catalog_catalogexport"]
    assert cat["main"]["params"] == {"country": "sa", "noon_status": "live"}, "second guess accepted"
    assert cat["main"]["rejected_tries"][0]["params"]["noon_status"] == "all"
    assert cat["main"]["columns"] == ["sku", "partner_sku", "title", "status", "price"], "BOM removed"
    assert cat["main"]["row_count"] == 3 and cat["main"]["distinct"]["sku"] == 2
    assert not cat["dated"] and cat["depth"] == []
    assert [p["label"] for p in cat["status_probes"]] == ["status_live", "status_active", "status_inactive", "status_not_live"]
    assert all(p.get("row_count") == 3 for p in cat["status_probes"])
    assert fake.busy_refusals == 0, "one export per report type at a time"

    sales = cats["noon_catalog_reports_productviewsandsalesdata"]
    assert sales["dated"] and sales["main"]["params"]["from_date"] == "2026-11-23" and sales["main"]["params"]["lang"] == "en"
    assert sales["main"]["date_ranges"]["date"] == ["2026-11-23", "2026-11-29"], "main window ends yesterday"
    assert [r["label"] for r in sales["depth"]] == ["depth_180", "depth_365", "depth_730", "depth_1095"]
    assert sales["oldest_probe_with_data_days"] == 365
    assert all("sample" not in r for r in sales["depth"])

    assert "not allowed" in cats["finance_broken"]["main"]["error"]
    assert "contract_order_nrs" in cats["noon_financeweb_invoicesandcreditnotes"]["main"]["skipped"]
    assert cats["fbn_inventoryv2_aging"]["main"]["skipped"]
    assert not any(e["export_category_code"] == "fbn_inventoryv2_aging" for e in fake.exports.values()), "not downloaded again"
    assert set(report["api_calls"]) <= {f"{m} {p}" for m, p in ALLOWED}

    summary = nd.render_summary(report)
    assert "Item 1" not in summary and "N1" not in summary, "no values in the run log"
    assert "365 يوم" in summary


def test_read_xlsx_and_zip():
    import openpyxl
    import zipfile
    wb = openpyxl.Workbook()
    wb.active.append(["sku", "qty"]); wb.active.append(["N1", 5])
    buf = io.BytesIO(); wb.save(buf)
    fmt, head, rows = nd.read_table(buf.getvalue())
    assert fmt == "xlsx" and head == ["sku", "qty"] and rows == [["N1", "5"]]
    z = io.BytesIO()
    with zipfile.ZipFile(z, "w") as f:
        f.writestr("r.csv", "sku;qty\nN1;5\n")
    fmt, head, rows = nd.read_table(z.getvalue())
    assert fmt == "zip/csv" and head == ["sku", "qty"] and rows == [["N1", "5"]]


def test_waits_when_noon_is_still_busy(client):
    """An export left running (e.g. from an earlier run) → the script waits and tries again, not an error."""
    c, fake = client
    fake.busy["noon_catalog_catalogexport"] = "OLD"
    orig = fake.request

    def request(method, url, json=None, timeout=None):
        if fake.busy_refusals >= 2 and fake.busy.get("noon_catalog_catalogexport") == "OLD":
            fake.busy["noon_catalog_catalogexport"] = None        # Noon finished the old one
        return orig(method, url, json=json, timeout=timeout)
    fake.request = request
    report = nd.discover(c.login(), today=dt.date(2026, 11, 30), skip={"fbn_inventoryv2_aging"})
    cat = next(e for e in report["categories"] if e["code"] == "noon_catalog_catalogexport")
    assert fake.busy_refusals >= 2 and cat["main"]["row_count"] == 3
