# Budget Tracker

A personal-finance pipeline and dashboard: import a bank or card CSV, clean and categorize each
transaction, load it into Postgres, and show spending against monthly budgets.

It is CSV-first by design. There is no bank sync and no bank login: you export a statement from
your bank and import the file. That keeps it free to run and keeps bank credentials out of it.

This is a personal project, tested on a 25-row sample statement (`sample_transactions.csv`).

![Dashboard](docs/dashboard.png)

## How it works

```
bank CSV ──> import_transactions.py ──> Postgres (Supabase) ──> SQL views ──> index.html
             parse, clean, categorize,                         v_category_month   Chart.js
             fingerprint, bulk insert                          v_budget_status    dashboard
```

1. **Parse.** `import_transactions.py` reads the CSV with a configurable column map, accepts
   several date formats, and handles `$`, commas and `(12.34)`-style negatives.
2. **Clean.** Merchant descriptions are normalized with regex: lowercased, long digit runs (store
   and transaction IDs) and punctuation removed, so `AMZN MKTP US*2V4...` and `AMZN MKTP US*9K1...`
   collapse to the same merchant.
3. **Categorize.** Rule-based, not machine learning. A learned mapping in `merchant_map` wins
   first; otherwise rules are checked in priority order (`contains`, `exact` or `regex`), and the
   first match wins. Lower priority numbers run first, which is how "uber eats" goes to Dining
   before "uber" can claim it for Transport. Anything unmatched is Uncategorized.
4. **Load idempotently.** Each row gets a SHA-256 fingerprint of account, date, amount and raw
   description. `transactions.fingerprint` is `UNIQUE`, and the bulk insert uses
   `ON CONFLICT (fingerprint) DO NOTHING`, so re-importing a statement with overlapping dates never
   double-counts. Each import is recorded in `import_batches` with its filename and row count.
5. **Correct.** Each transaction in the dashboard has a category picker. Changing it calls
   `recategorize_merchant()` (`merchant_corrections.sql`), a Postgres function that, in one
   transaction, upserts the merchant into `merchant_map` and re-tags every past transaction with
   the same cleaned merchant name. Because the importer checks `merchant_map` before the rules,
   future imports use the correction too. A correction applies per cleaned merchant name, so it is
   only as good as the regex cleaning in step 2.
6. **Report.** Two SQL views do the aggregation: `v_category_month` (spend per category per month)
   and `v_budget_status` (budget vs. actual). The dashboard reads them through the Supabase REST API.

## Schema

Seven tables in `schema.sql`: `accounts`, `transactions`, `categories`, `rules`, `budgets`,
`merchant_map`, `import_batches`.

## Stack

Python (psycopg2), PostgreSQL on Supabase, SQL, JavaScript, Chart.js. No framework.

## Run it

1. Create a Supabase project and run, in the SQL editor, in order: `schema.sql`,
   `seed_rules.sql`, `seed_budgets_views.sql`, `merchant_corrections.sql`.
2. Create `.env` next to the script with your connection string (never commit it):
   ```
   DATABASE_URL=postgresql://postgres:<password>@db.<project>.supabase.co:5432/postgres
   ```
3. Import:
   ```
   pip install psycopg2-binary python-dotenv
   python import_transactions.py sample_transactions.csv --account "Chase Checking"
   ```
   Run it twice: the second run reports every row as a skipped duplicate.
4. Copy `config.example.js` to `config.js` (gitignored), add your project URL and publishable
   key, and open `index.html` in a browser.

## Status and next steps

Done: schema, import pipeline, rule-based categorization, reporting views, dashboard,
category corrections that write to `merchant_map`.

Not built yet:
- Multi-user support (Supabase Auth plus row-level security per user).
- Web-based CSV upload in place of the local Python script, and a hosted deployment.
