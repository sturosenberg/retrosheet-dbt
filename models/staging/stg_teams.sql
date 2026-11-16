-- One row per team per season.

select
    season,
    team_id,
    case league
        when 'A' then 'AL'
        when 'N' then 'NL'
        else league
    end                                          as league,
    case
        when city = 'St.Louis' then 'St. Louis'
        else city
    end                                          as fmt_city,
    nickname,
    fmt_city || ' ' || nickname                      as team_name,
from {{ source('retrosheet', 'teams') }}
    -- exclude All Star Teams
    where team_id not in ('ALS', 'NLS')
