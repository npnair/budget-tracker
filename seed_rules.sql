-- seed_rules.sql
-- 1) Populate the rules table (merchant keyword -> category).
-- 2) Re-categorize the transactions you already imported.
-- Run this in the Supabase SQL editor.
--
-- Patterns are lowercase because they're matched against the cleaned
-- `description` column. Lower priority number = checked first, so
-- "uber eats" (Dining) beats "uber" (Transport).

insert into rules (pattern, match_type, category_id, priority)
select r.pattern, 'contains', c.id, r.priority
from (values
    ('uber eats',  'Dining & Takeout', 10),
    ('doordash',   'Dining & Takeout', 20),
    ('starbucks',  'Dining & Takeout', 20),
    ('chipotle',   'Dining & Takeout', 20),
    ('mcdonald',   'Dining & Takeout', 20),
    ('trader joe', 'Groceries',        20),
    ('safeway',    'Groceries',        20),
    ('whole foods','Groceries',        20),
    ('costco',     'Groceries',        20),
    ('uber',       'Transport',       100),
    ('shell',      'Transport',       100),
    ('chevron',    'Transport',       100),
    ('netflix',    'Subscriptions',    20),
    ('spotify',    'Subscriptions',    20),
    ('apple com',  'Subscriptions',    20),
    ('comcast',    'Utilities',        20),
    ('xfinity',    'Utilities',        20),
    ('pg&e',       'Utilities',        20),
    ('amzn',       'Shopping',         20),
    ('target',     'Shopping',         20),
    ('regal',      'Entertainment',    20),
    ('payroll',    'Income',           20),
    ('venmo',      'Transfer',         20)
) as r(pattern, cat, priority)
join categories c on c.name = r.cat;

-- One-time backfill: apply the rules to rows that are still Uncategorized.
-- distinct on + order by priority makes the lowest-priority rule win per row.
update transactions t
set category_id = sub.category_id
from (
    select distinct on (tx.id) tx.id as txn_id, r.category_id
    from transactions tx
    join rules r on tx.description like '%' || r.pattern || '%'
    where tx.category_id = (select id from categories where name = 'Uncategorized')
    order by tx.id, r.priority asc
) sub
where t.id = sub.txn_id;
