-- How many products are «losing» now (margin under 1 %), and how many were flagged under the old rules (counts only)
select count(*) filter (where pp.margin_now < 0.01) losing_now,
       count(*) filter (where pp.margin_now < 0.01 and coalesce(m.stock_qty, 0) > 0) losing_with_stock,
       count(*) filter (where pp.margin_now >= 0.01 and pp.margin_now < 0.15) were_below_target_now_fine
  from public.product_prices pp left join public.product_movement m on m.product_id = pp.product_id;
