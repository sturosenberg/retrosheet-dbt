{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- hitting leaders per season: one row per season, league, stat and leader
-- (ties produce multiple rows). league is 'AL', 'NL', etc., or 'MLB' for the
-- majors as a whole. league leaders count only stats compiled in that league,
-- so a player traded between leagues is split, matching official leaderboards.
-- rate stats require 3.1 plate appearances per team game.

with hst as (
    select * from {{ ref('fct_hitters_season_team') }}
),
ww as (
    select
        season,
        max(case when outcome = 'walk' then woba_weight end) w_ubb,
        max(case when outcome = 'hit_by_pitch' then woba_weight end) w_hbp,
        max(case when outcome = 'single' then woba_weight end) w_1b,
        max(case when outcome = 'double' then woba_weight end) w_2b,
        max(case when outcome = 'triple' then woba_weight end) w_3b,
        max(case when outcome = 'home_run' then woba_weight end) w_hr
    from
        {{ ref('dim_woba_weights') }}
    group by
        1
),
league_avg as (
    select * from {{ ref('fct_league_season_averages') }}
),
team_games as (
    select g.season, g.team_id, t.league, count(*) games
    from (
        select season, home_team_id team_id from {{ ref('stg_gamelogs') }}
        union all
        select season, away_team_id from {{ ref('stg_gamelogs') }}
    ) g
    left join {{ ref('stg_teams') }} t on t.season = g.season and t.team_id = g.team_id
    group by
        1,
        2,
        3
),
-- minimum plate appearances for rate stats, from the longest team schedule
qualifying as (
    select
        season,
        coalesce(league, 'MLB') league,
        round(3.1 * max(games)) min_pa
    from
        team_games
    group by
        grouping sets ((season, league), (season))
),
-- each player's totals within each league, plus across all of MLB
totals as (
    select
        batter_id,
        season,
        coalesce(league, 'MLB') league,
        any_value(first_name) first_name,
        any_value(last_name) last_name,
        listagg(distinct team, ', ') within group (order by team) teams,
        sum(plate_appearances) plate_appearances,
        sum(hits) hits,
        sum(walks) walks,
        sum(ibb) ibb,
        sum(hbp) hbp,
        sum(sf) sf,
        nullif(coalesce(sum(at_bats), 0), 0) at_bats,
        sum("1B") "1B",
        sum("2B") "2B",
        sum("3B") "3B",
        sum("HR") "HR",
        sum(tb) tb,
        sum(rbi) rbi
    from
        hst
    group by
        grouping sets ((batter_id, season, league), (batter_id, season))
),
stats as (
    select
        t.*,
        round(t.hits / t.at_bats, 3) avg,
        round(
            (t.hits + t.walks + t.hbp) / nullif(t.at_bats + t.walks + t.hbp + t.sf, 0),
            3
        ) obp,
        round(t.tb / t.at_bats, 3) slg,
        obp + slg ops,
        round(
            (
                coalesce(ww.w_ubb, 0) * (t.walks - t.ibb)
                + coalesce(ww.w_hbp, 0) * t.hbp
                + coalesce(ww.w_1b, 0) * t."1B"
                + coalesce(ww.w_2b, 0) * t."2B"
                + coalesce(ww.w_3b, 0) * t."3B"
                + coalesce(ww.w_hr, 0) * t."HR"
            ) / nullif(coalesce(t.at_bats, 0) + (t.walks - t.ibb) + t.sf + t.hbp, 0),
            3
        ) woba,
        t.plate_appearances >= q.min_pa is_qualified
    from
        totals t
        left join ww on ww.season = t.season
        left join qualifying q on q.season = t.season and q.league = t.league
),
-- separate CTE: league_avg also has obp/slg columns, which would shadow the
-- aliases above
stats_plus as (
    select
        s.*,
        -- not park-adjusted; relative to MLB-wide averages, like fct_hitters_season
        round(100 * (s.obp / nullif(l.obp, 0) + s.slg / nullif(l.slg, 0) - 1)) ops_plus
    from
        stats s
        left join league_avg l on l.season = s.season
),
counting_stats as (
    select batter_id, season, league, first_name, last_name, teams, plate_appearances, stat, value
    from (
        select
            batter_id, season, league, first_name, last_name, teams, plate_appearances,
            hits::float hits,
            "2B"::float "2B",
            "3B"::float "3B",
            "HR"::float "HR",
            rbi::float rbi,
            walks::float walks,
            tb::float tb
        from stats_plus
    ) unpivot (value for stat in (hits, "2B", "3B", "HR", rbi, walks, tb))
),
rate_stats as (
    select batter_id, season, league, first_name, last_name, teams, plate_appearances, stat, value
    from (
        select
            batter_id, season, league, first_name, last_name, teams, plate_appearances,
            avg::float avg,
            obp::float obp,
            slg::float slg,
            ops::float ops,
            woba::float woba,
            ops_plus::float ops_plus
        from stats_plus
        where is_qualified
    ) unpivot (value for stat in (avg, obp, slg, ops, woba, ops_plus))
),
ranked as (
    select
        *,
        rank() over (partition by season, league, stat order by value desc) rnk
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
    batter_id,
    first_name,
    last_name,
    teams,
    value,
    plate_appearances
from
    ranked
where
    rnk = 1
