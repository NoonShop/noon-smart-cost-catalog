-- =====================================================================
-- 0094: الاستقطاعات (تأمينات، ضرايب، صندوق الشهداء، وأي قاعدة تانية).
-- القواعد في hr_settings.deductions، وبتتطبق على الكل أو على موظفين مختارين،
-- وكل موظف ممكن يتشال من قاعدة أو يتحطله مبلغ أو نسبة بتاعته (deduction_overrides)، وليه أجر اشتراك تأميني.
-- القواعد بتبدأ «موقوفة»: المرتبات مش هتتغير لحد ما الـ HR يراجع الأرقام ويشغّلها.
-- الأرقام الافتراضية: قانون التأمينات 148/2019 (11% موظف، 18.75% شركة، أجر اشتراك 2,700–16,700 لسنة 2026)،
-- وشرائح ضريبة المرتبات (إعفاء شخصي 20,000 في السنة)، وصندوق الشهداء 0.05%. تتراجع مع المحاسب.
-- =====================================================================
alter table public.hr_settings add column deductions jsonb not null default '[]'::jsonb;
update public.hr_settings set deductions = '[
  {"id": "insurance", "name": "التأمينات الاجتماعية", "active": false, "kind": "percent", "base": "insured",
   "rate": 11, "employer_rate": 18.75, "min_base": 2700, "max_base": 16700, "pre_tax": true, "scope": "all", "employees": []},
  {"id": "income_tax", "name": "ضريبة كسب العمل", "active": false, "kind": "tax", "exemption": 20000, "scope": "all", "employees": [],
   "brackets": [{"upto": 40000, "rate": 0}, {"upto": 55000, "rate": 10}, {"upto": 70000, "rate": 15}, {"upto": 200000, "rate": 20},
                {"upto": 400000, "rate": 22.5}, {"upto": 1200000, "rate": 25}, {"upto": null, "rate": 27.5}]},
  {"id": "martyrs", "name": "صندوق الشهداء", "active": false, "kind": "percent", "base": "gross", "rate": 0.05, "scope": "all", "employees": []}
]'::jsonb where id = 1;

alter table public.hr_employees add column insured_wage numeric check (insured_wage is null or insured_wage >= 0);   -- أجر الاشتراك التأميني (فاضي = الأساسي)
alter table public.hr_employees add column deduction_overrides jsonb not null default '{}'::jsonb;
