-- Fails if incremental merge ever creates duplicate (coin_id, date_stamp) rows
select
    coin_id,
    date_stamp,
    count(*) as row_count
from {{ ref('fct_daily_coin_performance') }}
group by 1, 2
having count(*) > 1
