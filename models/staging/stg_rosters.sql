-- One row per player per team per season.

select
    season,
    player_id,
    first_name,
    last_name,
    bats,
    throws,
    team_id,
    position
from {{ source('retrosheet', 'rosters') }}
