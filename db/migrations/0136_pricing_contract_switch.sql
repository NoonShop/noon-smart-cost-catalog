-- Noon Smart Cost Catalog — 0136: «الحساب ده عليه عقد مع نون» — one switch per Noon account (owner, 2026-12-28).
-- Off: every category is priced on Noon's normal fees (pricing_categories.contract = null); which category had which
-- contract is kept (app_settings 'pricing_contracts_saved'), so switching it on again puts it back as it was.
-- ميجا has no contract: switched off here.

create or replace function app_private.pricing_contract_set(p_on boolean, p_by uuid default null) returns integer
language plpgsql security definer set search_path = public, app_private as $$
declare n int; v_saved jsonb; v_had boolean;
begin
  v_had := exists (select 1 from public.pricing_categories where contract is not null);
  if p_on is not distinct from v_had then return 0; end if;
  if not p_on then
    insert into public.app_settings (key, value, updated_by)
    select 'pricing_contracts_saved', jsonb_object_agg(code, contract), p_by
      from public.pricing_categories where contract is not null
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
    update public.pricing_categories set contract = null where contract is not null;
    get diagnostics n = row_count;
  else
    select value into v_saved from public.app_settings where key = 'pricing_contracts_saved';
    if v_saved is null or v_saved = '{}'::jsonb then
      raise exception 'مفيش عقد محفوظ للحساب ده يرجع — الفئات اتحددت من غير عقد من الأول' using errcode = 'P0001';
    end if;
    update public.pricing_categories c set contract = (v_saved->>c.code)
     where v_saved ? c.code;
    get diagnostics n = row_count;
  end if;
  insert into public.pricing_change_log (product_id, field, old_value, new_value, changed_by)
  values (null, 'contract', case when v_had then 'on' else 'off' end, case when p_on then 'on' else 'off' end, p_by);
  perform app_private.refresh_all_prices();
  return n;
end $$;
revoke all on function app_private.pricing_contract_set(boolean, uuid) from public, anon, authenticated;

create or replace function public.set_pricing_contract(p_on boolean) returns integer
language plpgsql security definer set search_path = public, app_private as $$
declare v_uid uuid := app_private.require_role(array['admin']::public.app_role[]);
begin
  return app_private.pricing_contract_set(p_on, v_uid);
end $$;
revoke all on function public.set_pricing_contract(boolean) from public, anon;
grant execute on function public.set_pricing_contract(boolean) to authenticated;

select app_private.accounts_sync();

-- ميجا: no contract with Noon (owner, 2026-12-28)
do $$ begin
  if to_regprocedure('acct_mega_private.pricing_contract_set(boolean, uuid)') is not null then
    perform acct_mega_private.pricing_contract_set(false);
  end if;
end $$;
