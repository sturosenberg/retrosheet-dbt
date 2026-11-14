-- One row per game from the Retrosheet game logs.
-- game_id is rebuilt in Retrosheet's event-file format (home team + yyyymmdd + game
-- number) so games join to stg_events.

with source as (

    select * from {{ source('retrosheet', 'gamelogs') }}

)

select
    home_team_id || game_date || game_num           as game_id,
    season,
    to_date(game_date, 'YYYYMMDD')                  as game_date,
    game_num                                        as game_number,
    away_team_id,
    home_team_id,
    away_league,
    home_league,
    away_score::int                                 as away_score,
    home_score::int                                 as home_score,
    try_to_number(length_outs)                      as length_outs,
    day_night,
    nullif(completion_info, '')                     as completion_info,
    nullif(forfeit_info, '')                        as forfeit_info,
    park_id,
    try_to_number(attendance)                       as attendance,
    try_to_number(duration_minutes)                 as duration_minutes,
    f94                                             as winning_pitcher_id,
    f96                                             as losing_pitcher_id
from source
