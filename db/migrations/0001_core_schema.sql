-- =====================================================================
-- Noon Smart Cost Catalog — 0001: core schema
-- Standard PostgreSQL (15+). Supabase-specific references are limited to
-- auth.users / auth.uid() / auth.role() (see 0003_security.sql).
-- =====================================================================

-- ---------- Enums ----------
create type public.discount_type as enum ('percent', 'fixed');

create type public.match_status as enum (
  'not_checked',             -- لم يُفحص بعد
  'matched',                 -- تكلفة معتمدة من طلب شراء لمشتري من الفريق
  'no_barcode',              -- المنتج بلا باركود
  'barcode_not_in_odoo',     -- الباركود غير موجود في Odoo
  'multiple_odoo_products',  -- الباركود يؤدي لأكثر من منتج في Odoo
  'no_team_po',              -- لا يوجد طلب شراء لمشتري من الفريق
  'ambiguous_po_lines',      -- أكثر من سطر/طلب غير محسوم في أحدث تاريخ
  'discount_exceeds_cost',   -- الخصم الثابت أكبر من التكلفة بعد التحديث
  'barcode_changed',         -- تغيّر الباركود في الاستيراد — التكلفة محفوظة لحد التحديث الجاي
  'odoo_error'               -- خطأ اتصال/قراءة أثناء الفحص
);

create type public.cost_change_type as enum ('odoo_refresh', 'manual_quantity', 'manual_discount');
create type public.price_source     as enum ('excel', 'api', 'manual');
create type public.app_role         as enum ('admin', 'editor', 'viewer');
create type public.run_status       as enum ('running', 'completed', 'failed');
create type public.run_trigger      as enum ('scheduled', 'manual');
create type public.import_row_action as enum ('new', 'updated', 'unchanged', 'error');

-- ---------- Users / roles ----------
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  full_name   text,
  email       text,
  role        public.app_role not null default 'viewer',
  active      boolean not null default false,   -- invite-only: admin activates
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- ---------- Run logs (defined first: referenced by history tables) ----------
create table public.import_runs (
  id               bigint generated always as identity primary key,
  source           public.price_source not null check (source in ('excel', 'api')),
  file_name        text,
  file_path        text,                       -- path in storage
  column_mapping   jsonb not null default '{}',
  status           public.run_status not null default 'running',
  total_rows       integer not null default 0,
  new_count        integer not null default 0,
  updated_count    integer not null default 0,
  unchanged_count  integer not null default 0,
  error_count      integer not null default 0,
  needs_cost_count integer not null default 0,
  error_message    text,
  started_by       uuid,
  started_at       timestamptz not null default now(),
  finished_at      timestamptz
);

create table public.cost_runs (
  id             bigint generated always as identity primary key,
  trigger        public.run_trigger not null,
  status         public.run_status not null default 'running',
  counts         jsonb not null default '{}',
  error_message  text,
  started_by     uuid,
  started_at     timestamptz not null default now(),
  finished_at    timestamptz
);

-- ---------- Catalog ----------
create table public.products (
  id                     bigint generated always as identity primary key,
  sku                    text not null,          -- Noon SKU — the unique key
  partner_sku            text,                   -- used by Noon Pricing API; not unique
  product_name           text,
  barcode                text,                   -- NOT unique: several SKUs may share it
  category               text,
  noon_url               text,

  noon_price             numeric(12,2) check (noon_price >= 0),
  noon_price_source      public.price_source,
  noon_price_updated_at  timestamptz,

  quantity               integer not null default 1 check (quantity >= 1),  -- pieces inside the SKU (manual)
  discount_value         numeric(12,4) check (discount_value >= 0),          -- manual
  discount_type          public.discount_type,                               -- manual

  unit_price             numeric(14,4) check (unit_price >= 0),  -- as in Odoo PO line; never edited manually
  uom_name               text,                                   -- as in Odoo, informational
  gross_cost             numeric(14,4),
  final_cost             numeric(14,4) check (final_cost >= 0),

  cost_source_po         text,
  cost_source_po_id      integer,
  cost_source_po_line_id integer,
  cost_buyer_name        text,
  cost_buyer_odoo_id     integer,
  cost_order_date        timestamptz,
  odoo_product_id        integer,
  odoo_product_ref       text,
  cost_updated_at        timestamptz,

  match_status           public.match_status not null default 'not_checked',
  review_reason          text,
  last_checked_at        timestamptz,

  extra                  jsonb not null default '{}',   -- room for profitability / fees / taxes later
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),

  constraint products_sku_not_blank   check (btrim(sku) <> ''),
  constraint products_discount_pair   check ((discount_value is null) = (discount_type is null)),
  constraint products_percent_range   check (discount_type is distinct from 'percent' or discount_value <= 100)
);

create unique index products_sku_key        on public.products (upper(sku));
create index products_barcode_idx           on public.products (barcode);
create index products_partner_sku_idx       on public.products (partner_sku);
create index products_match_status_idx      on public.products (match_status);
create index products_category_idx          on public.products (category);
create index products_cost_updated_at_idx   on public.products (cost_updated_at desc);

-- ---------- Cost history (append-only) ----------
create table public.cost_history (
  id                        bigint generated always as identity primary key,
  product_id                bigint not null references public.products (id),
  sku                       text not null,
  change_type               public.cost_change_type not null,

  previous_unit_price       numeric(14,4),
  new_unit_price            numeric(14,4),
  previous_final_cost       numeric(14,4),
  new_final_cost            numeric(14,4),
  gross_cost                numeric(14,4),

  previous_quantity         integer,
  quantity                  integer not null,
  previous_discount_value   numeric(12,4),
  previous_discount_type    public.discount_type,
  discount_value            numeric(12,4),
  discount_type             public.discount_type,

  source_po                 text,
  source_po_id              integer,
  source_po_line_id         integer,
  buyer_name                text,
  buyer_odoo_id             integer,
  order_date                timestamptz,
  odoo_product_id           integer,
  odoo_product_ref          text,
  uom_name                  text,

  note                      text,
  cost_run_id               bigint references public.cost_runs (id),
  changed_by                uuid,
  created_at                timestamptz not null default now()   -- Update Date
);
create index cost_history_product_idx on public.cost_history (product_id, created_at desc);

-- ---------- Noon selling-price history (separate from cost) ----------
create table public.noon_price_history (
  id              bigint generated always as identity primary key,
  product_id      bigint not null references public.products (id),
  sku             text not null,
  previous_price  numeric(12,2),
  new_price       numeric(12,2),
  source          public.price_source not null,
  import_run_id   bigint references public.import_runs (id),
  changed_by      uuid,
  created_at      timestamptz not null default now()
);
create index noon_price_history_product_idx on public.noon_price_history (product_id, created_at desc);

-- ---------- Per-row / per-product run results (append-only) ----------
create table public.import_row_results (
  id             bigint generated always as identity primary key,
  import_run_id  bigint not null references public.import_runs (id),
  row_no         integer,
  sku            text,
  action         public.import_row_action not null,
  changes        jsonb not null default '{}',
  error          text,
  created_at     timestamptz not null default now()
);
create index import_row_results_run_idx on public.import_row_results (import_run_id);

create table public.cost_run_results (
  id           bigint generated always as identity primary key,
  cost_run_id  bigint not null references public.cost_runs (id),
  product_id   bigint not null references public.products (id),
  sku          text not null,
  outcome      public.match_status not null,
  result       text not null check (result in ('cost_updated', 'cost_unchanged', 'review')),
  reason       text,
  details      jsonb not null default '{}',   -- candidates from Odoo, PO lines, etc.
  created_at   timestamptz not null default now(),
  unique (cost_run_id, product_id)
);

-- ---------- Settings ----------
create table public.noon_buyers (
  id                 bigint generated always as identity primary key,
  display_name_ar    text not null unique,
  odoo_user_id       integer unique,          -- matching is done by this id (filled after Odoo discovery)
  odoo_display_name  text,
  active             boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create table public.column_mappings (
  id          bigint generated always as identity primary key,
  name        text not null unique,
  mapping     jsonb not null,                 -- {"sku": "<column header>", ...}
  updated_by  uuid,
  updated_at  timestamptz not null default now()
);

create table public.app_settings (
  key         text primary key,
  value       jsonb not null,
  updated_by  uuid,
  updated_at  timestamptz not null default now()
);
