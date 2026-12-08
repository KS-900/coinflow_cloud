with source as (
    select * from {{ source('coinflow_curated', 'coin_categories') }}
),

renamed as (
    select
        coin_id,
        lower(trim(symbol)) as symbol,
        trim(name) as coin_name,
        categories,
        cast(category_count as bigint) as category_count,
        updated_at as ingested_at,
        cast(dt as date) as snapshot_date
    from source
    where coin_id is not null
)

select * from renamed
