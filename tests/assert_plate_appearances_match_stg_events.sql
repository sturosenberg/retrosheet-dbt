-- Row-level reconciliation: int_plate_appearances must hold exactly the batter events
-- from stg_events, with pass-through and derived columns agreeing.
-- Any row returned is an event that is missing on one side or has a mismatched value.

with stg as (

    select *
    from {{ ref('stg_events') }}
    where is_batter_event

),

int_states as (

    select *
    from {{ ref('int_plate_appearances') }}

)

select
    coalesce(s.event_key, i.event_key)  as event_key,
    case
        when i.event_key is null then 'missing from int_plate_appearances'
        when s.event_key is null then 'not a batter event in stg_events'
        else 'column mismatch'
    end                                 as issue
from stg as s
full outer join int_states as i
    on s.event_key = i.event_key
where s.event_key is null
   or i.event_key is null
   or s.season              is distinct from i.season
   or s.game_id             is distinct from i.game_id
   or s.event_seq           is distinct from i.event_seq
   or s.batter_id           is distinct from i.batter_id
   or s.pitcher_id          is distinct from i.pitcher_id
   or (s.event_type_code in (14, 15)) is distinct from i.is_walk
   or (s.event_type_code = 16)        is distinct from i.is_hbp
   or s.hit_value           is distinct from i.total_bases
   or s.rbi                 is distinct from i.rbi
   or s.runs_on_event       is distinct from i.runs_on_event
   or s.outs_before         is distinct from i.outs_before
   or s.outs_before + s.outs_on_event is distinct from i.outs_after
