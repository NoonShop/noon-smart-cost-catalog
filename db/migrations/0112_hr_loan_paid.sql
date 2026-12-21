-- 0112: قسط السلفة اللي المرتب ما شالوش بيتأجل لوحده.
-- لما شهر يتعتمد، اللي اتخصم فعلاً من كل سلفة بيتسجل في hr_loans.paid ({"2026-12": 3600, ...}).
-- باقي السلفة بيتحسب من المسجّل (والشهور اللي ما اتعتمدتش بالقسط المعتاد)، فالفرق بيتأخر لآخر السلفة.
-- لما الشهر يتفتح تاني التسجيل بيتشال، ولما يتعتمد تاني بيتسجل من جديد.
-- بيتعمل في trigger على hr_payroll_runs، فمفيش اعتماد يفلت من غير تسجيل.

alter table public.hr_loans add column if not exists paid jsonb not null default '{}'::jsonb;

create or replace function app_private.hr_payroll_loans_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare l jsonb; ll jsonb;
begin
  if tg_op in ('UPDATE', 'DELETE') then
    update public.hr_loans set paid = paid - old.period_key where paid ? old.period_key;
  end if;
  if tg_op in ('INSERT', 'UPDATE') and new.status = 'approved' then
    for l in select * from jsonb_array_elements(coalesce(new.data->'lines', '[]'::jsonb)) loop
      for ll in select * from jsonb_array_elements(coalesce(l->'loan_lines', '[]'::jsonb)) loop
        update public.hr_loans
           set paid = paid || jsonb_build_object(new.period_key, round(coalesce((ll->>'taken')::numeric, 0), 2))
         where id = (ll->>'id')::uuid;
      end loop;
    end loop;
  end if;
  return null;
end $$;
revoke all on function app_private.hr_payroll_loans_sync() from public, anon, authenticated;

drop trigger if exists hr_payroll_loans_sync on public.hr_payroll_runs;
create trigger hr_payroll_loans_sync after insert or update or delete on public.hr_payroll_runs
  for each row execute function app_private.hr_payroll_loans_sync();
