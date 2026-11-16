"""Download Retrosheet event files, game logs, rosters and teams, parse them, and load them
into Snowflake (RETROSHEET.RAW).

Each season is replaced in full: its rows are deleted and reloaded, so rerunning a
season after a Retrosheet correction is safe.

Usage:
    python loader/load_retrosheet.py --seasons 2021-2023
    python loader/load_retrosheet.py --seasons 2023 --dry-run   # parse only, no Snowflake

Play-by-play is parsed with Chadwick's `cwevent` (https://github.com/chadwickbureau/chadwick).
"""

from __future__ import annotations

import argparse
import io
import os
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

import pandas as pd
import requests
from dotenv import load_dotenv

EVENTS_URL = "https://www.retrosheet.org/events/{season}eve.zip"
GAMELOG_URL = "https://www.retrosheet.org/gamelogs/gl{season}.zip"
CACHE_DIR = Path(__file__).resolve().parent / ".cache"
ENV_FILE = Path(__file__).resolve().parent.parent / ".env"
USER_AGENT = "retrosheet-dbt loader (personal project)"

# cwevent field ranges: standard fields 0-96 and extended fields 0-62.
# Run `cwevent -d` and `cwevent -e` to list them if your Chadwick version differs.
CWEVENT_FIELDS = "0-96"
CWEVENT_EXTENDED_FIELDS = "0-62"

# Game logs have no header row. The first 21 fields are named here; the rest
# (team batting/pitching/fielding lines, umpires, managers, lineups) keep
# positional names F22..F161 until a model needs them. Field guide:
# https://www.retrosheet.org/gamelogs/glfields.txt
GAMELOG_NAMED_COLUMNS = [
    "GAME_DATE", "GAME_NUM", "DAY_OF_WEEK",
    "AWAY_TEAM_ID", "AWAY_LEAGUE", "AWAY_GAME_NUM",
    "HOME_TEAM_ID", "HOME_LEAGUE", "HOME_GAME_NUM",
    "AWAY_SCORE", "HOME_SCORE", "LENGTH_OUTS", "DAY_NIGHT",
    "COMPLETION_INFO", "FORFEIT_INFO", "PROTEST_INFO",
    "PARK_ID", "ATTENDANCE", "DURATION_MINUTES",
    "AWAY_LINE_SCORE", "HOME_LINE_SCORE",
]
GAMELOG_FIELD_COUNT = 161
GAMELOG_COLUMNS = GAMELOG_NAMED_COLUMNS + [
    f"F{i}" for i in range(len(GAMELOG_NAMED_COLUMNS) + 1, GAMELOG_FIELD_COUNT + 1)
]

ROSTER_COLUMNS = ["PLAYER_ID", "LAST_NAME", "FIRST_NAME", "BATS", "THROWS", "TEAM_ID", "POSITION"]

# TEAMyyyy in each season's event zip: one row per team that season, no header.
TEAM_COLUMNS = ["TEAM_ID", "LEAGUE", "CITY", "NICKNAME"]


def parse_seasons(spec: str) -> list[int]:
    """Turn '2023' or '2021-2023' into a list of seasons."""
    if "-" in spec:
        start, end = (int(part) for part in spec.split("-", 1))
        if end < start:
            raise ValueError(f"season range is backwards: {spec}")
        return list(range(start, end + 1))
    return [int(spec)]


def download(url: str, dest: Path) -> Path:
    """Download once and reuse the cached copy. Sleeps between requests to be polite."""
    if dest.exists():
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    response = requests.get(url, headers={"User-Agent": USER_AGENT}, timeout=60)
    response.raise_for_status()
    dest.write_bytes(response.content)
    time.sleep(1)
    return dest


def extract(zip_path: Path, target: Path) -> Path:
    if not target.exists():
        target.mkdir(parents=True)
        with zipfile.ZipFile(zip_path) as archive:
            archive.extractall(target)
    return target


def read_events(season: int, event_dir: Path) -> pd.DataFrame:
    if shutil.which("cwevent") is None:
        sys.exit("cwevent not found. Install Chadwick first (see README).")
    event_files = sorted(p.name for p in event_dir.iterdir() if p.suffix.upper() in {".EVA", ".EVN", ".EVF"})
    if not event_files:
        raise FileNotFoundError(f"no event files for {season} in {event_dir}")
    result = subprocess.run(
        ["cwevent", "-n", "-y", str(season),
         "-f", CWEVENT_FIELDS, "-x", CWEVENT_EXTENDED_FIELDS, *event_files],
        cwd=event_dir, capture_output=True, check=True,
    )
    return pd.read_csv(io.BytesIO(result.stdout), dtype=str, encoding="latin-1", keep_default_na=False)


def read_rosters(event_dir: Path) -> pd.DataFrame:
    frames = [
        pd.read_csv(path, header=None, names=ROSTER_COLUMNS, dtype=str, encoding="latin-1", keep_default_na=False)
        for path in sorted(event_dir.glob("*.ROS"))
    ]
    return pd.concat(frames, ignore_index=True)


def read_teams(season: int, event_dir: Path) -> pd.DataFrame:
    matches = [p for p in event_dir.iterdir() if p.name.upper() == f"TEAM{season}"]
    if not matches:
        raise FileNotFoundError(f"TEAM{season} not found in {event_dir}")
    return pd.read_csv(matches[0], header=None, names=TEAM_COLUMNS, dtype=str,
                       encoding="latin-1", keep_default_na=False)


def read_gamelogs(season: int, gamelog_dir: Path) -> pd.DataFrame:
    matches = [p for p in gamelog_dir.iterdir() if p.name.upper() == f"GL{season}.TXT"]
    if not matches:
        raise FileNotFoundError(f"GL{season}.TXT not found in {gamelog_dir}")
    return pd.read_csv(matches[0], header=None, names=GAMELOG_COLUMNS, dtype=str,
                       encoding="latin-1", keep_default_na=False)


def connect():
    import snowflake.connector

    # Values already set in the shell take precedence over .env.
    load_dotenv(ENV_FILE)

    params = {
        "account": os.environ["SNOWFLAKE_ACCOUNT"],
        "user": os.environ["SNOWFLAKE_USER"],
        "role": os.environ.get("SNOWFLAKE_ROLE", "LOADER"),
        "warehouse": os.environ.get("SNOWFLAKE_WAREHOUSE", "LOADING_WH"),
        "database": os.environ.get("SNOWFLAKE_DATABASE", "RETROSHEET"),
        "schema": "RAW",
    }
    if os.environ.get("SNOWFLAKE_AUTHENTICATOR"):
        params["authenticator"] = os.environ["SNOWFLAKE_AUTHENTICATOR"]
        # SSO: reuse the cached browser login (needs ALLOW_ID_TOKEN on the account).
        params["client_store_temporary_credential"] = True
    if os.environ.get("SNOWFLAKE_PASSWORD"):
        params["password"] = os.environ["SNOWFLAKE_PASSWORD"]
    return snowflake.connector.connect(**params)


def replace_season(conn, df: pd.DataFrame, table: str, season: int) -> int:
    """Delete the season's rows (if the table exists) and append the new ones."""
    from snowflake.connector.pandas_tools import write_pandas

    df = df.copy()
    df.columns = [c.upper() for c in df.columns]
    df.insert(0, "SEASON", season)

    cur = conn.cursor()
    cur.execute(f"SHOW TABLES LIKE '{table}' IN SCHEMA RAW")
    if cur.fetchall():
        cur.execute(f"DELETE FROM RAW.{table} WHERE SEASON = %s", (season,))

    success, _, rows, _ = write_pandas(conn, df, table, schema="RAW", auto_create_table=True)
    if not success:
        raise RuntimeError(f"write_pandas failed for {table} {season}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seasons", required=True, help="one season (2023) or a range (2021-2023)")
    parser.add_argument("--dry-run", action="store_true", help="download and parse only; skip Snowflake")
    parser.add_argument("--skip-events", action="store_true", help="skip play-by-play (no Chadwick needed)")
    args = parser.parse_args()

    conn = None if args.dry_run else connect()
    try:
        for season in parse_seasons(args.seasons):
            gamelog_zip = download(GAMELOG_URL.format(season=season), CACHE_DIR / f"gl{season}.zip")
            tables = {"GAMELOGS": read_gamelogs(season, extract(gamelog_zip, CACHE_DIR / f"gl{season}"))}

            if not args.skip_events:
                events_zip = download(EVENTS_URL.format(season=season), CACHE_DIR / f"{season}eve.zip")
                event_dir = extract(events_zip, CACHE_DIR / f"{season}eve")
                tables["EVENTS"] = read_events(season, event_dir)
                tables["ROSTERS"] = read_rosters(event_dir)
                tables["TEAMS"] = read_teams(season, event_dir)

            for table, df in tables.items():
                if conn is None:
                    print(f"{season} {table}: {len(df):,} rows (dry run)")
                else:
                    rows = replace_season(conn, df, table, season)
                    print(f"{season} {table}: {rows:,} rows loaded")
    finally:
        if conn is not None:
            conn.close()


if __name__ == "__main__":
    main()
