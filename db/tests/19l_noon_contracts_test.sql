-- 0060: «عقود نون» is gone again (0059 then 0060)
\set ON_ERROR_STOP 1
\pset tuples_only on
do $$
begin
  assert to_regclass('public.noon_contracts') is null and to_regclass('public.noon_classes') is null, 'tables gone';
  assert to_regprocedure('public.noon_contracts_info()') is null, 'functions gone';
  assert not exists (select 1 from public.app_settings where key = 'listing_rules'), 'setting gone';
end $$;
\echo 'noon contracts removed'
