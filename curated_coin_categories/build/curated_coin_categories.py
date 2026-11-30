from __future__ import annotations

import io
import json
import logging
import os
from datetime import datetime, timezone

import boto3
import pyarrow as pa
import pyarrow.parquet as pq

logger = logging.getLogger()
logger.setLevel(logging.INFO)
if not logger.handlers:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")

s3 = boto3.client("s3")

BUCKET = "aws-coinflow-s3-bucket"
RAW_PREFIX = "raw/coin_categories"
CURATED_PREFIX = "curated/coin_categories"
KEY = "raw/coin_categories/latest.json"

# 1. EXPLICIT SCHEMA (1 row per coin with a typed list of categories + core metadata)
COIN_CATEGORIES_SCHEMA = pa.schema([
    pa.field("coin_id", pa.string(), nullable=False),
    pa.field("symbol", pa.string(), nullable=False),
    pa.field("name", pa.string(), nullable=False),
    pa.field("categories", pa.list_(pa.string()), nullable=False),
    pa.field("category_count", pa.int64(), nullable=False),
    pa.field("updated_at", pa.timestamp("us", tz="UTC"), nullable=True),
])


def _read_raw_categories(bucket: str, key: str) -> dict:
    """
    Fetch `key` ('raw/coin_categories/latest.json') from S3
    and return the parsed dictionary keyed by `coin_id`.
    """
    response = s3.get_object(Bucket=bucket, Key=key)
    raw = json.load(response["Body"])
    # Assuming the structure is {coin_id: {...}, ...}
    return raw


def _normalize_coin_category(coin_id: str, wrapper: dict) -> dict:
    """
    Map one coin's wrapper object (`{"updated_at": ..., "data": {...}}`)
    to match COIN_CATEGORIES_SCHEMA field-for-field.

    Hints:
    1. Extract `payload = wrapper.get("data", {})`.
    2. Parse `updated_at` from `wrapper.get("updated_at")` using `datetime.fromisoformat(...)`.
    3. Clean the `categories` list:
       - CoinGecko sometimes includes `None` or empty strings inside `payload.get("categories", [])`.
       - Filter them out: `[str(c).strip() for c in (payload.get("categories") or []) if c]`
    4. Safely cast integer/float fields (`block_time_in_minutes`, `market_cap_rank`,
       `sentiment_votes_up_percentage`, `sentiment_votes_down_percentage`), handling `None`.
    5. Return a single dictionary matching every field name in `COIN_CATEGORIES_SCHEMA`.
    """
    payload = wrapper.get("data", {})
    updated_at = wrapper.get("updated_at")
    if updated_at:
        updated_at = datetime.fromisoformat(updated_at.replace("Z", "+00:00"))

    categories = [str(c).strip() for c in (payload.get("categories") or []) if c]

    return {
        "coin_id": coin_id,
        "symbol": payload.get("symbol"),
        "name": payload.get("name"),
        "categories": categories,
        "category_count": len(categories),
        "updated_at": updated_at,
    }


def _write_parquet_to_s3(records: list[dict], bucket: str, key: str) -> int:
    """Serializes normalized records into a Snappy-compressed Parquet file in S3."""
    table = pa.Table.from_pylist(records, schema=COIN_CATEGORIES_SCHEMA)

    buffer = io.BytesIO()
    pq.write_table(table, buffer, compression="snappy")

    parquet_bytes = buffer.getvalue()
    s3.put_object(
        Bucket=bucket,
        Key=key,
        Body=parquet_bytes,
        ContentType="application/octet-stream",
    )
    return len(parquet_bytes)


def lambda_handler(event, context):
    bucket = os.getenv("S3_BUCKET", BUCKET)
    dt = (event.get("dt") if isinstance(event, dict) else None) or datetime.now(timezone.utc).strftime("%Y-%m-%d")

    raw_by_coin = _read_raw_categories(bucket, KEY)
    if not raw_by_coin:
        logger.warning("No raw categories found at s3://%s/%s", bucket, KEY)
        return {"status": "empty", "dt": dt}

    normalized: list[dict] = []
    for coin_id, wrapper in raw_by_coin.items():
        if isinstance(wrapper, dict) and "data" in wrapper:
            normalized.append(_normalize_coin_category(coin_id, wrapper))

    if not normalized:
        logger.warning("Normalized 0 coin records from %s", KEY)
        return {"status": "empty_rows", "dt": dt}

    output_key = f"{CURATED_PREFIX}/dt={dt}/coin_categories.parquet"
    bytes_written = _write_parquet_to_s3(normalized, bucket, output_key)

    logger.info(
        "Wrote %d rows (%d bytes) to s3://%s/%s",
        len(normalized), bytes_written, bucket, output_key,
    )
    return {
        "bucket": bucket,
        "key": output_key,
        "rows": len(normalized),
        "bytes": bytes_written,
    }


if __name__ == "__main__":
    result = lambda_handler({}, None)
    print(json.dumps(result, indent=2))
