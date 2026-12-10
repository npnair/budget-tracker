-- Budget Tracker — v1 schema (Postgres / Supabase)
-- Single-user for now. See the note at the bottom before you put it on publik.

-- ---------------------------------------------------------------------------
-- Categories: what spend gets tagged as (Groceries, Dining, etc.)
-- parent_id lets you nest (e.g. "Food" > "Groceries") later; leave null for now.
-- ---------------------------------------------------------------------------
create table categories (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  kind       text not null default 'expense'
               check (kind in ('expense', 'income', 'transfer')),
  parent_id  uuid references categories(id),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Accounts: one per card/bank statement the user imports.
-- ---------------------------------------------------------------------------
create table accounts (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,              -- "Chase Checking", "Amex"
  type       text,                       -- checking / credit / savings
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Import batches: provenance for each CSV upload (which file, how many rows).
-- Lets you undo a bad import and shows your pipeline is auditable.
-- ---------------------------------------------------------------------------
create table import_batches (
  id          uuid primary key default gen_random_uuid(),
  account_id  uuid references accounts(id),
  filename    text,
  row_count   int,
  imported_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Transactions: the heart of it. Every row from a CSV lands here.
--   amount: negative = money out, positive = income/refund
--   raw_description: the original string from the bank
--   description:     your cleaned/normalized merchant name
--   source:          'csv' now; 'plaid'/'simplefin' can write here later
--   fingerprint:     dedupe key, so re-importing overlapping dates is safe
-- The UNIQUE(fingerprint) is what makes imports idempotent (see note below).
-- ---------------------------------------------------------------------------
create table transactions (
  id              uuid primary key default gen_random_uuid(),
  account_id      uuid references accounts(id),
  txn_date        date not null,
  raw_description text not null,
  description     text not null,
  amount          numeric(12,2) not null,
  category_id     uuid references categories(id),
  source          text not null default 'csv',
  import_batch_id uuid references import_batches(id),
  fingerprint     text not null,
  created_at      timestamptz not null default now(),
  unique (fingerprint)
);

create index idx_txn_date     on transactions (txn_date);
create index idx_txn_category on transactions (category_id);

-- ---------------------------------------------------------------------------
-- Rules: keyword/regex -> category. First match by priority wins.
-- ---------------------------------------------------------------------------
create table rules (
  id          uuid primary key default gen_random_uuid(),
  pattern     text not null,            -- e.g. "trader joe"
  match_type  text not null default 'contains'
                check (match_type in ('contains', 'regex', 'exact')),
  category_id uuid references categories(id) not null,
  priority    int  not null default 100,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Merchant map: learned mappings. When the user recategorizes a merchant,
-- upsert here so it sticks next time. This is the "learns from corrections"
-- feature, and it's the nicest data-engineering detail to talk about.
-- ---------------------------------------------------------------------------
create table merchant_map (
  normalized_merchant text primary key,
  category_id         uuid references categories(id) not null,
  updated_at          timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Budgets: monthly cap per category. month = first day of the month.
-- ---------------------------------------------------------------------------
create table budgets (
  id          uuid primary key default gen_random_uuid(),
  category_id uuid references categories(id) not null,
  month       date not null,
  amount      numeric(12,2) not null,
  unique (category_id, month)
);

-- ---------------------------------------------------------------------------
-- A few sensible default categories so the app isn't empty on first run.
-- ---------------------------------------------------------------------------
insert into categories (name, kind) values
  ('Groceries', 'expense'),
  ('Dining & Takeout', 'expense'),
  ('Transport', 'expense'),
  ('Rent & Housing', 'expense'),
  ('Utilities', 'expense'),
  ('Shopping', 'expense'),
  ('Entertainment', 'expense'),
  ('Health', 'expense'),
  ('Subscriptions', 'expense'),
  ('Income', 'income'),
  ('Transfer', 'transfer'),
  ('Uncategorized', 'expense');

-- ---------------------------------------------------------------------------
-- WHEN YOU PUT THIS ON PUBLIK (multi-user) — do NOT do this yet:
--   1. Add `user_id uuid references auth.users(id)` to accounts, categories,
--      rules, budgets.
--   2. Turn on Row Level Security and add a policy so each user sees only
--      their own rows. Supabase Auth gives you this almost for free.
-- Skip it for v1. Smallest shippable thing first.
-- ---------------------------------------------------------------------------
