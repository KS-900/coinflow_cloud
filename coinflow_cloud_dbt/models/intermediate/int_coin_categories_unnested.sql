with categories as (
    select
        coin_id,
        symbol,
        coin_name,
        categories,
        category_count,
        snapshot_date
    from {{ ref('stg_coin_categories') }}
),

exploded as (
    select
        c.coin_id,
        c.symbol,
        c.coin_name,
        trim(t.category_name) as category_name,
        c.category_count,
        c.snapshot_date
    from categories c
    left join unnest(c.categories) as t(category_name) on true
)

select * from exploded
