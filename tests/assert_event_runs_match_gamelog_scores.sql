-- Reconciliation: runs summed from play-by-play must equal each game's final score
-- in the game logs, which Retrosheet compiles separately from the event files.
-- Any row returned is a game whose events and box score disagree.
-- Forfeits are excluded because their official score is not what happened on the field.

with event_runs as (

    select
        game_id,
        sum(iff(is_home_batting, runs_on_event, 0))     as home_runs_from_events,
        sum(iff(not is_home_batting, runs_on_event, 0)) as away_runs_from_events
    from {{ ref('stg_events') }}
    group by game_id

)

select
    g.game_id,
    g.away_score,
    e.away_runs_from_events,
    g.home_score,
    e.home_runs_from_events
from {{ ref('stg_gamelogs') }} as g
inner join event_runs as e
    on g.game_id = e.game_id
where g.forfeit_info is null
  and (
        g.away_score != e.away_runs_from_events
     or g.home_score != e.home_runs_from_events
  )
