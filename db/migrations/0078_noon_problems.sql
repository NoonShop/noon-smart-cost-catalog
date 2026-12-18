-- =====================================================================
-- Noon Smart Cost Catalog — 0078: every Noon problem of every product, by name, with what to do (2026-12-18)
--
-- The owner: the site showed only "Stock Issues". He wants each product's problem named (stock, content, brand,
-- returned by customers, …), a click on it opening the explanation and what to do — for all products.
-- Sources, all from Noon:
--   · the Offer API's offer issues (why a product is not live) — noon_listing_status.issues;
--   · Noon's content check (QC, missing / invalid fields, rejected pictures, brand) — noon_listing_status.content for
--     products that are not live, and the new noon_content_checks for live ones (read a few hundred a day, every product
--     about once a week);
--   · the FBN inventory report's unsellable pieces by Noon's reason (0077: noon_daily_stock.types).
-- Also: the kind of a lower storefront price (product_noon_prices.kind): 'yours' = your own sale price, 'noon' = a
-- campaign or a Noon discount (Noon's reports don't say who funds it).
-- =====================================================================

create table if not exists public.noon_content_checks (
  partner_sku text primary key,
  sku         text,
  summary     jsonb not null,
  checked_at  timestamptz not null default now()
);
alter table public.noon_content_checks enable row level security;
create policy members_read on public.noon_content_checks for select to authenticated using ((select app_private.is_active_member()));
revoke all on public.noon_content_checks from anon, authenticated;
grant select on public.noon_content_checks to authenticated;

create or replace function public.apply_noon_content_checks(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.noon_content_checks as t (partner_sku, sku, summary, checked_at)
  select distinct on (upper(btrim(r->>'partner_sku'))) btrim(r->>'partner_sku'), nullif(btrim(r->>'sku'), ''), r->'summary', now()
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where coalesce(btrim(r->>'partner_sku'), '') <> '' and jsonb_typeof(r->'summary') = 'object'
  on conflict (partner_sku) do update set sku = coalesce(excluded.sku, t.sku), summary = excluded.summary, checked_at = now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_noon_content_checks(jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_content_checks(jsonb) to service_role;

-- what each problem means and what to do (Arabic, for the owner and the team)
create or replace function app_private.noon_problem_kind(p_kind text, p_label text)
returns jsonb language sql immutable as $$
  select case
    -- offer issues (why not live)
    when p_kind = 'offer' and p_label ilike 'stock%' then jsonb_build_object('k', 'stock_issue', 'group', 'مخزون', 'label', 'مشكلة مخزون في نون',
      'why', 'نون شايف إن المنتج مالوش مخزون قابل للبيع في مستودعاتها، أو إن المخزون اللي وصل عليه مشكلة، فالمنتج مش ظاهر للعميل.',
      'fix', 'شوف المخزون القابل للبيع وغير القابل للبيع للمنتج تحت. لو عندك قطع قابلة للبيع والمنتج لسه مش Live، كلّم مدير الحساب. لو مفيش، ابعت شحنة.')
    when p_kind = 'offer' and p_label ilike '%price%range%' then jsonb_build_object('k', 'price_range', 'group', 'السعر', 'label', 'السعر برا النطاق',
      'why', 'السعر الحالي برا الحد الأدنى أو الأقصى اللي متحدد للمنتج، فنون موقفة العرض.',
      'fix', 'عدّل السعر أو نطاق السعر (الأدنى والأقصى) للمنتج من لوحة نون.')
    when p_kind = 'offer' and p_label ilike '%content%' then jsonb_build_object('k', 'content_issue', 'group', 'محتوى', 'label', 'مشكلة في المحتوى',
      'why', 'نون واقفة المنتج بسبب المحتوى: خانة ناقصة أو غلط، صورة مرفوضة، أو مرفوض في الجودة.',
      'fix', 'افتح تفاصيل المحتوى تحت وصلّح كل نقطة مكتوبة في لوحة نون، وبعدها نون بتراجعه تاني.')
    when p_kind = 'offer' and p_label ilike '%inactive%' then jsonb_build_object('k', 'inactive', 'group', 'حالة المنتج', 'label', 'المنتج متوقف',
      'why', 'المنتج متقفل (Inactive) من ناحيتك أو من نون، فمش بيتباع.',
      'fix', 'فعّل المنتج من لوحة نون لو المفروض يتباع، ولو مقفول من نون اسأل مدير الحساب عن السبب.')
    when p_kind = 'offer' and p_label ilike '%brand%' then jsonb_build_object('k', 'brand_gated', 'group', 'علامة تجارية', 'label', 'البراند محتاج موافقة',
      'why', 'البراند ده محكوم عند نون، ومينفعش يتباع غير بموافقة أو بمستندات من صاحب العلامة.',
      'fix', 'قدّم لنون مستندات البراند (تفويض أو فاتورة من الوكيل) من لوحة نون أو عن طريق مدير الحساب.')
    when p_kind = 'offer' then jsonb_build_object('k', 'offer_other', 'group', 'نون', 'label', coalesce(nullif(p_label, ''), 'مشكلة من نون'),
      'why', 'نون كاتبة السبب ده على المنتج، وهو مش ظاهر للعميل بسببه.', 'fix', 'اقرا شرح نون تحت، ولو مش واضح اسأل مدير الحساب.')
    -- content check
    when p_kind = 'content' and p_label ilike '%brand%' then jsonb_build_object('k', 'content_brand', 'group', 'علامة تجارية', 'label', 'مشكلة في العلامة التجارية',
      'why', 'نون شايفة إن البراند المكتوب مش مطابق للمنتج أو مش مقبول.',
      'fix', 'راجع اسم البراند في المحتوى وخلّيه زي اللي على العبوة بالظبط، أو قدّم مستندات البراند.')
    when p_kind = 'content' and (p_label ilike 'QC%' or p_label ilike '%QC_REJECTED%') then jsonb_build_object('k', 'qc', 'group', 'محتوى', 'label', 'مرفوض في مراجعة الجودة',
      'why', 'نون راجعت المحتوى ورفضته، والسبب مكتوب تحت.', 'fix', 'صلّح السبب المكتوب في المحتوى من لوحة نون وابعته للمراجعة تاني.')
    when p_kind = 'content' and (p_label ilike 'صورة%' or p_label ilike '%IMAGE%') then jsonb_build_object('k', 'image', 'group', 'محتوى', 'label', 'مشكلة في الصور',
      'why', 'صورة أو أكتر اترفضت أو مش ظاهرة. ده كمان بيحصل لما اللي بيوصل للعميل مش شبه الصورة.',
      'fix', 'ارفع صور واضحة للمنتج نفسه بنفس العبوة اللي بتتشحن، خلفية بيضا، من غير كلام زيادة.')
    when p_kind = 'content' and p_label ilike 'خانة%' then jsonb_build_object('k', 'fields', 'group', 'محتوى', 'label', 'خانات ناقصة أو غلط',
      'why', 'فيه بيانات مطلوبة ناقصة أو قيمتها مش مقبولة عند نون.', 'fix', 'كمّل الخانات المكتوبة تحت من لوحة نون.')
    when p_kind = 'content' then jsonb_build_object('k', 'content_other', 'group', 'محتوى', 'label', 'ملاحظة في المحتوى',
      'why', 'نون كاتبة الملاحظة دي على محتوى المنتج.', 'fix', 'راجعها في لوحة نون وصلّحها.')
    -- FBN unsellable pieces
    when p_kind = 'stock' and p_label ilike '%inbound%qc%' then jsonb_build_object('k', 'inbound_qc', 'group', 'مخزون غير قابل للبيع', 'label', 'فشل فحص الاستلام',
      'why', 'قطع وصلت مستودع نون واترفضت في فحص الاستلام: غالبًا الليبل أو الباركود أو التغليف، أو إن المنتج مختلف عن المسجل.',
      'fix', 'اطلب سحبها من نون، وصلّح السبب (الليبل، التغليف، الباركود) قبل الشحنة الجاية.')
    when p_kind = 'stock' and p_label ilike 'customer return%' then jsonb_build_object('k', 'returns', 'group', 'مخزون غير قابل للبيع', 'label', 'مرتجعات عملاء',
      'why', 'قطع رجّعها عملاء ولسه مش راجعة للبيع. لو كتير، غالبًا المنتج مختلف عن الصور أو الوصف، أو فيه عيب.',
      'fix', 'شوف أسباب المرتجعات في لوحة نون. لو اللي بيوصل مش زي الصورة صلّح الصور والوصف، واسحب القطع اللي مش هترجع تتباع.')
    when p_kind = 'stock' and p_label ilike 'research%' then jsonb_build_object('k', 'researching', 'group', 'مخزون غير قابل للبيع', 'label', 'تحت المراجعة في نون',
      'why', 'نون بتراجع القطع دي (غالبًا فرق في العدّ أو في الليبل) ومش بتبيعها لحد ما تخلص.',
      'fix', 'تابعها؛ لو فضلت أكتر من أسبوعين افتح تذكرة مع نون أو كلّم مدير الحساب.')
    when p_kind = 'stock' and p_label ilike 'damage%' then jsonb_build_object('k', 'damaged', 'group', 'مخزون غير قابل للبيع', 'label', 'قطع تالفة',
      'why', 'قطع اتسجلت تالفة في مستودع نون.', 'fix', 'لو التلف حصل عند نون اطلب تعويض؛ غير كده اطلب سحبها.')
    when p_kind = 'stock' and p_label ilike 'mislabel%' then jsonb_build_object('k', 'mislabel', 'group', 'مخزون غير قابل للبيع', 'label', 'ليبل غلط',
      'why', 'الليبل أو الباركود على القطع مش مطابق للمنتج المسجل.', 'fix', 'صحّح الليبل والباركود في الشحنات الجاية واطلب سحب القطع دي أو إعادة تلبيلها.')
    when p_kind = 'stock' and p_label ilike 'non delivered%' then jsonb_build_object('k', 'not_delivered', 'group', 'مخزون غير قابل للبيع', 'label', 'مرتجع ما اتسلّمش',
      'why', 'طلبات ما وصلتش للعميل ورجعت المستودع، ولسه بتتفحص.', 'fix', 'غالبًا بترجع قابلة للبيع بعد الفحص؛ تابعها.')
    when p_kind = 'stock' and p_label ilike 'expire%' then jsonb_build_object('k', 'expired', 'group', 'مخزون غير قابل للبيع', 'label', 'منتهية الصلاحية',
      'why', 'قطع صلاحيتها خلصت في مستودع نون.', 'fix', 'اطلب سحبها، وراجع تواريخ الصلاحية في الشحنات الجاية.')
    when p_kind = 'stock' then jsonb_build_object('k', 'unsellable_other', 'group', 'مخزون غير قابل للبيع', 'label', 'غير قابل للبيع: ' || coalesce(p_label, ''),
      'why', 'قطع مش قابلة للبيع في مستودع نون بالسبب ده.', 'fix', 'راجعها في لوحة نون (المخزون غير القابل للبيع) واطلب سحبها لو مش هترجع تتباع.')
  end
$$;

-- every problem of one product (null-safe), most serious first
create or replace function app_private.noon_problems_of(p_sku text, p_psku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with l as (select * from public.noon_listing_status where upper(btrim(partner_sku)) = upper(btrim(p_psku)) limit 1),
  c as (select summary, checked_at from public.noon_content_checks where upper(btrim(partner_sku)) = upper(btrim(p_psku)) limit 1),
  st as (select types, day from public.noon_daily_stock where upper(sku) = upper(p_sku) and types is not null order by day desc limit 1),
  offer as (
    select app_private.noon_problem_kind('offer', coalesce(i->>'reason', i->>'subreason')) || jsonb_build_object(
             'noon', concat_ws(' — ', nullif(i->>'reason', ''), nullif(i->>'subreason', ''), nullif(i->>'description', '')), 'src', 'offer', 'rank', 1) as x
      from l, jsonb_array_elements(case when jsonb_typeof(l.issues) = 'array' then l.issues else '[]' end) i
     where l.error is null),
  cont as (
    select app_private.noon_problem_kind('content', t) || jsonb_build_object('noon', t, 'src', 'content', 'rank', 2,
             'at', coalesce((select checked_at from c), (select checked_at from l))) as x
      from (select jsonb_array_elements_text(coalesce(
              case when (select live from l) is false then (select content from l)->'problems' end,
              (select summary from c)->'problems', '[]')) as t) z
     where t not ilike 'QC لسه بيتراجع%'),
  unsell as (
    select app_private.noon_problem_kind('stock', k) || jsonb_build_object('noon', k, 'qty', (v #>> '{}')::int, 'src', 'stock', 'rank', 3,
             'at', (select day from st)) as x
      from st, jsonb_each(st.types) e(k, v)
     where lower(k) not in ('saleable', 'sellable') and coalesce((v #>> '{}')::int, 0) > 0)
  select coalesce(jsonb_agg(x order by (x->>'rank')::int), '[]'::jsonb)
    from (select x from offer union all select x from cont union all select x from unsell) a
$$;
revoke all on function app_private.noon_problems_of(text, text) from public, anon, authenticated;

-- one product (the product page)
create or replace function public.product_noon_problems(p_sku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select case when (select app_private.is_active_member()) then (
    select jsonb_build_object('problems', app_private.noon_problems_of(p.sku, p.partner_sku),
                              'saleable', (select coalesce((types->>'saleable')::int, (types->>'sellable')::int)
                                             from public.noon_daily_stock s where upper(s.sku) = upper(p.sku) and types is not null order by day desc limit 1),
                              'content_at', (select checked_at from public.noon_content_checks c where upper(btrim(c.partner_sku)) = upper(btrim(p.partner_sku))))
      from public.products p where upper(p.sku) = upper(btrim(p_sku)) limit 1) end
$$;
revoke all on function public.product_noon_problems(text) from public, anon;
grant execute on function public.product_noon_problems(text) to authenticated;

-- every product with at least one problem (the «مشاكل نون» page)
create or replace function public.noon_problems()
returns table (id bigint, sku text, product_name text, live boolean, stock integer, problems jsonb)
language sql stable security definer set search_path = public, app_private as $$
  with cand as (
    select p.id, p.sku, p.partner_sku, p.product_name from public.products p
     where (select app_private.is_active_member())
       and (exists (select 1 from public.noon_listing_status l where upper(btrim(l.partner_sku)) = upper(btrim(p.partner_sku))
                     and l.error is null and (jsonb_array_length(coalesce(l.issues, '[]')) > 0 or l.live is false))
         or exists (select 1 from public.noon_content_checks c where upper(btrim(c.partner_sku)) = upper(btrim(p.partner_sku))
                     and jsonb_array_length(coalesce(c.summary->'problems', '[]')) > 0)
         or exists (select 1 from (select types from public.noon_daily_stock s where upper(s.sku) = upper(p.sku) and types is not null
                                    order by day desc limit 1) t, jsonb_each(t.types) e(k, v)
                     where lower(k) not in ('saleable', 'sellable') and (v #>> '{}')::int > 0)))
  select c.id, c.sku, c.product_name,
         (select live from public.noon_listing_status l where upper(btrim(l.partner_sku)) = upper(btrim(c.partner_sku)) limit 1),
         (select qty from public.noon_daily_stock s where upper(s.sku) = upper(c.sku) order by day desc limit 1),
         app_private.noon_problems_of(c.sku, c.partner_sku)
    from cand c
$$;
revoke all on function public.noon_problems() from public, anon;
grant execute on function public.noon_problems() to authenticated;

-- the kind of a lower storefront price
create or replace function public.product_noon_prices(p_sku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select case when (select app_private.is_active_member()) then (
    select jsonb_build_object('final', p.noon_price, 'basis', p.noon_price_basis, 'base', p.noon_base_price,
                              'promo', p.noon_base_price is not null and p.noon_price < p.noon_base_price - 0.01,
                              'kind', case when not (p.noon_base_price is not null and p.noon_price < p.noon_base_price - 0.01) then null
                                           when o.sale_price is not null and abs(o.sale_price - p.noon_price) <= 0.01
                                                and (o.sale_start is null or o.sale_start <= current_date)
                                                and (o.sale_end is null or o.sale_end >= current_date) then 'yours'
                                           else 'noon' end,
                              'sale_end', o.sale_end)
      from public.products p left join public.noon_offers o on upper(o.partner_sku) = upper(p.partner_sku)
     where upper(p.sku) = upper(btrim(p_sku)) limit 1) end
$$;
