{{ config(
    materialized='incremental',
    table_type='iceberg',
    unique_key=['coin_id', 'date_stamp'],
    incremental_strategy='merge'
) }}

with price_history_windowed as (
    select *
    from {{ ref('stg_coin_price_history') }}
    {% if is_incremental() %}
    where cast(recorded_date as date) >= (
        select max(date_stamp) - interval '6' day
        from {{ this }}
    )
    {% endif %}
),

-- Aggregate hourly points into daily OHLC + close market cap/volume
history_info as (
    select
        coin_id,
        cast(recorded_date as date) as date_stamp,
        min_by(price_usd, recorded_at) as open_price,
        max_by(price_usd, recorded_at) as close_price,
        max(price_usd) as high_price,
        min(price_usd) as low_price,
        max_by(market_cap_usd, recorded_at) as close_market_cap,
        max_by(total_volume_usd, recorded_at) as close_total_volume
    from price_history_windowed
    group by
        coin_id,
        cast(recorded_date as date)
),

market_info as (
    select
        coin_id,
        arbitrary(coin_name) as name_of_coin
    from {{ ref('stg_coins_markets') }}
    where coin_id is not null
    group by coin_id
),

metrics_data as (
    select
        hi.*,
        mi.name_of_coin,
        lag(hi.close_price, 1) over (
            partition by hi.coin_id
            order by hi.date_stamp asc
        ) as prev_day_price
    from history_info hi
    left join market_info mi
        on hi.coin_id = mi.coin_id
),

final_metrics as (
    select
        *,
        case
            when prev_day_price is null then 0
            when prev_day_price = 0 then null
            else round(((close_price - prev_day_price) / prev_day_price) * 100, 2)
        end as daily_price_change_pcg_raw,
        round(avg(close_price) over (
            partition by coin_id
            order by date_stamp asc
            rows between 6 preceding and current row
        ), 2) as moving_avg_7d
    from metrics_data
)

select
    coin_id,
    name_of_coin,
    date_stamp,
    open_price,
    high_price,
    low_price,
    close_price,
    close_market_cap,
    close_total_volume,
    prev_day_price,
    coalesce(daily_price_change_pcg_raw, 0) as daily_price_change_pcg,
    moving_avg_7d
from final_metrics
