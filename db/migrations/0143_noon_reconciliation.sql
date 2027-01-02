-- Noon Smart Cost Catalog — 0143: «مطابقة نون» — our stock and our money at Noon, matched (owner, 2027-01-02)
--
-- From 1 January 2027 (app_private.noon_recon_start). Checked on شوب's real reports of 25 Dec – 1 Jan:
--   * A piece counts as sold on the day it LEFT Noon's warehouse (ledger customer_outbound) — by that day the movements
--     explain the stock; by the order time they don't.
--   * Noon's stock report labelled X holds the stock after X+1's movements (same result on every pair of days tried), and
--     the label of a day that isn't over yet still moves. The engine therefore stores the report of X as day X+1.
--   * Products are matched by barcode: Noon changes a product's SKU, and its stock then moves from one SKU to the other.
--   * The ledger's summary report has no column for liquidation: it is what is left between opening and closing.
--   * Noon's item finance report also has lines without an item (bank transfers, ads, shipping of a whole order). They never
--     reached noon_item_fees; noon_statement_lines has the totals of EVERY line, by statement.
--   * A bank transfer pays the statements of the weeks before it, whole.
-- Like every account table/function in public, all of it is copied into each account's schema (0130).

create or replace function app_private.noon_recon_start() returns date language sql immutable as $$ select date '2027-01-01' $$;
revoke all on function app_private.noon_recon_start() from public, anon, authenticated;

-- ------------------------------------------------------------------ tables
create table if not exists public.noon_stock_moves (   -- Noon's FBN ledger, a line per product per day (signed pieces)
  day             date not null,
  barcode         text not null,        -- upper case; 'SKU:…' when Noon has no barcode for it
  sku             text,
  inbound         integer not null default 0,
  outbound        integer not null default 0,
  customer_return integer not null default 0,
  vendor_return   integer not null default 0,
  liquidation     integer not null default 0,
  transfer        integer not null default 0,   -- between Noon's warehouses: in + out (≠ 0 = pieces on the road between them)
  lost            integer not null default 0,
  found           integer not null default 0,
  other           integer not null default 0,
  run_id          bigint references public.noon_sync_runs (id),
  primary key (day, barcode)
);
create table if not exists public.noon_recon_stock (   -- Noon's own stock at the END of the day (the last days and every month end)
  day      date not null,
  barcode  text not null,
  sku      text,
  title    text,
  qty      integer not null,
  run_id   bigint references public.noon_sync_runs (id),
  primary key (day, barcode)
);
create table if not exists public.noon_outbound_items (   -- each sold piece that left Noon's warehouse
  item_nr  text primary key,            -- the finance report's Item Nr (the ledger's reference without -P1)
  day      date not null,
  sku      text,
  barcode  text,
  run_id   bigint references public.noon_sync_runs (id)
);
create index if not exists noon_outbound_items_day_idx on public.noon_outbound_items (day);
create table if not exists public.noon_statement_lines (   -- every line of the finance report, summed by statement and type
  reference_nr         text not null,   -- the statement (PS-…), the bank transfer or the balance transfer
  transaction_type     text not null,   -- order, order_update, statement_fee, payment, balance_transfer
  day                  date not null,
  lines                integer not null,
  net_proceeds         numeric(14,2) not null default 0,
  referral_fee         numeric(14,2) not null default 0,
  fulfillment_fee      numeric(14,2) not null default 0,
  shipping_credits     numeric(14,2) not null default 0,
  other_order_fees     numeric(14,2) not null default 0,
  order_subsidies      numeric(14,2) not null default 0,
  non_order_fees       numeric(14,2) not null default 0,
  non_order_subsidies  numeric(14,2) not null default 0,
  others               numeric(14,2) not null default 0,
  total                numeric(14,2) not null default 0,
  run_id               bigint references public.noon_sync_runs (id),
  primary key (reference_nr, transaction_type)
);
create index if not exists noon_statement_lines_day_idx on public.noon_statement_lines (day);
create index if not exists noon_item_fees_item_idx on public.noon_item_fees (item_nr);
create index if not exists noon_ledger_return_item_idx on public.noon_ledger (regexp_replace(reference_nr, '-P[0-9]+$', ''))
  where kind = 'customer_return';

do $$
declare t text;
begin
  foreach t in array array['noon_stock_moves', 'noon_recon_stock', 'noon_outbound_items', 'noon_statement_lines'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);   -- read through the functions below (admins)
  end loop;
end $$;

-- ------------------------------------------------------------------ writing (engine only)
-- the days from p_from on are replaced (Noon corrects old movements); an empty report changes nothing
create or replace function public.apply_noon_stock_moves(p_run bigint, p_from date, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  if jsonb_array_length(coalesce(p_rows, '[]')) = 0 then return jsonb_build_object('rows', 0); end if;
  delete from public.noon_stock_moves where day >= p_from;
  insert into public.noon_stock_moves (day, barcode, sku, inbound, outbound, customer_return, vendor_return, liquidation, transfer, lost, found, other, run_id)
  select r.day, r.barcode, r.sku, r.inbound, r.outbound, r.customer_return, r.vendor_return, r.liquidation, r.transfer, r.lost, r.found, r.other, p_run
    from jsonb_to_recordset(p_rows) as r(day date, barcode text, sku text, inbound int, outbound int, customer_return int, vendor_return int,
                                         liquidation int, transfer int, lost int, found int, other int)
   where r.day >= p_from;
  get diagnostics n = row_count;
  return jsonb_build_object('rows', n, 'from', p_from);
end $$;

create or replace function public.apply_noon_recon_stock(p_run bigint, p_day date, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  if jsonb_array_length(coalesce(p_rows, '[]')) = 0 then return jsonb_build_object('rows', 0); end if;
  delete from public.noon_recon_stock where day = p_day;
  insert into public.noon_recon_stock (day, barcode, sku, title, qty, run_id)
  select p_day, r.barcode, r.sku, r.title, r.qty, p_run from jsonb_to_recordset(p_rows) as r(barcode text, sku text, title text, qty int);
  get diagnostics n = row_count;
  -- only the month ends and the last week are needed
  delete from public.noon_recon_stock
   where day < (select max(day) from public.noon_recon_stock) - 7 and day <> (date_trunc('month', day) + interval '1 month')::date - 1;
  return jsonb_build_object('rows', n, 'day', p_day);
end $$;

create or replace function public.apply_noon_outbound_items(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.noon_outbound_items (item_nr, day, sku, barcode, run_id)
  select distinct on (r.item_nr) r.item_nr, r.day, r.sku, r.barcode, p_run
    from jsonb_to_recordset(coalesce(p_rows, '[]')) as r(item_nr text, day date, sku text, barcode text)
   where coalesce(r.item_nr, '') <> '' order by r.item_nr, r.day desc
  on conflict (item_nr) do update set day = excluded.day, sku = excluded.sku, barcode = excluded.barcode, run_id = excluded.run_id
   where (noon_outbound_items.day, noon_outbound_items.barcode) is distinct from (excluded.day, excluded.barcode);
  get diagnostics n = row_count;
  -- right after the first load the planner knows nothing about these tables and the page took 47 seconds
  if n > 1000 then analyze public.noon_outbound_items; analyze public.noon_ledger; analyze public.noon_item_fees; end if;
  return jsonb_build_object('rows', n);
end $$;

create or replace function public.apply_noon_statement_lines(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  delete from public.noon_statement_lines s
   where s.reference_nr in (select r->>'reference_nr' from jsonb_array_elements(coalesce(p_rows, '[]')) r);
  insert into public.noon_statement_lines (reference_nr, transaction_type, day, lines, net_proceeds, referral_fee, fulfillment_fee, shipping_credits,
         other_order_fees, order_subsidies, non_order_fees, non_order_subsidies, others, total, run_id)
  select r.reference_nr, r.transaction_type, r.day, r.lines, r.net_proceeds, r.referral_fee, r.fulfillment_fee, r.shipping_credits,
         r.other_order_fees, r.order_subsidies, r.non_order_fees, r.non_order_subsidies, r.others, r.total, p_run
    from jsonb_to_recordset(coalesce(p_rows, '[]')) as r(reference_nr text, transaction_type text, day date, lines int, net_proceeds numeric,
         referral_fee numeric, fulfillment_fee numeric, shipping_credits numeric, other_order_fees numeric, order_subsidies numeric,
         non_order_fees numeric, non_order_subsidies numeric, others numeric, total numeric);
  get diagnostics n = row_count;
  return jsonb_build_object('rows', n);
end $$;

-- what the engine still has to read: the stock days missing (the opening, each month end, yesterday) and from which day the rest
create or replace function public.noon_recon_needs(p_yesterday date)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_start date := app_private.noon_recon_start();
begin
  perform app_private.require_system();
  return jsonb_build_object(
    'stock_days', (select coalesce(jsonb_agg(d order by d), '[]') from (
        select v_start - 1 as d
        union select (m + interval '1 month')::date - 1 from generate_series(v_start, p_yesterday, interval '1 month') m
        union select p_yesterday) x
       where d between v_start - 1 and p_yesterday and not exists (select 1 from public.noon_recon_stock s where s.day = x.d)),
    'moves_from', case when exists (select 1 from public.noon_stock_moves)
                       then greatest(v_start, least(p_yesterday - 60, (select max(day) from public.noon_stock_moves))) else v_start end,
    'items_from', case when exists (select 1 from public.noon_outbound_items)
                       then least(p_yesterday - 14, (select max(day) from public.noon_outbound_items)) else v_start - 31 end,
    'statements_from', case when exists (select 1 from public.noon_statement_lines)
                            then least(p_yesterday - 14, (select max(day) from public.noon_statement_lines)) else v_start - 61 end);
end $$;

do $$
declare f text;
begin
  foreach f in array array['apply_noon_stock_moves(bigint, date, jsonb)', 'apply_noon_recon_stock(bigint, date, jsonb)',
                           'apply_noon_outbound_items(bigint, jsonb)', 'apply_noon_statement_lines(bigint, jsonb)', 'noon_recon_needs(date)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated';
    execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
end $$;

-- ------------------------------------------------------------------ the matching
-- pieces that left the warehouse by p_day and are on no statement by then. A piece that came back was never sold.
-- est = what a piece of this product usually leaves us after Noon's fees (average of its last 90 days of statements).
create or replace function app_private.noon_uninvoiced(p_day date)
returns table (item_nr text, day date, barcode text, sku text, state text, late boolean, est numeric)
language sql stable security definer set search_path = public, app_private as $$
  with o as (
    select x.item_nr, x.day, x.barcode, upper(x.sku) as sku from public.noon_outbound_items x
     where x.day <= p_day
       and not exists (select 1 from public.noon_item_fees f where f.item_nr = x.item_nr and f.transaction_date <= p_day)
       and not exists (select 1 from public.noon_ledger l where l.kind = 'customer_return' and l.day <= p_day
                          and regexp_replace(l.reference_nr, '-P[0-9]+$', '') = x.item_nr)
  ),
  a as (select upper(f.sku) as sku, avg(f.total) as est from public.noon_item_fees f
         where f.transaction_type = 'order' and f.transaction_date > p_day - 90 and f.transaction_date <= p_day
           and upper(f.sku) in (select o.sku from o) group by 1)
  select o.item_nr, o.day, o.barcode, o.sku,
         case when n.item_status in ('undeliverable', 'cancelled') then 'returning'
              when n.item_status = 'delivered' then 'delivered' else 'on_way' end,
         coalesce(n.item_status = 'delivered' and coalesce(n.delivered_at::date, o.day) < p_day - 14, false),
         a.est
    from o left join public.noon_orders n on n.item_nr = o.item_nr left join a on a.sku = o.sku
$$;

-- each statement day, and the bank transfer that paid it. A transfer pays whole statements in order, with or without the
-- balance moved between the seller's contracts (Noon nets it in the same day's transfer, or in the next one); its amount
-- differs from them by a few riyals. Transfers from before our first statement are left out (state 'before'). One that fits
-- nothing is 'unmatched' and still counts as paid; the next one that fits closes it with the statements skipped over.
create or replace function app_private.noon_statement_status(p_day date)
returns table (day date, kind text, amount numeric, state text, paid_on date, covers_from date, covers_to date, diff numeric)
language plpgsql stable security definer set search_path = public, app_private as $$
declare
  ds date[]; ns numeric[]; st text[]; po date[];          -- statements, by day
  bd date[]; bn numeric[]; bp date[]; bs text[];          -- balance transfers, by day
  pd date[] := '{}'; pa numeric[] := '{}'; ps text[] := '{}'; pf date[] := '{}'; pt date[] := '{}'; px numeric[] := '{}';
  p record; n int; nb int; i0 int := 1; i int; j int; v int; s numeric; t numeric; tol numeric;
  bi int; bj int; bv int; best numeric; matched boolean := false; loose boolean := false;
begin
  select array_agg(x.d order by x.d), array_agg(x.t order by x.d) into ds, ns
    from (select l.day d, sum(l.total) t from public.noon_statement_lines l
           where l.transaction_type not in ('payment', 'balance_transfer') and l.day <= p_day group by 1) x;
  select array_agg(x.d order by x.d), array_agg(x.t order by x.d) into bd, bn
    from (select l.day d, sum(l.total) t from public.noon_statement_lines l where l.transaction_type = 'balance_transfer' and l.day <= p_day group by 1) x;
  n := coalesce(array_length(ds, 1), 0); nb := coalesce(array_length(bd, 1), 0);
  st := array_fill('open'::text, array[n]); po := array_fill(null::date, array[n]);
  bs := array_fill('open'::text, array[nb]); bp := array_fill(null::date, array[nb]);
  for p in select l.day d, -sum(l.total) t from public.noon_statement_lines l where l.transaction_type = 'payment' and l.day <= p_day group by 1 order by 1 loop
    bi := null; best := null; tol := greatest(100, abs(p.t) * 0.002);
    for v in 0 .. 2 loop   -- without the open balance transfers, with the earlier days' ones, with the same day's too
      t := 0;
      for i in 1 .. nb loop
        if bs[i] = 'open' and ((v >= 1 and bd[i] < p.d) or (v = 2 and bd[i] = p.d)) then t := t + bn[i]; end if;
      end loop;
      for i in i0 .. case when matched and not loose then least(i0, n) else n end loop
        s := t;
        for j in i .. n loop
          exit when ds[j] >= p.d;
          s := s + ns[j];
          if abs(p.t - s) <= tol and (best is null or abs(p.t - s) < abs(best)) then bi := i; bj := j; bv := v; best := p.t - s; end if;
        end loop;
      end loop;
    end loop;
    pd := pd || p.d; pa := pa || p.t;
    if bi is null then
      ps := ps || case when matched then 'unmatched' else 'before' end; loose := matched;
      pf := pf || null::date; pt := pt || null::date; px := px || null::numeric;
      continue;
    end if;
    for i in i0 .. bi - 1 loop st[i] := 'before'; end loop;
    for i in bi .. bj loop st[i] := 'paid'; po[i] := p.d; end loop;
    for i in 1 .. nb loop
      if bs[i] = 'open' and ((bv >= 1 and bd[i] < p.d) or (bv = 2 and bd[i] = p.d)) then bs[i] := 'paid'; bp[i] := p.d;
      elsif bs[i] = 'open' and (loose or not matched) and bd[i] < ds[bi] then bs[i] := 'before'; end if;
    end loop;
    if loose then ps := array_replace(ps, 'unmatched', 'before'); end if;
    i0 := bj + 1; matched := true; loose := false;
    ps := ps || 'matched'::text; pf := pf || ds[bi]; pt := pt || ds[bj]; px := px || best;
  end loop;
  for i in 1 .. coalesce(array_length(pd, 1), 0) loop
    day := pd[i]; kind := 'payment'; amount := pa[i]; state := ps[i]; paid_on := null; covers_from := pf[i]; covers_to := pt[i]; diff := px[i];
    return next;
  end loop;
  covers_from := null; covers_to := null; diff := null;
  for i in 1 .. n loop day := ds[i]; kind := 'statement'; amount := ns[i]; state := st[i]; paid_on := po[i]; return next; end loop;
  for i in 1 .. nb loop day := bd[i]; kind := 'balance'; amount := bn[i]; state := bs[i]; paid_on := bp[i]; return next; end loop;
end $$;

-- a product's stock at Noon over the period: opening + movements = expected, next to Noon's own count
create or replace function app_private.noon_recon_rows(p_from date, p_to date)
returns table (barcode text, sku text, title text, opening int, inbound int, outbound int, customer_return int, vendor_return int,
               liquidation int, transfer int, lost int, found int, other int, expected int, actual int, diff int)
language sql stable security definer set search_path = public, app_private as $$
  with o as (select s.* from public.noon_recon_stock s where s.day = p_from - 1),
  a as (select s.* from public.noon_recon_stock s where s.day = p_to),
  m as (select x.barcode, max(x.sku) sku, sum(x.inbound)::int inbound, sum(x.outbound)::int outbound, sum(x.customer_return)::int customer_return,
               sum(x.vendor_return)::int vendor_return, sum(x.liquidation)::int liquidation, sum(x.transfer)::int transfer,
               sum(x.lost)::int lost, sum(x.found)::int found, sum(x.other)::int other,
               sum(x.inbound + x.outbound + x.customer_return + x.vendor_return + x.liquidation + x.transfer + x.lost + x.found + x.other)::int net
          from public.noon_stock_moves x where x.day between p_from and p_to group by 1),
  k as (select o.barcode from o union select a.barcode from a union select m.barcode from m)
  select k.barcode, coalesce(a.sku, m.sku, o.sku), coalesce(a.title, o.title), coalesce(o.qty, 0), coalesce(m.inbound, 0), coalesce(m.outbound, 0),
         coalesce(m.customer_return, 0), coalesce(m.vendor_return, 0), coalesce(m.liquidation, 0), coalesce(m.transfer, 0), coalesce(m.lost, 0),
         coalesce(m.found, 0), coalesce(m.other, 0), coalesce(o.qty, 0) + coalesce(m.net, 0), coalesce(a.qty, 0),
         coalesce(a.qty, 0) - coalesce(o.qty, 0) - coalesce(m.net, 0)
    from k left join o using (barcode) left join a using (barcode) left join m using (barcode)
$$;
revoke all on function app_private.noon_uninvoiced(date), app_private.noon_statement_status(date), app_private.noon_recon_rows(date, date)
  from public, anon, authenticated;

-- ------------------------------------------------------------------ the page
create or replace function app_private.noon_uninvoiced_sum(p_day date)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object('units', count(*) filter (where state <> 'returning'), 'delivered', count(*) filter (where state = 'delivered'),
           'on_way', count(*) filter (where state = 'on_way'), 'returning', count(*) filter (where state = 'returning'),
           'late', count(*) filter (where late), 'value', round(coalesce(sum(est) filter (where state <> 'returning'), 0), 2),
           'no_estimate', count(*) filter (where state <> 'returning' and est is null))
    from app_private.noon_uninvoiced(p_day)
$$;
create or replace function app_private.noon_unpaid_sum(p_day date)
returns numeric language sql stable security definer set search_path = public, app_private as $$
  select coalesce(sum(case when kind <> 'payment' and state = 'open' then amount when kind = 'payment' and state = 'unmatched' then -amount end), 0)
    from app_private.noon_statement_status(p_day)
$$;
revoke all on function app_private.noon_uninvoiced_sum(date), app_private.noon_unpaid_sum(date) from public, anon, authenticated;

create or replace function public.noon_recon(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_start date := app_private.noon_recon_start(); v_from date; v_end date; v_to date; v_stock jsonb;
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  v_from := greatest(v_start, date_trunc('month', coalesce(p_month, (now() at time zone 'Asia/Riyadh')::date))::date);
  v_end := (date_trunc('month', v_from) + interval '1 month')::date - 1;
  -- up to the last day that has both Noon's stock and its movements
  select max(s.day) into v_to from public.noon_recon_stock s
   where s.day between v_from and v_end and s.day <= (select max(day) from public.noon_stock_moves);
  if v_to is not null and exists (select 1 from public.noon_recon_stock where day = v_from - 1) then
    select jsonb_build_object('opening', sum(r.opening), 'inbound', sum(r.inbound), 'outbound', sum(r.outbound), 'customer_return', sum(r.customer_return),
             'vendor_return', sum(r.vendor_return), 'liquidation', sum(r.liquidation), 'transfer', sum(r.transfer), 'lost', sum(r.lost),
             'found', sum(r.found), 'other', sum(r.other), 'expected', sum(r.expected), 'actual', sum(r.actual), 'diff', sum(r.diff),
             'items', count(*), 'matched', count(*) filter (where r.diff = 0), 'short', -coalesce(sum(r.diff) filter (where r.diff < 0), 0),
             'over', coalesce(sum(r.diff) filter (where r.diff > 0), 0))
      into v_stock from app_private.noon_recon_rows(v_from, v_to) r;
  end if;
  return jsonb_build_object(
    'start', v_start, 'month', to_char(v_from, 'YYYY-MM'), 'from', v_from, 'end', v_end, 'to', v_to,
    'stock', v_stock,
    -- showroom → Noon store in Odoo over the same days; that Odoo store is شوب's, the other accounts have none
    'shipped', case when (select n.nspname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                           where c.oid = 'public.products'::regclass) = (select x.schema_name from public.accounts x where x.code = 'shop') then
      (select coalesce(sum(case t.direction when 'in' then t.qty else -t.qty end), 0) from public.odoo_noon_transfers t
        where (t.done_at at time zone 'Asia/Riyadh')::date between v_from and coalesce(v_to, v_end)) end,
    'uninvoiced', case when v_to is not null then jsonb_build_object('opening', app_private.noon_uninvoiced_sum(v_from - 1),
                                                                     'closing', app_private.noon_uninvoiced_sum(v_to)) end,
    'money', (select jsonb_build_object(
        'last_day', (select max(day) from public.noon_statement_lines),
        'unpaid_opening', app_private.noon_unpaid_sum(v_from - 1), 'unpaid_closing', app_private.noon_unpaid_sum(v_end),
        'statements', coalesce(sum(l.total) filter (where l.transaction_type <> 'payment'), 0),
        'paid', -coalesce(sum(l.total) filter (where l.transaction_type = 'payment'), 0),
        'net_proceeds', coalesce(sum(l.net_proceeds), 0), 'referral_fee', coalesce(sum(l.referral_fee), 0),
        'fulfillment_fee', coalesce(sum(l.fulfillment_fee), 0), 'shipping_credits', coalesce(sum(l.shipping_credits), 0),
        'other_order_fees', coalesce(sum(l.other_order_fees), 0), 'order_subsidies', coalesce(sum(l.order_subsidies), 0),
        'non_order_fees', coalesce(sum(l.non_order_fees), 0), 'non_order_subsidies', coalesce(sum(l.non_order_subsidies), 0),
        'balance_transfers', coalesce(sum(l.total) filter (where l.transaction_type = 'balance_transfer'), 0),
        'others', coalesce(sum(l.others) filter (where l.transaction_type not in ('payment', 'balance_transfer')), 0))
       from public.noon_statement_lines l where l.day between v_from and v_end),
    -- the month's statements and transfers, and every earlier statement that was still open when the month began
    'statements', (select coalesce(jsonb_agg(to_jsonb(s) order by s.day, s.kind desc), '[]') from app_private.noon_statement_status(v_end) s
                    where s.day >= v_from or (s.kind <> 'payment' and s.state in ('open', 'paid') and coalesce(s.paid_on, v_from) >= v_from)));
end $$;

create or replace function public.noon_recon_items(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_from date; v_to date;
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  v_from := greatest(app_private.noon_recon_start(), date_trunc('month', coalesce(p_month, (now() at time zone 'Asia/Riyadh')::date))::date);
  select max(s.day) into v_to from public.noon_recon_stock s
   where s.day between v_from and (date_trunc('month', v_from) + interval '1 month')::date - 1 and s.day <= (select max(day) from public.noon_stock_moves);
  if v_to is null or not exists (select 1 from public.noon_recon_stock where day = v_from - 1) then return '[]'; end if;
  return (
    with u as (select x.barcode, count(*)::int units, sum(x.est) est from app_private.noon_uninvoiced(v_to) x where x.state <> 'returning' group by 1)
    select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('title', coalesce(p.product_name, r.title), 'cost', p.final_cost, 'in_catalog', p.sku is not null,
             'uninvoiced', coalesce(u.units, 0), 'uninvoiced_value', round(u.est, 2)) order by abs(r.diff) desc, r.outbound, r.barcode), '[]')
      from app_private.noon_recon_rows(v_from, v_to) r
      left join u using (barcode)
      left join lateral (select q.sku, q.product_name, q.final_cost from public.products q where upper(q.sku) = upper(r.sku) limit 1) p on true
     where r.opening <> 0 or r.actual <> 0 or r.expected <> 0 or r.inbound <> 0 or r.outbound <> 0 or u.units > 0);
end $$;
revoke all on function public.noon_recon(date), public.noon_recon_items(date) from public, anon;
grant execute on function public.noon_recon(date), public.noon_recon_items(date) to authenticated;

select app_private.accounts_sync();
