-- seed_budgets_views.sql
-- 1) Monthly budget caps for the current month.
-- 2) Reporting views the dashboard reads from.
-- Run this in the Supabase SQL editor.

-- Budget caps for this month (edit the numbers to whatever you want)
insert into budgets (category_id, month, amount)
select c.id, date_trunc('month', current_date)::date, b.amt
from (values
    ('Groceries',        400),
    ('Dining & Takeout', 150),
    ('Transport',        120),
    ('Shopping',         100),
    ('Utilities',        250),
    ('Entertainment',     60),
    ('Subscriptions',     40)
) as b(cat, amt)
join categories c on c.name = b.cat
on conflict (category_id, month) do nothing;

-- Spend per category per month (spent = money out, shown as a positive number)
create or replace view v_category_month as
select
    date_trunc('month', t.txn_date)::date as month,
    c.name  as category,
    c.kind  as kind,
    count(*) as txns,
    sum(case when t.amount < 0 then -t.amount else 0 end) as spent,
    sum(t.amount) as net
from transactions t
join categories c on c.id = t.category_id
group by 1, 2, 3;

-- Budget vs actual for each budgeted category/month
create or replace view v_budget_status as
select
    c.name   as category,
    b.month  as month,
    b.amount as budget,
    coalesce(sum(case when t.amount < 0 then -t.amount else 0 end), 0) as spent
from budgets b
join categories c on c.id = b.category_id
left join transactions t
    on t.category_id = b.category_id
   and date_trunc('month', t.txn_date)::date = b.month
group by c.name, b.month, b.amount;

-- Let the dashboard (anon key) read the views and the tables it needs
grant select on v_category_month, v_budget_status to anon, authenticated;
grant select on transactions, categories to anon, authenticated;
