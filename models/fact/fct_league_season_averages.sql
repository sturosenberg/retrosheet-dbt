{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='season',
    )
}}

-- MLB-wide hitting rate stats by season, derived from league totals

with t as (
    select * from {{ ref('fct_league_season_totals') }}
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
)
select
    t.season,
    t.leagues,
    round(t.hits / nullif(t.at_bats, 0), 3) avg,
    round(
        (t.hits + t.walks + t.hbp) / nullif(t.at_bats + t.walks + t.hbp + t.sf, 0),
        3
    ) obp,
    round(t.tb / nullif(t.at_bats, 0), 3) slg,
    obp + slg ops,
    round(
        (
            coalesce(ww.w_ubb, 0) * (t.walks - t.ibb)
            + coalesce(ww.w_hbp, 0) * t.hbp
            + coalesce(ww.w_1b, 0) * t."1B"
            + coalesce(ww.w_2b, 0) * t."2B"
            + coalesce(ww.w_3b, 0) * t."3B"
            + coalesce(ww.w_hr, 0) * t."HR"
        ) / nullif(t.at_bats + (t.walks - t.ibb) + t.sf + t.hbp, 0),
        3
    ) woba,
    round(
        (t.hits - t."HR") / nullif(t.at_bats - t.so - t."HR" + t.sf, 0),
        3
    ) babip,
    round(slg - avg, 3) iso,
    round(t.so / nullif(t.plate_appearances, 0), 3) k_pct,
    round(t.walks / nullif(t.plate_appearances, 0), 3) bb_pct,
    round(t."HR" / nullif(t.plate_appearances, 0), 4) hr_pct,
    round(t.plate_appearances / nullif(t.teams, 0), 1) pa_per_team,
    -- per team per game: each game has two teams
    round(t.runs / nullif(2 * t.games, 0), 2) runs_per_game
from
    t
    left join ww on ww.season = t.season
