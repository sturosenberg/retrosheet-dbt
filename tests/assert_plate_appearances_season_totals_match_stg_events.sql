-- Aggregate reconciliation: per-season totals in int_plate_appearances must equal
-- the same totals computed from batter events in stg_events.
-- Any row returned is a season where a total disagrees. This also catches
-- seasons missing from either side, e.g. after an incremental run.

with stg_totals as (

    select
        season,
        count(*)                                    as plate_appearances,
        count_if(is_at_bat)                         as at_bats,
        count_if(hit_value > 0)                     as hits,
        count_if(event_type_code in (14, 15))       as walks,
        count_if(event_type_code = 16)              as hit_by_pitch,
        sum(rbi)                                    as rbi,
        sum(runs_on_event)                          as runs
    from {{ ref('stg_events') }}
    where is_batter_event
    group by season

),

int_totals as (

    select
        season,
        count(*)                                    as plate_appearances,
        count_if(is_at_bat)                         as at_bats,
        count_if(is_hit)                            as hits,
        count_if(is_walk)                           as walks,
        count_if(is_hbp)                            as hit_by_pitch,
        sum(rbi)                                    as rbi,
        sum(runs_on_event)                          as runs
    from {{ ref('int_plate_appearances') }}
    group by season

)

select
    coalesce(s.season, i.season)    as season,
    s.plate_appearances             as stg_plate_appearances,
    i.plate_appearances             as int_plate_appearances,
    s.at_bats                       as stg_at_bats,
    i.at_bats                       as int_at_bats,
    s.hits                          as stg_hits,
    i.hits                          as int_hits,
    s.walks                         as stg_walks,
    i.walks                         as int_walks,
    s.hit_by_pitch                  as stg_hit_by_pitch,
    i.hit_by_pitch                  as int_hit_by_pitch,
    s.rbi                           as stg_rbi,
    i.rbi                           as int_rbi,
    s.runs                          as stg_runs,
    i.runs                          as int_runs
from stg_totals as s
full outer join int_totals as i
    on s.season = i.season
where s.plate_appearances is distinct from i.plate_appearances
   or s.at_bats           is distinct from i.at_bats
   or s.hits              is distinct from i.hits
   or s.walks             is distinct from i.walks
   or s.hit_by_pitch      is distinct from i.hit_by_pitch
   or s.rbi               is distinct from i.rbi
   or s.runs              is distinct from i.runs
