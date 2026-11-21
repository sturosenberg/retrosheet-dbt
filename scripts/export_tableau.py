"""Export dbt fact and dimension tables from Snowflake to CSV for Tableau Public.

Tableau Public can't connect to Snowflake, so the dashboard reads these CSVs
(Connect > Text file). Rerun after `make build`, then reopen the workbook and
save it to Tableau Public again to publish the new data.

Usage:
    python scripts/export_tableau.py                               # every table in DEV_FACT and DEV_DIMENSION
    python scripts/export_tableau.py --tables fct_hitters_leaders_season dim_qualifying_thresholds
    python scripts/export_tableau.py --target-schema CI --out-dir /tmp/exports

Connects as REPORTER on REPORTING_WH (read-only); override with EXPORT_ROLE / EXPORT_WAREHOUSE.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
ENV_FILE = ROOT / ".env"
DEFAULT_OUT_DIR = ROOT / "exports"

# dbt's default generate_schema_name: <target schema>_<custom schema>.
CUSTOM_SCHEMAS = ["FACT", "DIMENSION"]

# Tableau Public caps each data source at 15 million rows.
TABLEAU_PUBLIC_ROW_LIMIT = 15_000_000


def connect():
    import snowflake.connector

    # Values already set in the shell take precedence over .env.
    load_dotenv(ENV_FILE)

    params = {
        "account": os.environ["SNOWFLAKE_ACCOUNT"],
        "user": os.environ["SNOWFLAKE_USER"],
        # Separate from SNOWFLAKE_ROLE / SNOWFLAKE_WAREHOUSE, which are the loader's overrides.
        "role": os.environ.get("EXPORT_ROLE", "REPORTER"),
        "warehouse": os.environ.get("EXPORT_WAREHOUSE", "REPORTING_WH"),
        "database": os.environ.get("SNOWFLAKE_DATABASE", "RETROSHEET"),
    }
    if os.environ.get("SNOWFLAKE_AUTHENTICATOR"):
        params["authenticator"] = os.environ["SNOWFLAKE_AUTHENTICATOR"]
        # SSO: reuse the cached browser login (needs ALLOW_ID_TOKEN on the account).
        params["client_store_temporary_credential"] = True
    if os.environ.get("SNOWFLAKE_PASSWORD"):
        params["password"] = os.environ["SNOWFLAKE_PASSWORD"]
    return snowflake.connector.connect(**params)


def list_tables(cur, schemas: list[str]) -> list[tuple[str, str]]:
    """(schema, table) for every table in `schemas` the current role can read."""
    placeholders = ", ".join(["%s"] * len(schemas))
    cur.execute(
        f"""
        select table_schema, table_name
        from information_schema.tables
        where table_schema in ({placeholders})
          and table_type = 'BASE TABLE'
        order by table_schema, table_name
        """,
        schemas,
    )
    return cur.fetchall()


def export_table(cur, schema: str, table: str, out_dir: Path) -> int:
    cur.execute(f'select * from "{schema}"."{table}"')
    df = cur.fetch_pandas_all()
    # Lowercase headers read better as Tableau field names.
    df.columns = [c.lower() for c in df.columns]
    path = out_dir / f"{table.lower()}.csv"
    df.to_csv(path, index=False)
    return len(df)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target-schema", default="DEV",
                        help="dbt target schema; tables are read from <target>_FACT and <target>_DIMENSION (default: DEV)")
    parser.add_argument("--tables", nargs="+", metavar="TABLE",
                        help="only export these tables (default: all)")
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR,
                        help=f"where to write CSVs (default: {DEFAULT_OUT_DIR.relative_to(ROOT)}/)")
    args = parser.parse_args()

    schemas = [f"{args.target_schema.upper()}_{s}" for s in CUSTOM_SCHEMAS]
    args.out_dir.mkdir(parents=True, exist_ok=True)

    conn = connect()
    try:
        cur = conn.cursor()
        tables = list_tables(cur, schemas)

        if args.tables:
            wanted = {t.upper() for t in args.tables}
            missing = wanted - {t for _, t in tables}
            if missing:
                print(f"Not found in {', '.join(schemas)} (or no SELECT for this role): "
                      f"{', '.join(sorted(missing))}", file=sys.stderr)
                return 1
            tables = [(s, t) for s, t in tables if t in wanted]

        if not tables:
            print(f"No tables found in {', '.join(schemas)}. Run `make build` first?", file=sys.stderr)
            return 1

        for schema, table in tables:
            rows = export_table(cur, schema, table, args.out_dir)
            warning = "  WARNING: over Tableau Public's 15M row limit" if rows > TABLEAU_PUBLIC_ROW_LIMIT else ""
            print(f"{schema}.{table}: {rows:,} rows -> {args.out_dir / (table.lower() + '.csv')}{warning}")
    finally:
        conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
