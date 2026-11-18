{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- aggregate pitcher stats by season and team

with events as (
    select * from {{ ref('stg_events') }}
),
fip as (
    select season, fip_constant, lg_era from {{ ref('dim_fip_constants') }}
),
earned_runs as (
    select * from {{ ref('dim_pit_earned_runs') }}
),
gamelogs as (
    select
        *,
        iff(home_score > away_score, home_team_id, away_team_id) winning_team,
        iff(home_score > away_score, away_team_id, home_team_id) losing_team
    from
        {{ ref('stg_gamelogs') }}
),
decisions as (
    select season, winning_team team, winning_pitcher_id pitcher_id, 1 w, 0 l from gamelogs
    union all
    select season, losing_team, losing_pitcher_id, 0, 1 from gamelogs
),
record as (
    select
        season,
        team,
        pitcher_id,
        sum(w) wins,
        sum(l) losses
    from
        decisions
    where
        pitcher_id is not null
    group by
        1,
        2,
        3
),
teams as (
    select season, team_id, league from {{ ref('stg_teams') }}
),
rosters as (
    select
        player_id,
        season,
        max(first_name) first_name,
        max(last_name) last_name
    from
        {{ ref('stg_rosters') }}
    group by
        1,
        2
),
-- counting stats from all events, so outs on steals, pickoffs, etc. count
-- toward innings pitched
counts as (
    select
        pitcher_id,
        season,
        team_pitching team,
        count(distinct game_id) g,
        -- the pitcher facing the first batter of the game; distinct because
        -- non-batter events during that plate appearance carry the same flags
        count(distinct iff(inning = 1 and is_lead_off, game_id, null)) gs,
        sum(outs_on_event) outs,
        count_if(is_batter_event) tbf,
        count_if(event_type_code = 3) k,
        count_if(event_type_code in (14, 15)) bb,
        count_if(event_type_code = 15) ibb,
        count_if(event_type_code = 16) hbp,
        count_if(event_type_code = 23) hr,
        count_if(hit_value > 0) h
    from
        events
    group by
        1,
        2,
        3
    having
        count_if(is_batter_event) > 0
)
select
    c.pitcher_id,
    c.season,
    r.first_name,
    r.last_name,
    c.team,
    tm.league,
    coalesce(rec.wins, 0) w,
    coalesce(rec.losses, 0) l,
    c.g,
    c.gs,
    c.outs,
    -- baseball notation: 6.1 = 6 1/3 innings
    floor(c.outs / 3) + mod(c.outs, 3) / 10 ip,
    c.tbf,
    c.h,
    c.hr,
    c.k,
    c.bb,
    c.ibb,
    c.hbp,
    coalesce(er.earned_runs, 0) er,
    round(27 * coalesce(er.earned_runs, 0) / nullif(c.outs, 0), 2) era,
    -- walks include IBB, matching dim_fip_constants
    round(
        3 * (13 * c.hr + 3 * (c.bb + c.hbp) - 2 * c.k) / nullif(c.outs, 0)
            + f.fip_constant,
        2
    ) fip,
    -- ERA- and FIP-: 100 = league average, lower is better. Not park-adjusted;
    -- relative to MLB-wide ERA (league FIP equals league ERA by construction of
    -- the FIP constant). Built from unrounded ERA and FIP.
    round(100 * (27 * coalesce(er.earned_runs, 0) / nullif(c.outs, 0)) / nullif(f.lg_era, 0)) era_minus,
    round(
        100 * (
            3 * (13 * c.hr + 3 * (c.bb + c.hbp) - 2 * c.k) / nullif(c.outs, 0)
                + f.fip_constant
        ) / nullif(f.lg_era, 0)
    ) fip_minus,
    round(3 * (c.bb + c.h) / nullif(c.outs, 0), 2) whip,
    round(100 * c.k / c.tbf, 1) k_pct,
    round(100 * c.bb / c.tbf, 1) bb_pct,
    round(27 * c.k / nullif(c.outs, 0), 2) k_nine,
    round(27 * c.bb / nullif(c.outs, 0), 2) bb_nine
from
    counts c
    left join rosters r on r.season = c.season and r.player_id = c.pitcher_id
    left join teams tm on tm.season = c.season and tm.team_id = c.team
    left join fip f on f.season = c.season
    left join earned_runs er on er.season = c.season and er.team = c.team and er.pitcher_id = c.pitcher_id
    left join record rec on rec.season = c.season and rec.team = c.team and rec.pitcher_id = c.pitcher_id
