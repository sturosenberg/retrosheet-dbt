{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- aggregate hitter stats by season

with ww as (
    select * from {{ ref('dim_woba_weights') }}
),
pa as (
    select * from {{ ref('int_plate_appearances') }}
),
rosters as (
    select
        player_id,
        season,
        max(first_name) first_name,
        max(last_name) last_name,
        listagg(distinct team_id, ', ') teams,
        listagg(distinct position, ', ') positions
    from
        {{ ref('stg_rosters') }}
    group by
        1,
        2
)
select
    pa.batter_id,
    r.first_name,
    r.last_name,
    pa.season,
    teams,
    positions,
    round(
        sum(
            case
                when pa.outcome in ('walk', 'hit_by_pitch', 'single', 'double', 'triple', 'home_run')
                    then ww.woba_weight
                else 0
            end
        ) / nullif(count_if(
            pa.is_at_bat
            or pa.outcome = 'walk'
            or pa.is_sacrifice_fly
            or pa.is_hbp
        ), 0),
        3
    ) as woba,
    count(*) as plate_appearances,
    count_if(pa.is_hit) hits,
    count_if(pa.is_walk) walks,
    count_if(pa.outcome = 'intentional_walk') ibb,
    count_if(pa.is_hbp) hbp,
    count_if(pa.is_sacrifice_fly) sf,
    nullif(count_if(is_at_bat), 0) at_bats,
    count_if(pa.outcome = 'single') "1B",
    count_if(pa.outcome = 'double') "2B",
    count_if(pa.outcome = 'triple') "3B",
    count_if(pa.outcome = 'home_run') "HR",
    count_if(pa.outcome = 'strikeout') so,
    round(hits / at_bats, 3) avg,
    sum(pa.rbi) rbi,
    round(
        (hits + walks + hbp) / nullif(at_bats + walks + hbp + sf, 0),
        3
    ) obp,
    round(
        sum(total_bases) / nullif(at_bats, 0),
        3
    ) slg,
    obp + slg ops,
    count_if(is_gdp) gdp,
from
    pa
    left join ww on pa.outcome = ww.outcome
    and pa.season = ww.season
    left join rosters r on r.player_id = pa.batter_id
    and r.season = pa.season
group by
    1,
    2,
    3,
    4,
    5,
    6
