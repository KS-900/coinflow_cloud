with markets as (
    select *
    from {{ ref('stg_coins_markets') }}
),

metadata as (
    select
        coin_id,
        categories,
        category_count,
        -- Grab the first category in the array as the primary category
        element_at(categories, 1) as primary_category,
        array_join(categories, ', ') as categories_list,
        snapshot_date
    from {{ ref('stg_coin_categories') }}
),

enriched as (
    select
        m.coin_id,
        m.symbol,
        m.coin_name,
        coalesce(meta.primary_category, 'Uncategorized') as primary_category,
        meta.categories,
        coalesce(meta.categories_list, '') as categories_list,
        coalesce(meta.category_count, 0) as category_count,
        m.current_price_usd,
        m.market_cap_usd,
        m.market_cap_rank,
        m.total_volume_24h_usd,
        m.high_24h_usd,
        m.low_24h_usd,
        m.price_change_pct_24h,
        m.circulating_supply,
        m.all_time_high_usd,
        m.all_time_low_usd,
        m.source_updated_at,
        m.snapshot_date
    from markets m
    left join metadata meta
        on m.coin_id = meta.coin_id
       and m.snapshot_date = meta.snapshot_date
)

select * from enriched
