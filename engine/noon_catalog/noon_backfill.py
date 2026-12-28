"""Reading Noon's old data, one time, over several runs (read-only from Noon).

How far back (what Noon allowed in the discovery runs):
  * sales + visitors + Buy Box: 180 days, read 30 days at a time
  * orders and per-item fees: up to 3 years, 30 days at a time (empty months are just skipped)
  * FBN stock: one report per day, from 2023-12-01

Each report is read from the oldest day forward, so the product history gets its lines in the right order
(stock went 5 → 4 on that day, Buy Box lost on that day). Prices / sale prices have no old report in Noon,
so their history starts with the daily sync.

Noon limits how many reports can be made: when it says "Ratelimit" the run waits 10 minutes and goes on.
Every run works for a limited time (NOON_BACKFILL_MINUTES, default 150); the next run goes on from where it
stopped (table noon_backfill). Nothing is deleted; days already in the site are not read again.

Run: python -m noon_catalog.noon_backfill   (GitHub Actions, until everything is read)
"""
from __future__ import annotations

import datetime as dt
import os
import sys
import time
from typing import Any, Callable

from .noon_client import NoonClient, NoonCredentials, NoonError
from .noon_sync import (COUNTRY, ExportFailed, NoonStore, as_dicts, fee_rows, order_rows, run_export, sales_rows,
                        stock_rows)

WINDOW_DAYS = 30
CHUNK = 5000
STOCK_FROM = dt.date(2023, 12, 1)
REPORT_ORDER = ("sales", "orders", "fees", "stock")
RATE_WAIT_S = 600  # Noon's "Ratelimit": wait 10 minutes, then go on (within the run's time)
# The daily sync (00:03 UTC = 02:03 Cairo) comes first: old data is not read from 00:00 to 03:30 UTC, and a run
# that starts earlier stops by 00:00 — so the two never compete for Noon's reports.
QUIET_FROM = dt.time(0, 0)
QUIET_TO = dt.time(3, 30)


def minutes_before_quiet(now: dt.datetime) -> float:
    """0 inside the daily-sync window, else minutes until it starts (now in UTC)."""
    t = now.time()
    if QUIET_FROM <= t < QUIET_TO:
        return 0.0
    start = dt.datetime.combine(now.date(), QUIET_FROM, tzinfo=now.tzinfo)
    if t >= QUIET_TO:
        start += dt.timedelta(days=1)
    return (start - now).total_seconds() / 60


class RateLimited(RuntimeError):
    pass


def chunks(rows: list, n: int = CHUNK):
    for i in range(0, len(rows), n):
        yield rows[i:i + n]


def init_progress(store: NoonStore, today: dt.date) -> None:
    """First run: decide what to read for each report (once). Days already in the site are not read again."""
    first_sales = store.call("select min(day) from public.noon_daily_sales")
    first_stock = store.call("select min(day) from public.noon_daily_stock")
    first_order = store.call("select min(order_placed_at)::date from public.noon_orders")
    first_fee = store.call("select min(coalesce(transaction_date, order_date)) from public.noon_item_fees")
    default_end = today - dt.timedelta(days=8)  # the daily sync re-reads the last 7 days
    plan = {
        "sales": (today - dt.timedelta(days=180), (first_sales or default_end + dt.timedelta(days=1)) - dt.timedelta(days=1)),
        "orders": (today - dt.timedelta(days=1095), (first_order or default_end + dt.timedelta(days=1)) - dt.timedelta(days=1)),
        "fees": (today - dt.timedelta(days=1095), (first_fee or default_end + dt.timedelta(days=1)) - dt.timedelta(days=1)),
        "stock": (STOCK_FROM, (first_stock or default_end + dt.timedelta(days=1)) - dt.timedelta(days=1)),
    }
    for report, (start, end) in plan.items():
        store.conn.execute(
            "insert into public.noon_backfill (report, next_day, end_day, done) values (%s, %s, %s, %s)"
            " on conflict (report) do nothing", (report, start, end, start > end))
    store.conn.commit()


def progress(store: NoonStore) -> dict[str, dict]:
    rows = store.conn.execute(
        "select report, next_day, end_day, done, exports, rows_read from public.noon_backfill").fetchall()
    return {r[0]: {"next_day": r[1], "end_day": r[2], "done": r[3], "exports": r[4], "rows_read": r[5]} for r in rows}


def save(store: NoonStore, report: str, next_day: dt.date, done: bool, rows: int, error: str | None) -> None:
    store.conn.execute(
        "update public.noon_backfill set next_day = %s, done = %s, exports = exports + 1, rows_read = rows_read + %s,"
        " last_error = %s, updated_at = now() where report = %s", (next_day, done, rows, error, report))
    store.conn.commit()


def add_gap(store: NoonStore, report: str, day_from: dt.date, day_to: dt.date, error: str) -> None:
    """A piece that failed: kept so every next run reads it again until it is read (no holes in the history)."""
    store.conn.execute(
        "insert into public.noon_backfill_gaps (report, day_from, day_to, tries, last_error) values (%s, %s, %s, 1, %s)"
        " on conflict (report, day_from) do update set tries = noon_backfill_gaps.tries + 1,"
        " last_error = excluded.last_error, updated_at = now()", (report, day_from, day_to, error))
    store.conn.commit()


def pending_gaps(store: NoonStore) -> list[tuple]:
    return store.conn.execute("select id, report, day_from, day_to from public.noon_backfill_gaps"
                              " where not done order by day_from, id").fetchall()


def export(client: NoonClient, code: str, params: dict, sleep) -> tuple[list[str], list[list[str]]]:
    try:
        return run_export(client, code, params, sleep=sleep)
    except ExportFailed as exc:
        if "Ratelimit" in str(exc) or "already running" in str(exc):
            raise RateLimited(str(exc)) from None
        raise


def read_window(client, store: NoonStore, run: int, report: str, day_from: dt.date, day_to: dt.date, sleep) -> int:
    """One piece of one report → database. Returns the number of rows read."""
    if report == "stock":
        header, rows = export(client, "fbn_inventory_fbninventorydetailreport",
                              {"country": COUNTRY, "close_date": day_from.isoformat()}, sleep)
        data = stock_rows(as_dicts(header, rows))
        if data:  # a day without any report is skipped (otherwise every product would look "out of stock")
            store.call("select public.apply_noon_stock(%s, %s, %s::jsonb, true)", run, day_from, store.j(data))
        return len(data)
    params = {"from_date": day_from.isoformat(), "to_date": day_to.isoformat()}
    if report == "sales":
        header, rows = export(client, "noon_catalog_reports_productviewsandsalesdata",
                              {"lang": "en", "country": COUNTRY, **params}, sleep)
        data = sorted(sales_rows(as_dicts(header, rows)), key=lambda r: (r["day"], r["sku"]))
        for part in chunks(data):  # in day order, so Buy Box changes are compared with the day before
            store.call("select public.apply_noon_sales(%s, %s::jsonb, true)", run, store.j(part))
    elif report == "orders":
        header, rows = export(client, "noon_noonoms_ordersexport", params, sleep)
        data = order_rows(as_dicts(header, rows))
        for part in chunks(data):
            store.call("select public.apply_noon_orders(%s, %s::jsonb)", run, store.j(part))
    else:
        header, rows = export(client, "noon_financeweb_transactionviewreportonitemlevel", params, sleep)
        data = fee_rows(as_dicts(header, rows))
        for part in chunks(data):
            store.call("select public.apply_noon_fees(%s, %s::jsonb)", run, store.j(part))
    return len(data)


def join_with_daily(store: NoonStore, run: int, report: str, end_day: dt.date) -> None:
    """When the old data reaches the days the daily sync already read, compare the first of those days with the
    last old day, so the history has no gap there (same lines are never written twice)."""
    first = end_day + dt.timedelta(days=1)
    if report == "stock":
        store.call("select public.apply_noon_stock(%s, %s, (select coalesce(jsonb_agg(jsonb_build_object("
                   "'sku', sku, 'qty', qty, 'warehouses', warehouses)), '[]') from public.noon_daily_stock"
                   " where day = %s and qty > 0), true)", run, first, first)
    elif report == "sales":
        store.call("select public.apply_noon_sales(%s, (select coalesce(jsonb_agg(jsonb_build_object("
                   "'sku', sku, 'day', day, 'partner_sku', partner_sku, 'your_visitors', your_visitors,"
                   " 'total_visitors', total_visitors, 'gross_units', gross_units, 'shipped_units', shipped_units,"
                   " 'cancelled_units', cancelled_units, 'revenue_shipped', revenue_shipped,"
                   " 'buy_box_pct', buy_box_pct, 'conversion_pct', conversion_pct)), '[]')"
                   " from public.noon_daily_sales where day = %s), true)", run, first)


def backfill(client, store: NoonStore, today: dt.date | None = None, minutes: float = 150,
             sleep: Callable[[float], None] = time.sleep, clock: Callable[[], float] = time.monotonic,
             now: Callable[[], dt.datetime] = lambda: dt.datetime.now(dt.timezone.utc)) -> dict[str, Any]:
    today = today or dt.date.today()
    init_progress(store, today)
    if all(p["done"] for p in progress(store).values()) and not pending_gaps(store):
        return {"status": "done", "counts": {}, "warnings": [], "run_id": None, "progress": progress(store)}
    room = minutes_before_quiet(now())
    if room < 10:  # the daily sync's time: leave Noon to it
        return {"status": "waiting", "counts": {}, "run_id": None, "progress": progress(store),
                "warnings": ["وقت المزامنة اليومية — البيانات القديمة هتكمّل في التشغيلة الجاية"]}
    minutes = min(minutes, room - 5)

    run = store.call("select public.start_noon_sync('backfill')")
    store.conn.commit()
    stop_at = clock() + minutes * 60
    counts: dict[str, dict] = {}
    warnings: list[str] = []
    stopped = None
    waits = 0

    def read_with_retry(report: str, day_from: dt.date, day_to: dt.date) -> int:
        """Noon sometimes times out: the same piece is tried 3 times before it counts as failed."""
        for attempt in range(3):
            try:
                return read_window(client, store, run, report, day_from, day_to, sleep)
            except RateLimited:
                raise
            except (ExportFailed, NoonError):
                store.conn.rollback()
                if attempt == 2:
                    raise
                sleep(60)
        return 0

    # 1) pieces that failed before are read first
    gaps_read = 0
    for gap_id, report, g_from, g_to in pending_gaps(store):
        if clock() >= stop_at:
            stopped = "انتهى وقت التشغيلة — التشغيلة الجاية هتكمّل"
            break
        try:
            n = read_with_retry(report, g_from, g_to)
        except RateLimited as exc:
            store.conn.rollback()
            if clock() + RATE_WAIT_S + 60 < stop_at:
                waits += 1
                sleep(RATE_WAIT_S)
                continue  # this piece stays pending; the loop goes on with the next one
            stopped = f"نون وقّف الطلبات مؤقتاً (Ratelimit) — التشغيلة الجاية هتكمّل: {str(exc)[:120]}"
            break
        except (ExportFailed, NoonError) as exc:
            store.conn.rollback()
            add_gap(store, report, g_from, g_to, str(exc)[:300])
            warnings.append(f"{report} {g_from} (إعادة): {str(exc)[:200]}")
            continue
        store.conn.execute("update public.noon_backfill_gaps set done = true, tries = tries + 1, rows_read = %s,"
                           " last_error = null, updated_at = now() where id = %s", (n, gap_id))
        store.conn.commit()
        gaps_read += 1
        c = counts.setdefault(report, {"exports": 0, "rows": 0, "errors": 0})
        c["exports"] += 1
        c["rows"] += n

    # 2) then the reports go on from where they got to
    for report in REPORT_ORDER:
        if stopped:
            break
        p = progress(store)[report]
        c = counts.setdefault(report, {"exports": 0, "rows": 0, "errors": 0})
        errors_in_a_row = 0
        while not p["done"]:
            if clock() >= stop_at:
                stopped = "انتهى وقت التشغيلة — التشغيلة الجاية هتكمّل"
                break
            day_from = p["next_day"]
            step = 1 if report == "stock" else WINDOW_DAYS
            day_to = min(day_from + dt.timedelta(days=step - 1), p["end_day"])
            nxt = day_to + dt.timedelta(days=1)
            try:
                n = read_with_retry(report, day_from, day_to)
                errors_in_a_row, error = 0, None
            except RateLimited as exc:
                store.conn.rollback()
                # Noon refuses for a while after a few reports: wait and try the same piece again, as long as
                # this run still has time; otherwise the next run goes on from here.
                if clock() + RATE_WAIT_S + 60 < stop_at:
                    waits += 1
                    sleep(RATE_WAIT_S)
                    continue
                stopped = f"نون وقّف الطلبات مؤقتاً (Ratelimit) — التشغيلة الجاية هتكمّل: {str(exc)[:120]}"
                break
            except (ExportFailed, NoonError) as exc:
                store.conn.rollback()
                n, error = 0, str(exc)[:300]
                errors_in_a_row += 1
                c["errors"] += 1
                warnings.append(f"{report} {day_from}: {error}")
                if errors_in_a_row >= 3:  # Noon keeps failing → leave this report for the next run (nothing skipped)
                    warnings.append(f"{report}: نون فشل 3 مرات ورا بعض — التشغيلة الجاية هتكمّل من {day_from}")
                    break
                add_gap(store, report, day_from, day_to, error)  # read again by the next run
            done = nxt > p["end_day"]
            if done:
                join_with_daily(store, run, report, p["end_day"])
            save(store, report, nxt, done, n, error)
            c["exports"] += 1
            c["rows"] += n
            p = progress(store)[report]

    prog = progress(store)
    left_gaps = len(pending_gaps(store))
    finished = all(v["done"] for v in prog.values()) and not left_gaps
    if gaps_read:
        warnings.append(f"اتقرت {gaps_read} فترة كانت فشلت قبل كده")
    if left_gaps:
        warnings.append(f"لسه {left_gaps} فترة فشلت قبل كده — التشغيلة الجاية هتعيدها")
    if waits:
        warnings.append(f"نون طلب استنى {waits} مرة (Ratelimit) — كل مرة 10 دقايق وكمّلنا")
    if stopped:
        warnings.append(stopped)
    store.call("select public.finish_noon_sync(%s, 'completed'::public.run_status, %s::jsonb, %s::jsonb, null)",
               run, store.j(counts), store.j(warnings))
    store.conn.commit()
    return {"status": "done" if finished else "partial", "counts": counts, "warnings": warnings, "run_id": run,
            "progress": prog}


LABELS = {"sales": "المبيعات والـ Buy Box", "orders": "الطلبات", "fees": "الرسوم", "stock": "مخزون FBN"}


def render_summary(result: dict[str, Any]) -> str:
    head = ("خلصت كل البيانات القديمة ✅" if result["status"] == "done"
            else "مستنية المزامنة اليومية تخلص ⏸️" if result["status"] == "waiting"
            else "لسه فيه بيانات قديمة — التشغيلة الجاية هتكمّل ⏳")
    out = [f"# قراءة بيانات Noon القديمة — {head}", ""]
    for report in REPORT_ORDER:
        p = result["progress"].get(report)
        if not p:
            continue
        c = result["counts"].get(report, {})
        state = "✅ خلص" if p["done"] else f"⏳ واقف عند {p['next_day']} (لحد {p['end_day']})"
        out.append(f"- {LABELS[report]}: {state} — التشغيلة دي: {c.get('rows', 0)} سطر في {c.get('exports', 0)} تقرير")
    for w in result["warnings"][-10:]:
        out.append(f"- ⚠️ {w[:200]}")
    return "\n".join(out) + "\n"


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect

    try:
        creds = NoonCredentials.from_json(config._require("NOON_CREDENTIALS_JSON"))
        dsn = config.database_url()
        client = NoonClient(creds).login()
        with _connect(dsn) as conn:
            store = NoonStore(conn)
            result = backfill(client, store, minutes=float(os.environ.get("NOON_BACKFILL_MINUTES", "150")))
            if result.get("status") not in ("done", "waiting"):  # old days read → the 30/60-day numbers again
                store.call("select public.refresh_movement()")
                conn.commit()
    except (NoonError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # e.g. the daily sync is running right now — short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    summary = render_summary(result)
    from .db import current_account
    if current_account() != "shop":
        summary = f"## حساب نون: {current_account()}\n\n" + summary
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as fh:
            fh.write(summary)
    print(summary)
    return 0


if __name__ == "__main__":
    sys.exit(main())
