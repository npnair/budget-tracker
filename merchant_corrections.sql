-- merchant_corrections.sql
-- Learn-from-corrections: when the user changes a transaction's category in the
-- dashboard, remember it for that merchant and apply it to every past
-- transaction from the same merchant, in one transaction.
-- import_transactions.py already checks merchant_map before the rules, so
-- future imports pick the correction up with no code change.
-- Run this in the Supabase SQL editor after seed_budgets_views.sql.

create or replace function recategorize_merchant(p_merchant text, p_category_id uuid)
returns int
language plpgsql
as $$
declare
  n int;
begin
  insert into merchant_map (normalized_merchant, category_id, updated_at)
  values (p_merchant, p_category_id, now())
  on conflict (normalized_merchant)
  do update set category_id = excluded.category_id, updated_at = now();

  update transactions
     set category_id = p_category_id
   where description = p_merchant
     and category_id is distinct from p_category_id;
  get diagnostics n = row_count;

  return n;  -- how many existing transactions were re-tagged
end;
$$;

-- The dashboard calls this through the REST API with the publishable key.
-- Single-user v1: RLS is off. Before multi-user, scope this to auth.uid().
grant execute on function recategorize_merchant(text, uuid) to anon, authenticated;
