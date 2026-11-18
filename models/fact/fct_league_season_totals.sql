{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- MLB-wide hitting totals by season
-- built from int_plate_appearances, not the hitter fact tables, so those
-- tables can reference league averages (e.g. for OPS+) without a cycle

-- games and runs come from all events (not just plate appearances) so runs
-- scored on steals, wild pitches, balks, etc. are counted
with games as (
    select
        season,
        count(distinct game_id) games,
        sum(runs_on_event) runs
    from
        {{ ref('stg_events') }}
    group by
        season
),
teams as (
    select season, team_id, league from {{ ref('stg_teams') }}
),
hitting as (
    select
        pa.season,
        listagg(distinct tm.league, ', ') within group (order by tm.league) leagues,
        count(distinct team_batting) teams,
        count(distinct batter_id) batters,
        count(*) plate_appearances,
        count_if(is_at_bat) at_bats,
        count_if(is_hit) hits,
        count_if(outcome = 'single') "1B",
        count_if(outcome = 'double') "2B",
        count_if(outcome = 'triple') "3B",
        count_if(outcome = 'home_run') "HR",
        sum(total_bases) tb,
        count_if(is_walk) walks,
        count_if(outcome = 'intentional_walk') ibb,
        count_if(is_hbp) hbp,
        count_if(is_sacrifice_fly) sf,
        count_if(outcome = 'strikeout') so,
        sum(rbi) rbi,
        count_if(is_gdp) gdp
    from
        {{ ref('int_plate_appearances') }} pa
        left join teams tm on tm.season = pa.season and tm.team_id = pa.team_batting
    group by
        pa.season
)
select
    h.season,
    g.games,
    g.runs,
    h.* exclude (season)
from
    hitting h
    left join games g on g.season = h.season
