"""
import_transactions.py
Reads a bank/card CSV, cleans and categorizes each row, and loads it into the
budget-tracker Postgres database.

Idempotent: re-running on overlapping dates will NOT create duplicates, thanks
to the UNIQUE(fingerprint) constraint + ON CONFLICT DO NOTHING.

Setup:
    pip install psycopg2-binary python-dotenv
    # create a .env file next to this script with:
    #   DATABASE_URL=postgresql://postgres:[YOUR-PASSWORD]@db.xxxx.supabase.co:5432/postgres
    # (get the exact string from Supabase > Connect > "ORMs" or "Direct connection")

Usage:
    python import_transactions.py statement.csv --account "Chase Checking"
"""

import argparse
import csv
import hashlib
import os
import re
from datetime import datetime

import psycopg2
from psycopg2.extras import execute_values
from dotenv import load_dotenv

# ===========================================================================
# EDIT THIS to match YOUR bank's CSV header row.
# Open your CSV, look at the top line, and set the column names below.
# ===========================================================================
COLUMN_MAP = {
    "date": "Date",            # column with the transaction date
    "description": "Description",
    "amount": "Amount",        # one signed column: negative = money out
}
DATE_FORMATS = ["%Y-%m-%d", "%m/%d/%Y", "%m/%d/%y"]
# ===========================================================================


def parse_date(value):
    for fmt in DATE_FORMATS:
        try:
            return datetime.strptime(value.strip(), fmt).date()
        except ValueError:
            continue
    raise ValueError(f"Unrecognized date format: {value!r}")


def parse_amount(row):
    raw = row[COLUMN_MAP["amount"]].replace("$", "").replace(",", "").strip()
    # some banks write negatives in parentheses: (12.34) -> -12.34
    if raw.startswith("(") and raw.endswith(")"):
        raw = "-" + raw[1:-1]
    return round(float(raw), 2)


def normalize(description):
    """Lowercase and strip store/transaction IDs so 'AMZN MKTP US*2V4...' and
    'AMZN MKTP US*9K1...' collapse to the same merchant key."""
    s = description.lower()
    s = re.sub(r"\d{4,}", "", s)          # drop long digit runs (ids)
    s = re.sub(r"[^a-z0-9\s&]", " ", s)   # drop punctuation
    s = re.sub(r"\s+", " ", s).strip()
    return s


def fingerprint(account_id, txn_date, amount, raw_description):
    key = f"{account_id}|{txn_date}|{amount}|{raw_description}"
    return hashlib.sha256(key.encode()).hexdigest()


def get_or_create_account(cur, name):
    cur.execute("select id from accounts where name = %s", (name,))
    row = cur.fetchone()
    if row:
        return row[0]
    cur.execute(
        "insert into accounts (name) values (%s) returning id", (name,)
    )
    return cur.fetchone()[0]


def load_categorizers(cur):
    """Pull rules and learned merchant mappings into memory once."""
    cur.execute("select normalized_merchant, category_id from merchant_map")
    merchant_map = {m: c for m, c in cur.fetchall()}

    cur.execute(
        "select pattern, match_type, category_id from rules order by priority"
    )
    rules = cur.fetchall()

    cur.execute("select id from categories where name = 'Uncategorized'")
    uncategorized_id = cur.fetchone()[0]
    return merchant_map, rules, uncategorized_id


def categorize(norm, merchant_map, rules, uncategorized_id):
    # 1. learned mapping wins (exact merchant the user corrected before)
    if norm in merchant_map:
        return merchant_map[norm]
    # 2. first matching rule by priority
    for pattern, match_type, category_id in rules:
        p = pattern.lower()
        if match_type == "exact" and norm == p:
            return category_id
        if match_type == "contains" and p in norm:
            return category_id
        if match_type == "regex" and re.search(pattern, norm):
            return category_id
    # 3. fallback
    return uncategorized_id


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv_file")
    ap.add_argument("--account", required=True, help='e.g. "Chase Checking"')
    args = ap.parse_args()

    load_dotenv()
    db_url = os.environ["DATABASE_URL"]

    # Read + parse the CSV first (fail fast on bad formats)
    with open(args.csv_file, newline="", encoding="utf-8-sig") as f:
        parsed = []
        for row in csv.DictReader(f):
            parsed.append(
                {
                    "txn_date": parse_date(row[COLUMN_MAP["date"]]),
                    "raw_description": row[COLUMN_MAP["description"]].strip(),
                    "amount": parse_amount(row),
                }
            )

    if not parsed:
        print("No rows found in CSV.")
        return

    conn = psycopg2.connect(db_url)
    conn.autocommit = False
    try:
        with conn.cursor() as cur:
            account_id = get_or_create_account(cur, args.account)

            cur.execute(
                "insert into import_batches (account_id, filename, row_count) "
                "values (%s, %s, %s) returning id",
                (account_id, os.path.basename(args.csv_file), len(parsed)),
            )
            batch_id = cur.fetchone()[0]

            merchant_map, rules, uncategorized_id = load_categorizers(cur)

            values = []
            for p in parsed:
                norm = normalize(p["raw_description"])
                category_id = categorize(
                    norm, merchant_map, rules, uncategorized_id
                )
                fp = fingerprint(
                    account_id, p["txn_date"], p["amount"], p["raw_description"]
                )
                values.append(
                    (
                        account_id,
                        p["txn_date"],
                        p["raw_description"],
                        norm,
                        p["amount"],
                        category_id,
                        "csv",
                        batch_id,
                        fp,
                    )
                )

            inserted = execute_values(
                cur,
                """
                insert into transactions
                    (account_id, txn_date, raw_description, description,
                     amount, category_id, source, import_batch_id, fingerprint)
                values %s
                on conflict (fingerprint) do nothing
                returning id
                """,
                values,
                template="(%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                fetch=True,
            )

        conn.commit()
        new_count = len(inserted)
        skipped = len(parsed) - new_count
        print(
            f"Imported {new_count} new transactions "
            f"({skipped} duplicates skipped) into '{args.account}'."
        )
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


if __name__ == "__main__":
    main()
