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
DEFAULT_CHART_DAYS = 90
RAW_PREFIX = "raw/coin_price_history"
CURATED_PREFIX = "curated/coin_price_history"
KEY = "raw/coin_price_history/chart_days=90/latest.json"

# 1. EXPLICIT SCHEMA (Tabular grain: 1 row per coin per timestamp)
PRICE_HISTORY_SCHEMA = pa.schema([
    pa.field("coin_id", pa.string(), nullable=False),
    pa.field("timestamp", pa.timestamp("us", tz="UTC"), nullable=False),
    pa.field("price", pa.float64(), nullable=True),
    pa.field("market_cap", pa.float64(), nullable=True),
    pa.field("total_volume", pa.float64(), nullable=True),
    pa.field("chart_days", pa.int64(), nullable=False),
    pa.field("updated_at", pa.timestamp("us", tz="UTC"), nullable=True),
])


def _read_raw_history(bucket: str, key: str) -> dict:
    """
    Fetch `key` (e.g., 'raw/coin_price_history/chart_days=90/latest.json') from S3
    and return the parsed dictionary keyed by `coin_id`.
    """
    response = s3.get_object(Bucket=bucket, Key=key)
    raw = json.load(response["Body"])
    # Assuming the structure is {coin_id: {...}, ...}
    return raw


def _flatten_coin_history(coin_id: str, wrapper: dict, default_chart_days: int) -> list[dict]:
    """
    TODO: Explode one coin's parallel arrays ('prices', 'market_caps', 'total_volumes')
    into a list of flat row dictionaries matching PRICE_HISTORY_SCHEMA.

    Hints:
    1. Extract `payload = wrapper.get("data", {})` and `chart_days = int(wrapper.get("chart_days", default_chart_days))`.
    2. Parse `updated_at` with `datetime.fromisoformat(...)` if present.
    3. Build lookup dicts for market_caps and total_volumes keyed by timestamp_ms:
         mc_by_ts = {int(ts): val for ts, val in payload.get("market_caps", []) if len(...) == 2}
         vol_by_ts = {int(ts): val for ts, val in payload.get("total_volumes", []) if len(...) == 2}
    4. Loop over `[ts_ms, price]` in `payload.get("prices", [])`:
       - Convert `ts_ms` (milliseconds) to a timezone-aware UTC datetime:
         `datetime.fromtimestamp(ts_ms / 1000.0, tz=timezone.utc)`
       - Cast `price`, `market_cap`, and `total_volume` to `float(...)` (handling None).
       - Append one dict matching `PRICE_HISTORY_SCHEMA` to your rows list.
    """
    payload = wrapper.get("data", {})
    chart_days = int(wrapper.get("chart_days", default_chart_days))
    mc_by_ts = {int(ts): val for ts, val in payload.get("market_caps", []) if len((ts, val)) == 2}
    vol_by_ts = {int(ts): val for ts, val in payload.get("total_volumes", []) if len((ts, val)) == 2}
    for ts_ms, price in payload.get("prices", []):
        # Convert milliseconds to seconds and create a UTC datetime
        timestamp = datetime.fromtimestamp(ts_ms / 1000.0, tz=timezone.utc)
        market_cap = mc_by_ts.get(int(ts_ms))
        total_volume = vol_by_ts.get(int(ts_ms))
        yield {
            "coin_id": coin_id,
            "timestamp": timestamp,
            "price": float(price) if price is not None else None,
            "market_cap": float(market_cap) if market_cap is not None else None,
            "total_volume": float(total_volume) if total_volume is not None else None,
            "chart_days": chart_days,
            "updated_at": datetime.now(timezone.utc),
        }
    
    raise NotImplementedError("Implement array-to-row flattening")


def _write_parquet_to_s3(records: list[dict], bucket: str, key: str) -> int:
    """Serializes normalized records into a Snappy-compressed Parquet file in S3."""
    table = pa.Table.from_pylist(records, schema=PRICE_HISTORY_SCHEMA)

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
    chart_days = int(os.getenv("COINGECKO_CHART_DAYS", str(DEFAULT_CHART_DAYS)))
    dt = (event.get("dt") if isinstance(event, dict) else None) or datetime.now(timezone.utc).strftime("%Y-%m-%d")

    raw_key = f"{RAW_PREFIX}/chart_days={chart_days}/latest.json"
    raw_by_coin = _read_raw_history(bucket, raw_key)

    if not raw_by_coin:
        logger.warning("No raw price history found at s3://%s/%s", bucket, raw_key)
        return {"status": "empty", "dt": dt}

    all_rows: list[dict] = []
    for coin_id, wrapper in raw_by_coin.items():
        if isinstance(wrapper, dict):
            all_rows.extend(_flatten_coin_history(coin_id, wrapper, chart_days))

    if not all_rows:
        logger.warning("Parsed 0 time-series rows from %s", raw_key)
        return {"status": "empty_rows", "dt": dt}

    output_key = f"{CURATED_PREFIX}/dt={dt}/chart_days={chart_days}/coin_price_history.parquet"
    bytes_written = _write_parquet_to_s3(all_rows, bucket, output_key)

    logger.info(
        "Wrote %d rows across %d coins (%d bytes) to s3://%s/%s",
        len(all_rows), len(raw_by_coin), bytes_written, bucket, output_key,
    )
    return {
        "bucket": bucket,
        "key": output_key,
        "coins": len(raw_by_coin),
        "rows": len(all_rows),
        "bytes": bytes_written,
    }


if __name__ == "__main__":
    result = lambda_handler({}, None)
    print(json.dumps(result, indent=2))
