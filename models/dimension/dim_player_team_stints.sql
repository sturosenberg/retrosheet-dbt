{{
    config(
        materialized='table',
    )
}}

-- Player-team history (SCD2-style): one row per continuous stint of a player
-- with a team, built from game appearances in the play-by-play.
-- A stint continues across seasons while the player keeps appearing for the
-- same team, and ends when they next appear for a different team.
-- Appearances count batting, running and fielding (including pitching), so
-- defensive replacements and pinch runners are included.
--
-- valid_from is the first game of the stint; valid_to is the first game of the
-- player's next stint (exclusive), or null for their most recent stint. The
-- actual transaction date isn't in Retrosheet, so the change is dated by game.
-- Not incremental: a stint can span seasons, so the whole table is rebuilt.

with events as (
    select * from {{ ref('stg_events') }}
),
appearances as (
    select season, game_id, team_batting team_id, player_id
    from events
    unpivot (player_id for role in (
        batter_id, batter_at_plate_id, runner_on_first_id, runner_on_second_id, runner_on_third_id
    ))
    union
    select season, game_id, team_pitching, player_id
    from events
    unpivot (player_id for role in (
        pitcher_id, fielder_pos1_id, fielder_pos2_id, fielder_pos3_id, fielder_pos4_id,
        fielder_pos5_id, fielder_pos6_id, fielder_pos7_id, fielder_pos8_id, fielder_pos9_id
    ))
),
games as (
    select
        player_id,
        team_id,
        season,
        game_id,
        -- game_id is home team + yyyymmdd + game number (0 = single game)
        to_date(substr(game_id, 4, 8), 'YYYYMMDD') game_date,
        substr(game_id, 12, 1)::int game_number
    from
        appearances
),
-- gaps and islands: consecutive games with the same team share an island
islands as (
    select
        *,
        row_number() over (partition by player_id order by game_date, game_number, game_id) game_seq,
        game_seq
            - row_number() over (partition by player_id, team_id order by game_date, game_number, game_id)
            island
    from
        games
),
stints as (
    select
        player_id,
        team_id,
        min(season) first_season,
        max(season) last_season,
        min(game_date) first_game_date,
        max(game_date) last_game_date,
        min(game_seq) first_game_seq,
        count(*) games
    from
        islands
    group by
        player_id,
        team_id,
        island
),
ordered as (
    select
        *,
        row_number() over (partition by player_id order by first_game_seq) stint_seq,
        lead(first_game_date) over (partition by player_id order by first_game_seq) next_first_game_date
    from
        stints
)
select
    player_id || '-' || stint_seq stint_key,
    player_id,
    stint_seq,
    team_id,
    first_season,
    last_season,
    first_game_date,
    last_game_date,
    games,
    first_game_date valid_from,
    next_first_game_date valid_to,
    next_first_game_date is null is_current
from
    ordered
