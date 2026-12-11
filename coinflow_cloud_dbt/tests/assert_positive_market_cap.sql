-- Fails if any coin or daily summary has a zero or negative market cap
select
    coin_id,
    date_stamp,
    close_market_cap
from {{ ref('fct_daily_coin_performance') }}
where close_market_cap is not null
  and close_market_cap <= 0
