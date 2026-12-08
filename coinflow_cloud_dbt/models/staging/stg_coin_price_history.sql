with source as (
    select * from {{ source('coinflow_curated', 'coin_price_history') }}
),

renamed as (
    select
        coin_id,
        "timestamp" as recorded_at,
        date_trunc('day', "timestamp") as recorded_date,
        round(cast(price as double), 2) as price_usd,
        round(cast(market_cap as double), 2) as market_cap_usd,
        round(cast(total_volume as double), 2) as total_volume_usd,
        cast(chart_days as bigint) as chart_days,
        updated_at as ingested_at,
        cast(dt as date) as snapshot_date
    from source
    where coin_id is not null
      and "timestamp" is not null
)

select * from renamed
