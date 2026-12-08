with coin_name_category as (
    select
        coin_id,
        coin_name as name,
        coalesce(category_name, 'Uncategorized') as category
    from {{ ref('int_coin_categories_unnested') }}
),

coin_symbol as (
    select
        coin_id,
        coin_name as name_of_coin,
        symbol as symbol_name
    from {{ ref('stg_coins_markets') }}
),

first_seen_date as (
    select
        coin_id,
        min(cast(recorded_date as date)) as first_seen_date
    from {{ ref('stg_coin_price_history') }}
    group by coin_id
),

final_coin as (
    select
        cnc.coin_id,
        cnc.name,
        cnc.category,
        cs.symbol_name,
        fsd.first_seen_date,
        row_number() over (
            partition by cnc.coin_id, cnc.category
            order by cs.symbol_name asc
        ) as rn
    from coin_name_category cnc
    left join coin_symbol cs
        on cnc.coin_id = cs.coin_id
    left join first_seen_date fsd
        on cnc.coin_id = fsd.coin_id
)

select
    coin_id,
    name as coin_name,
    symbol_name as symbol,
    category,
    first_seen_date
from final_coin
where rn = 1
