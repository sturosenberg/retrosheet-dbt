{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- Minimum playing time to qualify for rate-stat leaderboards, per season and
-- league ('AL', 'NL', etc., plus 'MLB' for the majors as a whole).
-- Based on the longest team schedule in the league, so a season shortened for
-- some teams (rainouts not made up) still uses the full schedule:
--   hitters:  3.1 plate appearances per team game
--   pitchers: 1 inning pitched per team game

with team_games as (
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
)
select
    season,
    coalesce(league, 'MLB') league,
    max(games) team_games,
    round(3.1 * max(games)) min_pa,
    3 * max(games) min_outs
from
    team_games
group by
    grouping sets ((season, league), (season))
