"""Noon discovery (read-only): which reports Noon offers this account, what columns each one has,
and how far back the dated ones go. Nothing on Noon is changed; the result is saved in Supabase
(noon_discovery_reports, admins only) and a summary without any values is shown in the GitHub run.

Run: Actions → Noon discovery → Run workflow  (python -m noon_catalog.noon_discovery)
"""
from __future__ import annotations

import csv
import datetime as dt
import io
import os
import sys
import time
import zipfile
from typing import Any

from .noon_client import NoonClient, NoonCredentials, NoonError

DONE = {"COMPLETE", "COMPLETED", "DONE", "SUCCESS"}
FAILED = {"ERROR", "FAILED", "FAILURE", "CANCELLED"}
# windows used to see how far back a dated report goes (days before today)
DEPTH_PROBES = [180, 365, 730, 1095]


# ---------------------------------------------------------------------------- params
def _options(spec: Any) -> list:
    if isinstance(spec, list):
        return spec
    if isinstance(spec, dict):
        for k in ("options", "values", "enum", "allowed_values", "allowedValues", "choices"):
            if isinstance(spec.get(k), list):
                return spec[k]
    return []


def _opt_value(o: Any) -> Any:
    if isinstance(o, dict):
        for k in ("value", "code", "key", "id"):
            if k in o:
                return o[k]
    return o


def unwrap(spec: dict) -> dict:
    """Noon lists a report's parameters under "fields": {name: {"required": bool}}."""
    spec = spec or {}
    if isinstance(spec.get("fields"), dict):
        return spec["fields"]
    return spec


def is_dated(spec: dict) -> bool:
    return any("date" in k.lower() or k.lower() in ("from", "to", "start", "end") for k in unwrap(spec))


# values tried in order when Noon gives no list of choices (each tried value is recorded in the report)
GUESSES = {
    "country": ["sa", "SA"],
    "country_code": ["SA", "sa"],
    "noon_status": ["all", "live", "active", "ALL"],
    "lang": ["en", "ar"],
}
# parameters we can't guess (business identifiers) → the report is skipped and listed for the owner
NEEDS_OWNER = {"contract_order_nrs"}


def param_variants(spec: dict, start: dt.date, end: dt.date, limit: int = 6) -> list[dict]:
    """Candidate parameter sets: required fields only; dates as YYYY-MM-DD, then as a timestamp."""
    fields = unwrap(spec)
    required = {k: v for k, v in fields.items() if not isinstance(v, dict) or v.get("required", True)}
    base = fill_params(required, start, end)
    for k in required:
        if k in GUESSES and k not in base:
            base[k] = GUESSES[k][0]
        elif k in GUESSES:
            base[k] = GUESSES[k][0] if not _options(required[k]) else base[k]
    variants = [base]
    for k, vals in GUESSES.items():
        if k in base and not _options(required[k]):
            for v in vals[1:]:
                variants.append({**base, k: v})
    dated = {k for k in base if "date" in k.lower()}
    if dated:
        variants.append({**base, **{k: f"{base[k]}T00:00:00Z" for k in dated}})
    seen, out = set(), []
    for v in variants:
        key = tuple(sorted(v.items()))
        if key not in seen:
            seen.add(key); out.append(v)
    return out[:limit]


def fill_params(spec: dict, start: dt.date, end: dt.date) -> dict:
    """Best guess for a report's parameters from what Noon says it needs (recorded in the report)."""
    out: dict[str, Any] = {}
    for key, s in (spec or {}).items():
        k = key.lower()
        opts = [_opt_value(o) for o in _options(s)]
        default = s.get("default") if isinstance(s, dict) else None
        if k in NEEDS_OWNER:
            continue
        if "date" in k or k in ("from", "to", "start", "end"):
            out[key] = (start if any(w in k for w in ("from", "start", "begin")) else end).isoformat()
        elif "country" in k or "market" in k or k == "mp":
            pick = next((o for o in opts if str(o).lower() in ("sa", "ksa", "saudi", "saudi arabia")), None)
            out[key] = pick if pick is not None else (opts[0] if opts else "sa")
        elif "lang" in k:
            out[key] = next((o for o in opts if str(o).lower().startswith("en")), opts[0] if opts else "en")
        elif default is not None:
            out[key] = default
        elif opts:
            out[key] = opts[0]
        # unknown optional parameter → left out; Noon's error (if any) is recorded
    return out


# ---------------------------------------------------------------------------- file reading
def read_table(data: bytes) -> tuple[str, list[str], list[list[str]]]:
    """(format, header, rows) for csv / xlsx / zip-of-those."""
    if data[:2] == b"PK":
        try:
            return _read_xlsx(data)
        except Exception:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                names = [n for n in z.namelist() if not n.endswith("/")]
                if not names:
                    return "zip", [], []
                fmt, head, rows = read_table(z.read(names[0]))
                return f"zip/{fmt}", head, rows
    text = data.decode("utf-8-sig", errors="replace")
    sample = text[:4096]
    try:
        dialect = csv.Sniffer().sniff(sample, delimiters=",;\t|")
    except csv.Error:
        dialect = csv.excel
    rows = list(csv.reader(io.StringIO(text), dialect))
    rows = [r for r in rows if any(c.strip() for c in r)]
    return "csv", (rows[0] if rows else []), rows[1:]


def _read_xlsx(data: bytes) -> tuple[str, list[str], list[list[str]]]:
    import openpyxl
    wb = openpyxl.load_workbook(io.BytesIO(data), read_only=True, data_only=True)
    ws = wb.worksheets[0]
    rows = [["" if v is None else str(v) for v in r] for r in ws.iter_rows(values_only=True)]
    rows = [r for r in rows if any(c.strip() for c in r)]
    return "xlsx", (rows[0] if rows else []), rows[1:]


def _as_date(v: str) -> str | None:
    v = (v or "").strip()
    if len(v) >= 10 and v[4] == "-" and v[7] == "-":
        return v[:10]
    return None


def describe_table(header: list[str], rows: list[list[str]]) -> dict[str, Any]:
    info: dict[str, Any] = {"columns": header, "row_count": len(rows), "sample": rows[:3], "date_ranges": {}}
    for i, h in enumerate(header):
        dates = [d for d in (_as_date(r[i]) for r in rows if i < len(r)) if d]
        if dates:
            info["date_ranges"][h] = [min(dates), max(dates)]
        if "sku" in h.lower():
            info.setdefault("distinct", {})[h] = len({r[i] for r in rows if i < len(r) and r[i]})
    return info


# ---------------------------------------------------------------------------- run
STATUS_PROBES = ["live", "active", "inactive", "not_live"]


def _windows(spec: dict, today: dt.date) -> list[tuple[str, dt.date, dt.date, dict]]:
    """(label, start, end, fixed params) to try for one report type, in order.
    The main window ends yesterday (today's data is not complete yet)."""
    end = today - dt.timedelta(days=1)
    out = [("main", end - dt.timedelta(days=6), end, {})]
    fields = unwrap(spec)
    if "noon_status" in fields:
        out += [(f"status_{v}", end - dt.timedelta(days=6), end, {"noon_status": v}) for v in STATUS_PROBES]
    if is_dated(spec):
        out += [(f"depth_{d}", today - dt.timedelta(days=d), today - dt.timedelta(days=d - 6), {}) for d in DEPTH_PROBES]
    return out


def _create(client: NoonClient, code: str, variants: list[dict]) -> tuple[str | None, dict, list[dict], bool]:
    """Try the candidate parameter sets until Noon accepts one.
    Returns (export_code, params, rejected tries, busy) — busy: Noon is still preparing another export of this type."""
    tries = []
    for params in variants:
        try:
            return client.create_export(code, params), params, tries, False
        except NoonError as exc:
            msg = str(exc)
            if "already running" in msg:
                return None, params, tries, True
            tries.append({"params": params, "error": msg[:300]})
            if "INVALID_ARGUMENT" not in msg and "400" not in msg:
                break
    return None, (variants[-1] if variants else {}), tries, False


def _result(client: NoonClient, job: dict, status: dict) -> dict[str, Any]:
    res: dict[str, Any] = {"label": job["label"], "params": job["params"], "export_code": job["export_code"],
                           "status": status.get("export_status"), "rejected_tries": job.get("tries") or []}
    try:
        fmt, header, rows = read_table(client.download(status["download_url"]))
        res.update(format=fmt, **describe_table(header, rows))
        if job["label"] != "main":
            res.pop("sample", None)
    except Exception as exc:  # file we can't read: keep going, record why
        res["error"] = f"تعذر قراءة الملف: {type(exc).__name__}: {str(exc)[:150]}"
    return res


def discover(client: NoonClient, today: dt.date | None = None, timeout_s: int = 1800,
             skip: set[str] | None = None, poll_s: int = 10) -> dict[str, Any]:
    """Noon prepares one export of a report type at a time, so the windows of each report type run
    one after another (different report types run side by side). skip: types already fully read."""
    today = today or dt.date.today()
    report: dict[str, Any] = {"run_at": dt.datetime.now(dt.timezone.utc).isoformat(), "categories": [], "warnings": []}
    cats = client.export_categories()
    report["category_count"] = len(cats)
    skip = skip or set()

    entries: dict[str, dict] = {}
    queues: dict[str, list] = {}
    for c in cats:
        code = c.get("export_category_code")
        spec = c.get("params") or {}
        entry = {"code": code, "params_spec": spec, "dated": is_dated(spec), "main": None, "depth": [], "status_probes": []}
        report["categories"].append(entry)
        entries[code] = entry
        if code in skip:
            entry["main"] = {"label": "main", "skipped": "اتقرأ في فحص سابق"}
            continue
        needs = sorted(k for k, v in unwrap(spec).items() if k in NEEDS_OWNER and (not isinstance(v, dict) or v.get("required", True)))
        if needs:
            entry["main"] = {"label": "main", "skipped": f"محتاج قيم من صاحب الحساب: {', '.join(needs)}"}
            continue
        queues[code] = _windows(spec, today)

    def store(code: str, res: dict) -> None:
        e = entries[code]
        if res["label"] == "main":
            e["main"] = res
        elif res["label"].startswith("status_"):
            e["status_probes"].append(res)
        else:
            e["depth"].append(res)

    accepted: dict[str, dict] = {}
    running: dict[str, dict] = {}
    deadline = time.time() + timeout_s
    while (running or any(queues.values())) and time.time() < deadline:
        for code, q in queues.items():
            if code in running or not q:
                continue
            label, start, end, fixed = q[0]
            if code in accepted:     # same accepted shape; only the dates / fixed values change
                dated = {k: v for k, v in param_variants(entries[code]["params_spec"], start, end)[0].items() if "date" in k.lower()}
                if any(str(accepted[code].get(k, "")).endswith("Z") for k in dated):
                    dated = {k: f"{v}T00:00:00Z" for k, v in dated.items()}
                variants = [{**accepted[code], **dated, **fixed}]
            else:
                variants = [{**v, **fixed} for v in param_variants(entries[code]["params_spec"], start, end)]
            ec, params, tries, busy = _create(client, code, variants)
            if busy:
                continue                         # Noon is still busy with this type → try again next round
            q.pop(0)
            if ec:
                if label == "main":
                    accepted[code] = params
                running[code] = {"label": label, "params": params, "export_code": ec, "tries": tries}
            else:
                store(code, {"label": label, "params": params, "error": tries[-1]["error"] if tries else "—", "tries": tries})
                if label == "main":
                    q.clear()                    # no accepted parameters → nothing else to try for this type
        time.sleep(poll_s)
        for code, job in list(running.items()):
            try:
                st = client.export_status(job["export_code"])
            except NoonError as exc:
                store(code, {**job, "error": str(exc)}); del running[code]; continue
            status = str(st.get("export_status", "")).upper()
            if status in DONE or st.get("download_url"):
                store(code, _result(client, job, st)); del running[code]
            elif status in FAILED:
                store(code, {**job, "error": f"حالة التقرير في نون: {status}"}); del running[code]

    for code, job in running.items():
        store(code, {**job, "error": "التقرير ماخلصش في الوقت المحدد"})
    for code, q in queues.items():
        for label, *_ in q:
            store(code, {"label": label, "params": {}, "error": "ماتجربش — الوقت خلص"})

    for e in report["categories"]:
        e["depth"].sort(key=lambda r: int(r["label"].split("_")[1]))
        reached = [int(r["label"].split("_")[1]) for r in e["depth"] if (r.get("row_count") or 0) > 0]
        e["oldest_probe_with_data_days"] = max(reached) if reached else None
    report["api_calls"] = sorted({f"{m} {p}" for m, p in client.calls})
    return report


def render_summary(report: dict[str, Any]) -> str:
    """Summary for the GitHub run page: report names, columns and counts only — no values."""
    out = ["# فحص تقارير Noon (قراءة فقط)", "",
           f"عدد أنواع التقارير المتاحة: **{report['category_count']}**", ""]
    for e in report["categories"]:
        m = e.get("main") or {}
        out.append(f"## {e['code']}")
        out.append(f"- البارامترات: `{', '.join(f'{k}{"*" if (v or {}).get("required") else ""}' for k, v in unwrap(e['params_spec']).items()) or '—'}` (* = مطلوب)")
        if m.get("skipped"):
            out.append(f"- ⏭️ {m['skipped']}")
        elif m.get("error"):
            out.append(f"- ❌ {m['error'][:200]}")
        elif m:
            out.append(f"- ✅ {m.get('format')} — {m.get('row_count')} صف (آخر 7 أيام) — البارامترات: `{m.get('params')}`")
            out.append(f"- الأعمدة: {', '.join(m.get('columns') or [])}")
        for sp in e.get("status_probes") or []:
            out.append(f"- حالة `{sp['label'].split('_', 1)[1]}`: " + (f"❌ {sp['error'][:120]}" if sp.get("error") else f"{sp.get('row_count')} صف"))
        if e["dated"]:
            d = e.get("oldest_probe_with_data_days")
            out.append(f"- أقدم فترة فيها بيانات من الاختبارات: {f'{d} يوم' if d else 'مفيش بيانات في الفترات القديمة اللي اتجربت'}")
        out.append("")
    if report["warnings"]:
        out += ["## تنبيهات"] + [f"- ⚠️ {w}" for w in report["warnings"]]
    out.append(f"الطلبات اللي اتعملت على نون: {', '.join(report.get('api_calls', []))}")
    return "\n".join(out) + "\n"


def save_report(dsn: str, report: dict[str, Any], summary_md: str) -> int:
    import json

    from .db import _connect
    with _connect(dsn) as conn:
        row = conn.execute(
            """insert into public.noon_discovery_reports (report, summary_md)
               values (%s::jsonb, %s) returning id""",
            (json.dumps(report, ensure_ascii=False, default=str), summary_md),
        ).fetchone()
        conn.commit()
    return int(row[0])


def already_read(dsn: str) -> set[str]:
    """Report types that came back with data in an earlier run (set NOON_DISCOVERY_ALL=1 to read all again)."""
    if os.environ.get("NOON_DISCOVERY_ALL") == "1":
        return set()
    from .db import _connect
    with _connect(dsn) as conn:
        rows = conn.execute(
            """select distinct e->>'code' from public.noon_discovery_reports r,
                      jsonb_array_elements(r.report->'categories') e
                where coalesce((e->'main'->>'row_count')::int, 0) > 0
                  and not exists (select 1 from jsonb_array_elements(coalesce(e->'depth', '[]')) d where d ? 'error')""").fetchall()
    return {r[0] for r in rows}


def main() -> int:
    from . import config, db

    try:
        creds = NoonCredentials.from_json(config._require("NOON_CREDENTIALS_JSON"))
        dsn = config.database_url()
        client = NoonClient(creds).login()
        report = discover(client, skip=already_read(dsn))
        summary = render_summary(report)
        report_id = save_report(dsn, report, summary)
    except (NoonError, config.ConfigError, db.DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1

    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as fh:
            fh.write(summary + f"\n\nالتقرير الكامل محفوظ في Supabase (noon_discovery_reports #{report_id}).\n")
    print(summary)
    print(f"✅ التقرير الكامل محفوظ في قاعدة البيانات برقم {report_id}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
