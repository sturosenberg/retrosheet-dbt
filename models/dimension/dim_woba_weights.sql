{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

with pa as (
    select * from {{ ref('int_plate_appearances') }}
    where is_complete_inning
),

-- Run value of each PA: change in run expectancy plus runs scored on the play.
-- Inning-ending events have no post state (outs_after = 3), so their
-- run expectancy after the play is 0.
pa_run_values as (
    select
        pa.*,
        coalesce(re_post.expected_runs, 0)
            - re_pre.expected_runs
            + pa.runs_on_event as run_value
    from
        pa
        left join {{ ref('dim_run_expectancy') }} re_pre
            on pa.runners_state = re_pre.runners_state
            and pa.outs_before = re_pre.outs_state
            and pa.season = re_pre.season
        left join {{ ref('dim_run_expectancy') }} re_post
            on pa.runners_state_after = re_post.runners_state
            and pa.outs_after = re_post.outs_state
            and pa.season = re_post.season
),

raw_weights as (
    select
        season,
        outcome,
        count(*) as events,
        avg(run_value) as weight
    from pa_run_values
    group by 1, 2
),

-- Linear weights relative to an out (out = 0).
relative_weights as (
    select
        rw.*,
        rw.weight - outs.weight as weight_above_out
    from
        raw_weights rw
        inner join raw_weights outs
            on rw.season = outs.season
            and outs.outcome = 'out'
),

-- League OBP and unscaled league wOBA, both excluding intentional walks
-- (FanGraphs convention). Denominator: AB + uBB + HBP + SF.
league as (
    select
        p.season,
        sum(
            case
                when p.is_hit or p.outcome in ('walk', 'hit_by_pitch') then 1
                else 0
            end
        ) / nullif(sum(
            case
                when p.is_at_bat
                    or p.is_sacrifice_fly
                    or p.outcome in ('walk', 'hit_by_pitch') then 1
                else 0
            end
        ), 0) as league_obp,
        sum(
            case
                when p.outcome in ('walk', 'hit_by_pitch', 'single', 'double', 'triple', 'home_run')
                    then w.weight_above_out
                else 0
            end
        ) / nullif(sum(
            case
                when p.is_at_bat
                    or p.is_sacrifice_fly
                    or p.outcome in ('walk', 'hit_by_pitch') then 1
                else 0
            end
        ), 0) as league_woba_unscaled
    from
        pa p
        left join relative_weights w
            on p.season = w.season
            and p.outcome = w.outcome
    group by 1
)

select
    w.season,
    w.outcome,
    w.events,
    w.weight,
    w.weight_above_out,
    l.league_obp,
    l.league_obp / nullif(l.league_woba_unscaled, 0) as woba_scale,
    w.weight_above_out * l.league_obp / nullif(l.league_woba_unscaled, 0) as woba_weight
from
    relative_weights w
    inner join league l
        on w.season = l.season
