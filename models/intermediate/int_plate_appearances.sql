{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

with source as (

    select * from {{ ref('stg_events') }}

    {% if is_incremental() %}
    where season >= (select coalesce(max(season), 0) from {{ this }})
    {% if var('reload_seasons') | length > 0 %}
       or season in ({{ var('reload_seasons') | join(', ') }})
    {% endif %}
    {% endif %}

),
formatted as (
    select
        season,
        game_id,
        event_key,
        event_seq,
        hit_value > 0 as is_hit,
        hit_value as total_bases,
        is_sacrifice_fly,
        is_sacrifice_hit,
        is_at_bat,
        batter_id,
        team_batting,
        pitcher_id,
        team_pitching,
        event_type_code in (14, 15) is_walk,
        event_type_code = 16 is_hbp,
        outs_before,
        outs_before + outs_on_event outs_after,
        (runner_on_first_id is not null)::int + (runner_on_second_id is not null)::int + (runner_on_third_id is not null)::int runners_on,
        rbi,
        runs_on_event,
        -- Runs scored from this event through the end of the half-inning.
        -- Computed over all events (before the batter-event filter) so runs
        -- on wild pitches, steals, balks, etc. are counted.
        sum(runs_on_event) over (
            partition by game_id, inning, is_home_batting
            order by event_seq asc
            rows between current row and unbounded following
        ) runs_to_end_of_inning,
        -- False for half-innings that ended before 3 outs (walk-offs,
        -- unplayed/shortened bottom halves). Computed over all events so a
        -- third out on a non-batter event (e.g. caught stealing) counts.
        max(outs_before + outs_on_event) over (
            partition by game_id, inning, is_home_batting
        ) >= 3 is_complete_inning,
        -- Third out clears the bases; otherwise take the next event's runners
        -- from the same half-inning.
        case
            when outs_before + outs_on_event >= 3 then 0
            else lead(
                (runner_on_first_id is not null)::int + (runner_on_second_id is not null)::int + (runner_on_third_id is not null)::int
            ) over(
                partition by game_id, inning, is_home_batting
                order by
                    event_seq asc
            )
        end runners_after,
        concat(
            case
                when runner_on_first_id is not null then '1'
                else '_'
            END,
            case
                when runner_on_second_id is not null then '2'
                else '_'
            end,
            case
                when runner_on_third_id is not null then '3'
                else '_'
            end
        ) runners_state,
        case
            when outs_before + outs_on_event >= 3 then NULL
                else lead(
                    concat(
                case
                    when runner_on_first_id is not null then '1'
                    else '_'
                END,
                case
                    when runner_on_second_id is not null then '2'
                    else '_'
                end,
                case
                    when runner_on_third_id is not null then '3'
                    else '_'
                end
            )
            ) over(
                partition by game_id, inning, is_home_batting
                order by
                    event_seq asc
            )
        end runners_state_after,
        is_batter_event,
        case
            when event_type_code = 2 then 'out'
            when event_type_code = 3 then 'strikeout'
            when event_type_code = 19 then 'fielders_choice'
            when event_type_code = 18 then 'error'
            when event_type_code = 16 then 'hit_by_pitch'
            when event_type_code = 11 then 'balk'
            when event_type_code = 20 then 'single'
            when event_type_code = 21 then 'double'
            when event_type_code = 22 then 'triple'
            when event_type_code = 23 then 'home_run'
            when event_type_code = 14 then 'walk'
            when event_type_code = 15 then 'intentional_walk'
            when event_type_code = 17 then 'interference'
            else NULL
        END outcome,
        is_home_batting,
        inning,
        away_score_before,
        home_score_before,
        is_double_play,
        case when is_double_play and batted_ball_type = 'G' then true else false end is_gdp,
        case when batter_defensive_position = 1 then 'P'
             when batter_defensive_position = 2 then 'C'
             when batter_defensive_position = 3 then '1B'
             when batter_defensive_position = 4 then '2B'
             when batter_defensive_position = 5 then '3B'
             when batter_defensive_position = 6 then 'SS'
             when batter_defensive_position = 7 then 'LF'
             when batter_defensive_position = 8 then 'CF'
             when batter_defensive_position = 9 then 'RF'
             when batter_defensive_position = 10 then 'DH'
        end batter_defensive_position
    from
        source
)
select
    *
from
    formatted
where
    is_batter_event
