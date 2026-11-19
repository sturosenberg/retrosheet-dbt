-- One row per play-by-play event.
-- Incremental by season: delete+insert keyed on season replaces whole seasons,
-- which matches how the loader replaces them in RAW.
{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

with source as (
    select * from {{ source('retrosheet', 'events') }}
    {% if is_incremental() %}
    where season >= (select coalesce(max(season), 0) from {{ this }})
    {% if var('reload_seasons') | length > 0 %}
       or season in ({{ var('reload_seasons') | join(', ') }})
    {% endif %}
    {% endif %}

),

renamed as (
    select
        game_id || '-' || event_id                  as event_key,
        season,
        game_id,
        event_id::int                               as event_seq,
        inn_ct::int                                 as inning,
        bat_home_id::int = 1                        as is_home_batting,
        outs_ct::int                                as outs_before,
        balls_ct::int                               as balls,
        strikes_ct::int                             as strikes,
        away_score_ct::int                          as away_score_before,
        home_score_ct::int                          as home_score_before,
        resp_bat_id                                 as batter_id,
        resp_pit_id                                 as pitcher_id,
        event_tx                                    as event_text,
        event_cd::int                               as event_type_code,
        bat_event_fl = 'T'                          as is_batter_event,
        ab_fl = 'T'                                 as is_at_bat,
        sf_fl = 'T'                                 as is_sacrifice_fly,
        sh_fl = 'T'                                 as is_sacrifice_hit,
        dp_fl = 'T'                                 as is_double_play,
        leadoff_fl = 'T'                            as is_lead_off,
        h_cd::int                                   as hit_value,
        event_outs_ct::int                          as outs_on_event,
        rbi_ct::int                                 as rbi,
        battedball_cd                               as batted_ball_type,
        nullif(base1_run_id, '')                    as runner_on_first_id,
        nullif(base2_run_id, '')                    as runner_on_second_id,
        nullif(base3_run_id, '')                    as runner_on_third_id,
        bat_dest_id::int                            as batter_dest,
        run1_dest_id::int                           as runner_first_dest,
        run2_dest_id::int                           as runner_second_dest,
        run3_dest_id::int                           as runner_third_dest,
        iff(bat_home_id = 1, home_team_id, away_team_id) as team_batting,
        iff(bat_home_id = 0, home_team_id, away_team_id) as team_pitching,
        nullif(run1_resp_pit_id, '')                as runner_first_resp_pit,
        nullif(run2_resp_pit_id, '')                as runner_second_resp_pit,
        nullif(run3_resp_pit_id, '')                as runner_third_resp_pit,
        -- who was actually on the field, which can differ from the responsible
        -- batter/pitcher after a mid-plate-appearance substitution
        nullif(bat_id, '')                          as batter_at_plate_id,
        nullif(pit_id, '')                          as fielder_pos1_id,
        nullif(pos2_fld_id, '')                     as fielder_pos2_id,
        nullif(pos3_fld_id, '')                     as fielder_pos3_id,
        nullif(pos4_fld_id, '')                     as fielder_pos4_id,
        nullif(pos5_fld_id, '')                     as fielder_pos5_id,
        nullif(pos6_fld_id, '')                     as fielder_pos6_id,
        nullif(pos7_fld_id, '')                     as fielder_pos7_id,
        nullif(pos8_fld_id, '')                     as fielder_pos8_id,
        nullif(pos9_fld_id, '')                     as fielder_pos9_id,
        bat_fld_cd                                  as batter_defensive_position,
    from source
)

select
    *,
    -- Destination codes 4, 5 and 6 all mean the runner scored
    -- (earned, unearned, team-unearned).
    iff(batter_dest >= 4, 1, 0)
      + iff(runner_first_dest >= 4, 1, 0)
      + iff(runner_second_dest >= 4, 1, 0)
      + iff(runner_third_dest >= 4, 1, 0)       as runs_on_event
from renamed
