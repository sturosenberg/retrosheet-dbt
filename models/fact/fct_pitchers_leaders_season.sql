{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- pitching leaders per season: one row per season, league, stat and leader
-- (ties produce multiple rows). league is 'AL', 'NL', etc., or 'MLB' for the
-- majors as a whole. league leaders count only stats compiled in that league,
-- so a player traded between leagues is split, matching official leaderboards.
-- rate stats require 1 inning pitched per team game. for era, fip, whip,
-- bb_nine, bb_pct, era_minus and fip_minus the leader is the lowest value.

with pst as (
    select * from {{ ref('fct_pitchers_season_team') }}
),
fip as (
    select season, fip_constant, lg_era from {{ ref('dim_fip_constants') }}
),
-- minimum outs for rate stats, from the longest team schedule
qualifying as (
    select season, league, min_outs from {{ ref('dim_qualifying_thresholds') }}
),
-- each player's totals within each league, plus across all of MLB
totals as (
    select
        pitcher_id,
        season,
        coalesce(league, 'MLB') league,
        any_value(first_name) first_name,
        any_value(last_name) last_name,
        listagg(distinct team, ', ') within group (order by team) teams,
        sum(tbf) tbf,
        sum(k) k,
        sum(bb) bb,
        sum(ibb) ibb,
        sum(outs) outs,
        -- baseball notation: 6.1 = 6 1/3 innings; sorts the same as outs
        floor(sum(outs) / 3) + mod(sum(outs), 3) / 10 ip,
        sum(h) h,
        sum(hr) hr,
        sum(hbp) hbp,
        sum(er) er,
        sum(w) w,
        sum(l) l,
        sum(g) g,
        sum(gs) gs
    from
        pst
    group by
        grouping sets ((pitcher_id, season, league), (pitcher_id, season))
),
stats as (
    select
        t.*,
        round(27 * t.er / nullif(t.outs, 0), 2) era,
        -- walks include IBB, matching dim_fip_constants
        round(
            3 * (13 * t.hr + 3 * (t.bb + t.hbp) - 2 * t.k) / nullif(t.outs, 0)
                + f.fip_constant,
            2
        ) fip,
        -- relative to MLB-wide ERA, like fct_pitchers_season; built from
        -- unrounded ERA and FIP
        round(100 * (27 * t.er / nullif(t.outs, 0)) / nullif(f.lg_era, 0)) era_minus,
        round(
            100 * (
                3 * (13 * t.hr + 3 * (t.bb + t.hbp) - 2 * t.k) / nullif(t.outs, 0)
                    + f.fip_constant
            ) / nullif(f.lg_era, 0)
        ) fip_minus,
        round(3 * (t.bb + t.h) / nullif(t.outs, 0), 2) whip,
        round(100 * t.k / nullif(t.tbf, 0), 1) k_pct,
        round(100 * t.bb / nullif(t.tbf, 0), 1) bb_pct,
        round(27 * t.k / nullif(t.outs, 0), 2) k_nine,
        round(27 * t.bb / nullif(t.outs, 0), 2) bb_nine,
        t.outs >= q.min_outs is_qualified
    from
        totals t
        left join fip f on f.season = t.season
        left join qualifying q on q.season = t.season and q.league = t.league
),
counting_stats as (
    select pitcher_id, season, league, first_name, last_name, teams, ip, stat, value
    from (
        select
            pitcher_id, season, league, first_name, last_name, teams, ip,
            w::float w,
            k::float k,
            ip::float innings,
            g::float g,
            gs::float gs
        from stats
    ) unpivot (value for stat in (w, k, innings, g, gs))
),
rate_stats as (
    select pitcher_id, season, league, first_name, last_name, teams, ip, stat, value
    from (
        select
            pitcher_id, season, league, first_name, last_name, teams, ip,
            era::float era,
            fip::float fip,
            era_minus::float era_minus,
            fip_minus::float fip_minus,
            whip::float whip,
            k_pct::float k_pct,
            bb_pct::float bb_pct,
            k_nine::float k_nine,
            bb_nine::float bb_nine
        from stats
        where is_qualified
    ) unpivot (value for stat in (era, fip, era_minus, fip_minus, whip, k_pct, bb_pct, k_nine, bb_nine))
),
ranked as (
    select
        *,
        rank() over (
            partition by season, league, stat
            order by
                iff(
                    stat in ('ERA', 'FIP', 'ERA_MINUS', 'FIP_MINUS', 'WHIP', 'BB_PCT', 'BB_NINE'),
                    value,
                    -value
                )
        ) rnk
    from (
        select * from counting_stats
        union all
        select * from rate_stats
    )
)
select
    season,
    league,
    lower(stat) stat,
    pitcher_id,
    first_name,
    last_name,
    teams,
    value,
    ip
from
    ranked
where
    rnk = 1
