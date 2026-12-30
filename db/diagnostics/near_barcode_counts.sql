-- counts only: cost status per account after the near-barcode search (2026-12-30)
select 'shop' acct, match_status::text st, count(*) from public.products group by 2
union all select 'shop', 'near: taken (one in Odoo)', count(*) from public.products where review_reason like 'الباركود مش متطابق بالظبط%'
union all select 'shop', 'near: several in Odoo', count(*) from public.products where review_reason like 'مفيش صنف بالباركود ده بالظبط%'
union all select 'storeco', match_status::text, count(*) from acct_storeco.products group by 2
union all select 'storeco', 'near: taken (one in Odoo)', count(*) from acct_storeco.products where review_reason like 'الباركود مش متطابق بالظبط%'
union all select 'storeco', 'near: several in Odoo', count(*) from acct_storeco.products where review_reason like 'مفيش صنف بالباركود ده بالظبط%'
union all select 'mega', match_status::text, count(*) from acct_mega.products group by 2
order by 1, 2;
