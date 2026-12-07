"""Reading Noon's old data over several runs, against a real PostgreSQL and an in-memory Noon. Skipped without NOON_TEST_PG."""
from __future__ import annotations

import datetime as dt

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import noon_backfill as nb  # noqa: E402
from noon_catalog import noon_sync as ns  # noqa: E402
from noon_catalog.noon_client import NoonError  # noqa: E402
from tests.test_noon_sync import ADMIN, csv, dsn, one  # noqa: E402,F401

pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")
TODAY = dt.date(2024, 1, 10)
D = dt.date.fromisoformat


def days(a: dt.date, b: dt.date):
    while a <= b:
        yield a
        a += dt.timedelta(days=1)


class FakeNoon:
    """Old data: A1 stock 5 until 2023-12-15 then 4 (2023-12-10 has no report); Buy Box 100% until 2023-12-20, then 50%."""

    def __init__(self, limit_on_orders: int | None = None, timeouts: dict | None = None):
        self.timeouts = dict(timeouts or {})  # (code, from_date) → how many times Noon times out on it
        self.created: list[tuple[str, dict]] = []
        self.files: dict[str, bytes] = {}
        self.limit_on_orders = limit_on_orders
        self.limited = 0

    def create_export(self, code, params):
        self.created.append((code, params))
        k = (code, params.get("from_date"))
        if self.timeouts.get(k, 0) > 0:
            self.timeouts[k] -= 1
            raise NoonError("تعذر الاتصال بنون: ReadTimeout")
        n_orders = sum(1 for c, _ in self.created if c == "noon_noonoms_ordersexport")
        if code == "noon_noonoms_ordersexport" and self.limit_on_orders and n_orders >= self.limit_on_orders and self.limited < 6:
            self.limited += 1
            raise NoonError("نون رد بخطأ 429: Ratelimit exceeded")
        key = f"k{len(self.created)}"
        self.files[key] = self.make(code, params)
        return key

    def make(self, code, p):
        if code == "fbn_inventory_fbninventorydetailreport":
            d = D(p["close_date"])
            if d == D("2023-12-10"):
                return csv("close_date,barcode,sku,warehouse_code,qty")
            return csv("close_date,barcode,sku,warehouse_code,qty", f"{d},x,A1,W1,{5 if d <= D('2023-12-15') else 4}")
        a, b = D(p["from_date"]), D(p["to_date"])
        if code == "noon_catalog_reports_productviewsandsalesdata":
            lines = [f"{d},P-A,A1,10,10,1,1,,20,{100 if d <= D('2023-12-20') else 50},10"
                     for d in days(max(a, D("2023-12-01")), b)]
            return csv("Visit_Date,Partner_SKU,SKU,Your_Visitors,Total_Visitors,Gross_Units,Shipped_Units,Cancelled_Units,"
                       "Revenue_Shipped,Buy_Box_Visitor_Percentage,Conversion_Visitors_Percentage", *lines)
        if code == "noon_noonoms_ordersexport":
            return csv("order_nr,item_nr,sku,warehouse_code,order_placed_at,delivered_at,item_status,is_fulfilled_by_noon",
                       f"O{a},I{a},A1,W1,{a} 10:00:00,,delivered,true")
        return csv("Reference Nr,Order Nr,Item Nr,Transaction Type,SKUs,Order Date,Transaction Date,Net Proceeds,Total",
                   f"R{a},O{a},I{a},Order,A1,{a},{a},15,15")

    def export_status(self, key):
        return {"export_status": "COMPLETE", "download_url": key}

    def download(self, key):
        return self.files[key]


def seed_daily(url):
    """What the daily sync already read: 2024-01-03 (stock 7, Buy Box 100%)."""
    with psycopg.connect(url) as conn:
        s = ns.NoonStore(conn)
        run = s.call("select public.start_noon_sync('manual')")
        s.call("select public.apply_noon_stock(%s, '2024-01-03', '[{\"sku\":\"A1\",\"qty\":7}]', true)", run)
        s.call("select public.apply_noon_sales(%s, '[{\"sku\":\"A1\",\"day\":\"2024-01-03\",\"buy_box_pct\":\"100\"}]', true)", run)
        s.call("select public.finish_noon_sync(%s, 'completed', '{}')", run)
        conn.commit()


def lines(url):
    with psycopg.connect(url) as conn:
        return conn.execute("select day::text, field, old_value, new_value from noon_product_changes order by day, id").fetchall()


def test_backfill_in_several_runs(dsn):  # noqa: F811
    seed_daily(dsn)
    noon = FakeNoon(limit_on_orders=3)
    waited = []
    with psycopg.connect(dsn) as conn:
        r1 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=waited.append)
    # Noon said "Ratelimit": the run waited 10 minutes and went on in the same run
    assert r1["status"] == "done" and nb.RATE_WAIT_S in waited, (r1["status"], r1["warnings"])
    assert any("استنى 1 مرة" in w for w in r1["warnings"]), r1["warnings"]
    assert r1["progress"]["sales"]["end_day"] == D("2024-01-02"), "days already read are not read again"

    with psycopg.connect(dsn) as conn:
        r2 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r2["status"] == "done", r2
    assert r2["progress"]["stock"]["next_day"] == D("2024-01-03")

    stock_days = [p["close_date"] for c, p in noon.created if c == "fbn_inventory_fbninventorydetailreport"]
    assert stock_days[0] == "2023-12-01" and stock_days[-1] == "2024-01-02" and len(stock_days) == len(set(stock_days))
    assert one(dsn, "select count(*) from noon_daily_stock where day = '2023-12-10'") == 0, "day without report skipped"

    hist = lines(dsn)
    assert ("2023-12-16", "stock", "5", "4") in hist
    assert ("2024-01-03", "stock", "4", "7") in hist, "joined with the daily sync's first day"
    assert ("2023-12-21", "buy_box", "winning", "partial") in hist
    assert ("2024-01-03", "buy_box", "partial", "winning") in hist
    assert not any(f == "stock" and n == "0" for _, f, _, n in hist), "no false 'out of stock' lines"
    assert one(dsn, "select count(*) from noon_orders") == one(dsn, "select count(*) from noon_item_fees") > 30

    # everything read → the next run does nothing
    n_before = len(noon.created)
    with psycopg.connect(dsn) as conn:
        r3 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r3["status"] == "done" and r3["run_id"] is None and len(noon.created) == n_before
    assert "خلصت" in nb.render_summary(r3)


def test_time_budget_stops_and_resumes(dsn):  # noqa: F811
    seed_daily(dsn)
    noon = FakeNoon()
    ticks = iter(range(0, 10_000, 30))  # every check of the clock = 30 seconds later
    with psycopg.connect(dsn) as conn:
        r1 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, minutes=2, sleep=lambda s: None, clock=lambda: next(ticks))
    assert r1["status"] == "partial" and any("انتهى وقت" in w for w in r1["warnings"])
    with psycopg.connect(dsn) as conn:
        r2 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r2["status"] == "done"
    windows = [(c, p.get("from_date") or p.get("close_date")) for c, p in noon.created]
    assert len(windows) == len(set(windows)), "no piece is read twice"


def test_ratelimit_near_the_end_stops_the_run(dsn):  # noqa: F811
    """No time left to wait: the run stops and the next one goes on from the same piece."""
    seed_daily(dsn)
    noon = FakeNoon(limit_on_orders=1)
    with psycopg.connect(dsn) as conn:
        r1 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, minutes=5, sleep=lambda s: None, clock=lambda: 0)
    assert r1["status"] == "partial" and any("التشغيلة الجاية" in w for w in r1["warnings"]), r1["warnings"]
    assert not r1["progress"]["orders"]["done"]


def test_timeout_is_retried(dsn):  # noqa: F811
    """Noon times out twice on one piece: the third try in the same run reads it."""
    seed_daily(dsn)
    o, first = "noon_noonoms_ordersexport", str(TODAY - dt.timedelta(days=1095))
    noon = FakeNoon(timeouts={(o, first): 2})
    with psycopg.connect(dsn) as conn:
        r1 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r1["status"] == "done" and one(dsn, "select count(*) from noon_backfill_gaps") == 0, r1["warnings"]
    assert sum(1 for c, p in noon.created if c == o and p["from_date"] == first) == 3


def test_failed_piece_is_kept_and_read_next_run(dsn):  # noqa: F811
    """Still failing after 3 tries → kept in noon_backfill_gaps and the report goes on; the next run reads
    that piece first — nothing is skipped."""
    seed_daily(dsn)
    first = str(TODAY - dt.timedelta(days=180))
    noon = FakeNoon(timeouts={("noon_catalog_reports_productviewsandsalesdata", first): 3})
    with psycopg.connect(dsn) as conn:
        r1 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r1["status"] == "partial" and any("هتعيدها" in w for w in r1["warnings"]), r1["warnings"]
    gap = one(dsn, "select report || ' ' || day_from || ' ' || tries || ' ' || done from noon_backfill_gaps")
    assert gap == f"sales {first} 1 false", gap
    assert r1["progress"]["sales"]["done"], "the report went on after the failed piece"

    with psycopg.connect(dsn) as conn:
        r2 = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert r2["status"] == "done" and any("كانت فشلت" in w for w in r2["warnings"]), r2["warnings"]
    assert one(dsn, "select done and tries = 2 and last_error is null from noon_backfill_gaps") is True


@pytest.fixture(autouse=True)
def _outside_daily_sync(monkeypatch, request):
    if request.node.name != "test_daily_sync_window":
        monkeypatch.setattr(nb, "minutes_before_quiet", lambda now: 600.0)


def test_daily_sync_window(dsn):  # noqa: F811
    """Old data waits for the daily sync (00:03 UTC): nothing asked from Noon between 00:00 and 03:30 UTC,
    and a run that starts earlier stops before 00:00."""
    utc = dt.timezone.utc
    assert nb.minutes_before_quiet(dt.datetime(2026, 12, 1, 0, 0, tzinfo=utc)) == 0
    assert nb.minutes_before_quiet(dt.datetime(2026, 12, 1, 2, 30, tzinfo=utc)) == 0
    assert nb.minutes_before_quiet(dt.datetime(2026, 12, 1, 23, 0, tzinfo=utc)) == 60
    assert nb.minutes_before_quiet(dt.datetime(2026, 12, 1, 3, 30, tzinfo=utc)) == 20 * 60 + 30
    assert nb.minutes_before_quiet(dt.datetime(2026, 12, 1, 4, 3, tzinfo=utc)) == 19 * 60 + 57
    seed_daily(dsn)
    noon = FakeNoon()
    with psycopg.connect(dsn) as conn:
        r = nb.backfill(noon, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None,
                        now=lambda: dt.datetime(2026, 12, 1, 2, 0, tzinfo=utc))
    assert r["status"] == "waiting" and not noon.created and "انتظار" not in nb.render_summary(r)
