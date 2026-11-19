{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- aggregate hitter stats by season, rolled up from season+team

with hst as (
    select * from {{ ref('fct_hitters_season_team') }}
),
ww as (
    select
        season,
        max(case when outcome = 'walk' then woba_weight end) w_ubb,
        max(case when outcome = 'hit_by_pitch' then woba_weight end) w_hbp,
        max(case when outcome = 'single' then woba_weight end) w_1b,
        max(case when outcome = 'double' then woba_weight end) w_2b,
        max(case when outcome = 'triple' then woba_weight end) w_3b,
        max(case when outcome = 'home_run' then woba_weight end) w_hr
    from
        {{ ref('dim_woba_weights') }}
    group by
        1
),
league_avg as (
    select * from {{ ref('fct_league_season_averages') }}
),
position_avg as (
    select season, position, ops from {{ ref('fct_hitters_season_position') }}
),
-- position with the most plate appearances (PH/PR excluded), all teams combined
primary_position as (
    select
        batter_id,
        season,
        batter_defensive_position position
    from
        {{ ref('int_plate_appearances') }}
    where
        batter_defensive_position is not null
    group by
        1,
        2,
        3
    qualify row_number() over (
        partition by batter_id, season
        order by count(*) desc, batter_defensive_position
    ) = 1
),
qualifying as (
    select season, min_pa from {{ ref('dim_qualifying_thresholds') }} where league = 'MLB'
),
totals as (
    select
        batter_id,
        any_value(first_name) first_name,
        any_value(last_name) last_name,
        season,
        listagg(distinct team, ', ') teams,
        listagg(distinct league, ', ') within group (order by league) leagues,
        any_value(positions) positions,
        sum(plate_appearances) plate_appearances,
        sum(hits) hits,
        sum(walks) walks,
        sum(ibb) ibb,
        sum(hbp) hbp,
        sum(sf) sf,
        nullif(coalesce(sum(at_bats), 0), 0) at_bats,
        sum("1B") "1B",
        sum("2B") "2B",
        sum("3B") "3B",
        sum("HR") "HR",
        sum(so) so,
        sum(tb) tb,
        sum(rbi) rbi,
        sum(gdp) gdp
    from
        hst
    group by
        batter_id,
        season
),
stats as (
select
    t.batter_id,
    t.first_name,
    t.last_name,
    t.season,
    t.teams,
    t.leagues,
    t.positions,
    round(
        (
            coalesce(ww.w_ubb, 0) * (t.walks - t.ibb)
            + coalesce(ww.w_hbp, 0) * t.hbp
            + coalesce(ww.w_1b, 0) * t."1B"
            + coalesce(ww.w_2b, 0) * t."2B"
            + coalesce(ww.w_3b, 0) * t."3B"
            + coalesce(ww.w_hr, 0) * t."HR"
        ) / nullif(coalesce(t.at_bats, 0) + (t.walks - t.ibb) + t.sf + t.hbp, 0),
        3
    ) as woba,
    t.plate_appearances,
    t.hits,
    t.walks,
    t.ibb,
    t.hbp,
    t.sf,
    t.at_bats,
    t."1B",
    t."2B",
    t."3B",
    t."HR",
    t.so,
    t.tb,
    round(t.hits / t.at_bats, 3) avg,
    t.rbi,
    round(
        (t.hits + t.walks + t.hbp) / nullif(t.at_bats + t.walks + t.hbp + t.sf, 0),
        3
    ) obp,
    round(t.tb / t.at_bats, 3) slg,
    obp + slg ops,
    t.gdp
from
    totals t
    left join ww on ww.season = t.season
)
select
    s.*,
    -- not park-adjusted
    round(100 * (s.obp / nullif(l.obp, 0) + s.slg / nullif(l.slg, 0) - 1)) ops_plus,
    -- 3.1 PA per team game, across all teams the player played for
    coalesce(s.plate_appearances >= q.min_pa, false) is_qualified,
    pp.position primary_position,
    -- player OPS minus MLB-wide OPS at primary position
    round(s.ops - pa.ops, 3) ops_vs_position
from
    stats s
    left join league_avg l on l.season = s.season
    left join qualifying q on q.season = s.season
    left join primary_position pp on pp.batter_id = s.batter_id
    and pp.season = s.season
    left join position_avg pa on pa.season = s.season
    and pa.position = pp.position
