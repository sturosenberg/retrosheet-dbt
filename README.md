# retrosheet-dbt

MLB play-by-play from Retrosheet, modeled in dbt on Snowflake.

- **Loader** (`loader/`): downloads Retrosheet event files, game logs, rosters and teams, parses play-by-play with Chadwick, and replaces whole seasons in `RETROSHEET.RAW`.
- **Infrastructure** (`terraform/`): Snowflake roles (`LOADER`, `TRANSFORMER`, `REPORTER`), one warehouse per workload with 60-second auto-suspend, and a monthly resource monitor that suspends everything at the credit cap.
- **dbt** (`models/`, `tests/`): staging models with typed columns, an incremental-by-season event model, and a reconciliation test that checks play-by-play runs against the independently compiled game logs.

## Data notice

The information used here was obtained free of charge from and is copyrighted by Retrosheet. Interested parties may contact Retrosheet at [www.retrosheet.org](https://www.retrosheet.org).

## Setup

Common commands are wrapped in a `Makefile` (`make help` lists them). It uses `.venv` without activating it.

### 1. Tools

```bash
brew install terraform
# Chadwick (parses Retrosheet event files): build from https://github.com/chadwickbureau/chadwick
make setup   # creates .venv, installs loader deps + dbt-snowflake, copies .env.example to .env
```

### 2. Environment

All Snowflake settings live in `.env` (gitignored): fill in org, account and user. The loader reads it directly; the Makefile runs Terraform and dbt through `dotenv run --no-override`, which loads `.env` first. Anything already exported in your shell takes precedence over the file.

**SSO users:** keep `SNOWFLAKE_AUTHENTICATOR=externalbrowser` and set `SNOWFLAKE_USER` to the login you use at the SSO prompt (usually your email). Terraform matches it to your Snowflake user name case-insensitively. With `TF_VAR_allow_id_token=true`, `make tf-apply` turns on the account parameter `ALLOW_ID_TOKEN`, so later logins are cached for about 4 hours instead of opening a browser tab for every connection. The first `tf-apply` will still prompt more than once.

### 3. Snowflake infrastructure

```bash
make tf-init
make tf-apply   # or make tf-plan to preview
```

### 4. Load data

```bash
make load-dry SEASONS=2023        # parse only, no Snowflake
make load SEASONS=2021-2023       # load
```

Start with two or three seasons. Get the tests passing, then widen the range.

### 5. dbt

```bash
cp profiles.yml.example ~/.dbt/profiles.yml
make deps
make build
```

Rebuild specific seasons after a Retrosheet correction:

```bash
make rebuild RELOAD=2022,2023
```

## Data quality

| Check | Where |
|---|---|
| Event runs equal the game-log final score for every game | `tests/assert_event_runs_match_gamelog_scores.sql` |
| Every event's game exists in the game logs (warn) | `stg_events.game_id` relationships test |
| Outs before an event are 0, 1 or 2 | `stg_events.outs_before` |
| One roster row per player, team and season | `stg_rosters` |
| One team row per team and season | `stg_teams` |

## Roadmap

- [X] `int_plate_appearances` (base-out state before and after each event)
- [X] `mart_run_expectancy` (RE24 matrix per season) and run value per plate appearance
- [X] Player-season batting and pitching marts; wOBA weights derived from RE24
- [X] `snap_player_team` (SCD2 player-team history)
- [X] Semantic layer metrics: OBP, SLG, OPS, wOBA, ERA, runs per game
- [ ] GitHub Actions: sqlfluff lint + `dbt build --select state:modified+` in a per-PR schema
- [ ] Clustering by season, with credit usage before and after
- [ ] Tableau Public dashboard
- [ ] `docs/RUNBOOK.md`
