"""Database access for the engine (direct PostgreSQL connection — portable to any server)."""
from __future__ import annotations

import json
import os
import re
from typing import Any

import psycopg


class DatabaseError(RuntimeError):
    """Connection problems, explained in Arabic, without echoing the connection string."""


# ------------------------------------------------------------------ Noon accounts
# شوب lives in the public schema; every other Noon account (ستوركو، ميجا…) has its own copy of the account tables and
# functions in acct_<code> / acct_<code>_private (migration 0130). A run for another account sets NOON_ACCOUNT=<code>:
# the connection then sends every account table / function it names (public.products, app_private.page_cache…) to
# that account's copy, and unqualified names find the account's copy first. Odoo, HR, users stay shared.
def current_account() -> str:
    return (os.environ.get("NOON_ACCOUNT") or "shop").strip().lower() or "shop"


class _AccountRewrite:
    def __init__(self, pub: str, priv: str, names: dict[str, set[str]]):
        self.pub, self.priv = pub, priv
        alt = lambda ns: "|".join(sorted((re.escape(n) for n in names.get(ns, ())), key=len, reverse=True))
        self.re_pub = re.compile(r"\bpublic\.(" + alt("public") + r")\b") if names.get("public") else None
        self.re_priv = re.compile(r"\bapp_private\.(" + alt("app_private") + r")\b") if names.get("app_private") else None

    def __call__(self, query: Any) -> Any:
        if not isinstance(query, str):
            return query
        if self.re_pub:
            query = self.re_pub.sub(lambda m: f"{self.pub}.{m.group(1)}", query)
        if self.re_priv:
            query = self.re_priv.sub(lambda m: f"{self.priv}.{m.group(1)}", query)
        return query


class _AccountCursor(psycopg.Cursor):
    rewrite: _AccountRewrite | None = None

    def execute(self, query, params=None, **kw):
        return super().execute(self.rewrite(query) if self.rewrite else query, params, **kw)

    def executemany(self, query, params_seq, **kw):
        return super().executemany(self.rewrite(query) if self.rewrite else query, params_seq, **kw)


def _use_account(conn: psycopg.Connection, code: str) -> None:
    row = conn.execute("select schema_name, active from public.accounts where code = %s", (code,)).fetchone()
    if not row:
        raise DatabaseError(f"حساب نون «{code}» مش متسجل في الموقع")
    pub, active = row
    if pub == "public":
        return
    if not active:
        raise DatabaseError(f"حساب نون «{code}» مقفول في الموقع")
    priv = pub + "_private"
    names: dict[str, set[str]] = {"public": set(), "app_private": set()}
    for ns, name in conn.execute(
            """select case n.nspname when %s then 'public' else 'app_private' end, c.relname
                 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where n.nspname in (%s, %s) and c.relkind in ('r', 'v', 'p')
               union
               select case n.nspname when %s then 'public' else 'app_private' end, p.proname
                 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in (%s, %s)
               union
               select case n.nspname when %s then 'public' else 'app_private' end, t.typname
                 from pg_type t join pg_namespace n on n.oid = t.typnamespace join pg_class c on c.oid = t.typrelid
                where n.nspname in (%s, %s) and t.typtype = 'c' and c.relkind = 'c'""",
            (pub, pub, priv) * 3).fetchall():
        names[ns].add(name)
    if not names["public"]:
        raise DatabaseError(f"حساب نون «{code}» لسه ماتعملوش نسخة في قاعدة البيانات")
    conn.execute(f'set search_path to "{pub}", "{priv}", public, app_private, extensions')
    cls = type("AccountCursor", (_AccountCursor,), {"rewrite": _AccountRewrite(pub, priv, names)})
    conn.cursor_factory = cls


def _connect(dsn: str, account: str | None = None) -> psycopg.Connection:
    # prepare_threshold=None keeps it compatible with connection poolers (Supabase pooler).
    try:
        conn = psycopg.connect(dsn, prepare_threshold=None, connect_timeout=20)
        code = account or current_account()
        if code != "shop":
            prev = conn.autocommit
            conn.autocommit = True
            try:
                _use_account(conn, code)
            finally:
                conn.autocommit = prev
        return conn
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
