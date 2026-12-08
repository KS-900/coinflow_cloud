with source as (
    select * from {{ source('coinflow_curated', 'coins_markets') }}
),

renamed as (
    select
        id as coin_id,
        lower(trim(symbol)) as symbol,
        trim(name) as coin_name,
        round(cast(current_price as double), 2) as current_price_usd,
        round(cast(market_cap as double), 2) as market_cap_usd,
        cast(market_cap_rank as bigint) as market_cap_rank,
        round(cast(total_volume as double), 2) as total_volume_24h_usd,
        round(cast(high_24h as double), 2) as high_24h_usd,
        round(cast(low_24h as double), 2) as low_24h_usd,
        round(cast(price_change_percentage_24h as double), 2) as price_change_pct_24h,
        round(cast(circulating_supply as double), 2) as circulating_supply,
        round(cast(ath as double), 2) as all_time_high_usd,
        round(cast(atl as double), 2) as all_time_low_usd,
        last_updated as source_updated_at,
        cast(dt as date) as snapshot_date
    from source
    where id is not null
)

select * from renamed
