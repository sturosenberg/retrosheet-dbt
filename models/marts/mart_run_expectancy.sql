{{
    config(
        materialized='table',
    )
}}

with source as (

    select * from {{ ref('int_plate_appearances') }}
    where is_complete_inning

)
select
    runners_state,
    outs_before as outs_state,
    avg(runs_to_end_of_inning) as expected_runs
from
    source
group by
    1,
    2
