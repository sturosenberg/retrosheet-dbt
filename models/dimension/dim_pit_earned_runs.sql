{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- Earned runs charged to each pitcher per season.
-- Each scoring runner is charged to the pitcher responsible for them: the
-- batter's pitcher for the batter, run*_resp_pit for runners already on base
-- (so inherited runners stay with the pitcher who put them on).
-- Destination 4 = earned, 6 = team-unearned (still earned for the pitcher),
-- 5 = unearned (excluded).

with events as (
    select * from {{ ref('stg_events') }}
),

scorers as (
    select season, pitcher_id, batter_dest dest from events
    union all
    select season, runner_first_resp_pit, runner_first_dest from events
    union all
    select season, runner_second_resp_pit, runner_second_dest from events
    union all
    select season, runner_third_resp_pit, runner_third_dest from events
)

select
    season,
    pitcher_id,
    count(*) earned_runs
from
    scorers
where
    dest in (4, 6)
group by
    season,
    pitcher_id
