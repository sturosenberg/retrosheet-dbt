{{
    config(
        materialized='table',
    )
}}

with games_on_base as (
    select
        game_id,
        batter_id,
        boolor_agg(is_hit or is_hbp or is_walk) got_on_base,
        substr(game_id, 4, 14) g_id,
        to_date(substr(game_id, 4, 8), 'YYYYMMDD') game_date,
        row_number() over (
            partition by batter_id
            order by
                g_id
        ) player_game_num
    from
         {{ ref('int_plate_appearances') }}
    group by
        game_id,
        batter_id
),
islands as (
    select
        *,
        row_number() over (
            partition by batter_id
            order by
                g_id
        ) seq,
        player_game_num - seq island
    from
        games_on_base
    where
        got_on_base
),
players as (
    select
        player_id,
        any_value(first_name || ' ' || last_name) player_name
    from
        {{ ref('stg_rosters') }}
    group by
        1
)
select
    batter_id,
    any_value(player_name) player_name,
    min(game_date) streak_start,
    max(game_date) streak_end,
    count(*) games,
from
    islands i
left join players p on p.player_id = i.batter_id
group by
    batter_id,
    island