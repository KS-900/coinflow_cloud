with source as (
    select * from {{ source('coinflow_curated', 'coin_price_history') }}
),

renamed as (
    select
        coin_id,
        "timestamp" as recorded_at,
        date_trunc('day', "timestamp") as recorded_date,
        cast(price as double) as price_usd,
        nullif(cast(market_cap as double), 0) as market_cap_usd,
        cast(total_volume as double) as total_volume_usd,
        cast(chart_days as bigint) as chart_days,
        updated_at as ingested_at,
        cast(dt as date) as snapshot_date
    from source
    where coin_id is not null
      and "timestamp" is not null
)

select * from renamed
