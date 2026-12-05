"""Database access for the engine (direct PostgreSQL connection — portable to any server)."""
from __future__ import annotations

import json
from typing import Any

import psycopg


class DatabaseError(RuntimeError):
    """Connection problems, explained in Arabic, without echoing the connection string."""


def _connect(dsn: str) -> psycopg.Connection:
    # prepare_threshold=None keeps it compatible with connection poolers (Supabase pooler).
    try:
        return psycopg.connect(dsn, prepare_threshold=None, connect_timeout=20)
    except psycopg.Error as exc:
        detail = str(exc).splitlines()[0] if str(exc) else type(exc).__name__
        hint = ""
        if "Name or service not known" in detail or "could not translate host name" in detail:
            hint = (" — عنوان السيرفر في DATABASE_URL غير معروف. استخدم رابط Session pooler "
                    "(فيه pooler.supabase.com)، وتأكد إن كلمة السر مفيهاش رموز زي @ # / :")
        elif "password authentication failed" in detail:
            hint = " — كلمة السر في DATABASE_URL غلط."
        elif "Tenant or user not found" in detail:
            hint = " — اسم المستخدم في DATABASE_URL لازم يكون postgres.<project-ref> مع Session pooler."
        raise DatabaseError(f"تعذر الاتصال بقاعدة البيانات: {detail}{hint}") from None


class Store:
    """All database calls of the cost engine. Every write goes through the database functions
    (start_cost_run / apply_cost_result / finish_cost_run), which own the business rules."""

    def __init__(self, dsn: str):
        self.dsn = dsn
        self.conn: psycopg.Connection | None = None

    def __enter__(self) -> "Store":
        self.conn = _connect(self.dsn)
        self.conn.autocommit = True      # each product result is committed on its own
        return self

    def __exit__(self, *exc) -> None:
        if self.conn is not None:
            self.conn.close()

    def _one(self, sql: str, params: tuple = ()) -> Any:
        row = self.conn.execute(sql, params).fetchone()
        return row[0] if row else None

    def load_setting(self, key: str) -> Any:
        return self._one("select value from public.app_settings where key = %s", (key,))

    def load_buyers(self) -> list[dict]:
        rows = self.conn.execute(
            "select id, display_name_ar, odoo_user_id, active from public.noon_buyers order by id").fetchall()
        return [{"id": r[0], "display_name_ar": r[1], "odoo_user_id": r[2], "active": r[3]} for r in rows]

    def link_buyer(self, buyer_id: int, odoo_user_id: int, odoo_name: str) -> None:
        self.conn.execute(
            "update public.noon_buyers set odoo_user_id = %s, odoo_display_name = %s "
            "where id = %s and odoo_user_id is null", (odoo_user_id, odoo_name, buyer_id))

    def load_products(self, only_sku: str | None = None) -> list[dict]:
        if only_sku:
            rows = self.conn.execute("select sku, barcode from public.products where upper(sku) = upper(%s)",
                                     (only_sku,)).fetchall()
        else:
            rows = self.conn.execute("select sku, barcode from public.products order by id").fetchall()
        return [{"sku": r[0], "barcode": r[1]} for r in rows]

    def claim_sync_request(self, max_age_minutes: int = 30) -> dict | None:
        """Newest request from the web "sync" buttons that no run has taken yet.
        Returns {"id":..., "sku": None | "..."}; None when the run was started some other way."""
        row = self.conn.execute(
            """select r.id, r.target_sku from public.sync_requests r
                where r.status = 'dispatched' and r.requested_at > now() - make_interval(mins => %s)
                  and not exists (select 1 from public.cost_runs c where c.sync_request_id = r.id)
                order by r.id desc limit 1""", (max_age_minutes,)).fetchone()
        return {"id": row[0], "sku": row[1]} if row else None

    def start_cost_run(self, trigger: str, scope_sku: str | None = None, request_id: int | None = None) -> int:
        return int(self._one("select public.start_cost_run(%s::public.run_trigger, %s::text, %s::bigint)",
                             (trigger, scope_sku, request_id)))

    def apply(self, run_id: int, sku: str, out: Any, odoo_product: dict | None = None) -> str:
        details = dict(out.details or {})
        if odoo_product:
            details["odoo_product"] = odoo_product
        order_date = f"{out.order_date}+00" if out.order_date else None   # Odoo datetimes are UTC
        return self._one(
            """select public.apply_cost_result(
                 %s::bigint, %s::text, %s::public.match_status, %s::text, %s::numeric, %s::text, %s::text,
                 %s::integer, %s::integer, %s::text, %s::integer, %s::timestamptz, %s::integer, %s::text,
                 %s::jsonb, %s::text, %s::integer, %s::numeric)""",
            (run_id, sku, out.status, out.reason, out.unit_price, out.uom, out.po_name, out.po_id, out.line_id,
             out.buyer_name, out.buyer_id, order_date,
             odoo_product["id"] if odoo_product else None, odoo_product["name"] if odoo_product else None,
             json.dumps(details, ensure_ascii=False, default=str),
             getattr(out, "vendor_name", None), getattr(out, "vendor_id", None), getattr(out, "qty", None)))

    def finish_cost_run(self, run_id: int, status: str, error: str | None = None) -> dict:
        return self._one("select public.finish_cost_run(%s::bigint, %s::public.run_status, %s::text)", (run_id, status, error))


def load_team_names(dsn: str) -> list[str]:
    with _connect(dsn) as conn:
        rows = conn.execute(
            "select display_name_ar from public.noon_buyers where active order by id").fetchall()
    return [r[0] for r in rows]


def save_discovery_report(dsn: str, report: dict[str, Any], summary_md: str) -> int:
    with _connect(dsn) as conn:
        row = conn.execute(
            """insert into public.odoo_discovery_reports (odoo_version, protocol, report, summary_md)
               values (%s, %s, %s::jsonb, %s) returning id""",
            (report["odoo"].get("server_version"), report["odoo"].get("protocol"),
             json.dumps(report, ensure_ascii=False, default=str), summary_md),
        ).fetchone()
        conn.commit()
    return int(row[0])
