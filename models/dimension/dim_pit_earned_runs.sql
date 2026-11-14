{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- Earned runs charged to each pitcher per season and team.
-- team is the event's pitching team: a runner always scores in the same
-- half-inning as their responsible pitcher.
-- Each scoring runner is charged to the pitcher responsible for them: the
-- batter's pitcher for the batter, run*_resp_pit for runners already on base
-- (so inherited runners stay with the pitcher who put them on).
-- Destination 4 = earned, 6 = team-unearned (still earned for the pitcher),
-- 5 = unearned (excluded).

with events as (
    select * from {{ ref('stg_events') }}
),

scorers as (
    select season, team_pitching, pitcher_id, batter_dest dest from events
    union all
    select season, team_pitching, runner_first_resp_pit, runner_first_dest from events
    union all
    select season, team_pitching, runner_second_resp_pit, runner_second_dest from events
    union all
    select season, team_pitching, runner_third_resp_pit, runner_third_dest from events
)

select
    season,
    team_pitching team,
    pitcher_id,
    count(*) earned_runs
from
    scorers
where
    dest in (4, 6)
group by
    season,
    team_pitching,
    pitcher_id
