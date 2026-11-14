{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- aggregate hitter stats by season, rolled up from season+team

with fip as (
    select season, fip_constant from {{ ref('dim_fip_constants') }}
),
rosters as (
    select
        player_id,
        season,
        max(first_name) first_name,
        max(last_name) last_name,
        listagg(distinct position, ', ') positions,
        listagg(distinct team_id, ', ') teams
    from
        {{ ref('stg_rosters') }}
    group by
        1,
        2
),
stg_events as (
    select * from {{ ref('stg_events') }}
),
earned_runs as (
    select * from {{ ref('dim_pit_earned_runs') }}
)
select
    e.pitcher_id,
    e.season,
    r.first_name,
    r.last_name,
    r.teams,
    count(distinct(game_id)) g,
    count_if(
        inning = 1
        and is_lead_off
    ) gs,
    nullifzero(round(sum(outs_on_event) / 3, 2)) ip,
    count_if(event_type_code = 23) hr,
    count_if(event_type_code = 3) k,
    count_if(event_type_code in (14, 15)) bb,
    count_if(event_type_code = 16) hbp,
    count_if(is_batter_event) tbf,
    round((k / tbf) * 100, 1) k_pct,
    round((bb / tbf) * 100, 1) bb_pct,
    round(k * 9 / nullifzero(ip), 2) k_nine,
    round(bb * 9 / nullifzero(ip), 2) bb_nine,
    round(
        (
            (
                13 * hr + 3 * (bb + hbp) - 2 * k
            ) / nullifzero(sum(outs_on_event) / 3)
        ) + any_value(f.fip_constant),
        2
    ) fip,
    round(any_value(earned_runs) / ip * 9, 2) era
from
    stg_events e
    left join rosters r on r.season = e.season and r.player_id = e.pitcher_id
    left join fip f on f.season = e.season
    left join earned_runs er on er.season = e.season and er.pitcher_id = e.pitcher_id
group by
    1,
    2,
    3,
    4,
    5
having
    count_if(is_batter_event) > 0