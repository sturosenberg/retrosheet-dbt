{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- aggregate pitcher stats by season, rolled up from season+team

with pst as (
    select * from {{ ref('fct_pitchers_season_team') }}
),
fip as (
    select season, fip_constant, lg_era from {{ ref('dim_fip_constants') }}
),
qualifying as (
    select season, min_outs from {{ ref('dim_qualifying_thresholds') }} where league = 'MLB'
),
totals as (
    select
        pitcher_id,
        season,
        any_value(first_name) first_name,
        any_value(last_name) last_name,
        listagg(distinct team, ', ') teams,
        listagg(distinct league, ', ') within group (order by league) leagues,
        sum(w) w,
        sum(l) l,
        sum(g) g,
        sum(gs) gs,
        sum(outs) outs,
        sum(tbf) tbf,
        sum(h) h,
        sum(hr) hr,
        sum(k) k,
        sum(bb) bb,
        sum(ibb) ibb,
        sum(hbp) hbp,
        sum(er) er
    from
        pst
    group by
        1,
        2
)
select
    t.pitcher_id,
    t.season,
    t.first_name,
    t.last_name,
    t.teams,
    t.leagues,
    t.w,
    t.l,
    t.g,
    t.gs,
    t.outs,
    -- baseball notation: 6.1 = 6 1/3 innings
    floor(t.outs / 3) + mod(t.outs, 3) / 10 ip,
    t.tbf,
    t.h,
    t.hr,
    t.k,
    t.bb,
    t.ibb,
    t.hbp,
    t.er,
    round(27 * t.er / nullif(t.outs, 0), 2) era,
    -- walks include IBB, matching dim_fip_constants
    round(
        3 * (13 * t.hr + 3 * (t.bb + t.hbp) - 2 * t.k) / nullif(t.outs, 0)
            + f.fip_constant,
        2
    ) fip,
    -- ERA- and FIP-: 100 = league average, lower is better. Not park-adjusted;
    -- relative to MLB-wide ERA (league FIP equals league ERA by construction of
    -- the FIP constant). Built from unrounded ERA and FIP.
    round(100 * (27 * t.er / nullif(t.outs, 0)) / nullif(f.lg_era, 0)) era_minus,
    round(
        100 * (
            3 * (13 * t.hr + 3 * (t.bb + t.hbp) - 2 * t.k) / nullif(t.outs, 0)
                + f.fip_constant
        ) / nullif(f.lg_era, 0)
    ) fip_minus,
    round(3 * (t.bb + t.h) / nullif(t.outs, 0), 2) whip,
    round(100 * t.k / t.tbf, 1) k_pct,
    round(100 * t.bb / t.tbf, 1) bb_pct,
    round(27 * t.k / nullif(t.outs, 0), 2) k_nine,
    round(27 * t.bb / nullif(t.outs, 0), 2) bb_nine,
    -- 1 inning pitched per team game, across all teams the pitcher played for
    coalesce(t.outs >= q.min_outs, false) is_qualified
from
    totals t
    left join fip f on f.season = t.season
    left join qualifying q on q.season = t.season
