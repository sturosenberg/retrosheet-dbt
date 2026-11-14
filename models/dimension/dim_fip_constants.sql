{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- FIP constant per season: scales FIP to league ERA.
--   fip_constant = lgERA - (13*HR + 3*(BB + HBP) - 2*K) / IP
-- Walks include IBB (FanGraphs convention).
-- Built from all events in stg_events (not just plate appearances) so outs
-- and runs on steals, pickoffs, wild pitches, etc. are counted.

with events as (
    select * from {{ ref('stg_events') }}
),

totals as (
    select
        season,
        sum(outs_on_event) outs,
        sum(outs_on_event) / 3 innings_pitched,
        sum(runs_on_event) runs,
        -- destination 4 = earned, 6 = team-unearned (still earned for the pitcher)
        sum(
            iff(batter_dest in (4, 6), 1, 0)
            + iff(runner_first_dest in (4, 6), 1, 0)
            + iff(runner_second_dest in (4, 6), 1, 0)
            + iff(runner_third_dest in (4, 6), 1, 0)
        ) earned_runs,
        count_if(event_type_code = 23) home_runs,
        count_if(event_type_code in (14, 15)) walks,
        count_if(event_type_code = 15) ibb,
        count_if(event_type_code = 16) hbp,
        count_if(event_type_code = 3) strikeouts
    from
        events
    group by
        season
)

select
    *,
    9 * earned_runs / nullif(innings_pitched, 0) lg_era,
    9 * runs / nullif(innings_pitched, 0) lg_ra9,
    lg_era - (13 * home_runs + 3 * (walks + hbp) - 2 * strikeouts) / nullif(innings_pitched, 0) fip_constant
from
    totals
