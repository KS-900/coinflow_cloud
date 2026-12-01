# Learning Journal: AWS CoinGecko Data Pipeline (Bronze → Silver → Catalogue)

## 1. Architecture Decisions: Why I Built It This Way

### Bronze (Raw) vs. Silver (Curated) Layers
* **Why separate `raw/` and `curated/` prefixes in S3:**
  * **Raw (`raw/`):** Stores exact API responses in JSON so I always have an immutable source of truth if transformation logic changes later.
  * **Curated (`curated/`):** Converts JSON into **Snappy-compressed Parquet** with strict schemas so analytical queries run faster, cost less, and never break due to unexpected data types.
* **Why I used a single upserted `latest.json` in `raw/`:**
  * Instead of creating duplicate timestamped JSON files on every run, I implemented a **read-merge-write (upsert)** pattern keyed by `coin_id`. Each run updates existing coins with the freshest API snapshot while preserving older records if a run stops early.
* **Why I built three separate conversion scripts (`curated_coin_markets.py`, `curated_coin_price.py`, `curated_coin_categories.py`):**
  * Each dataset has a different grain and shape (flat market metrics vs. exploded 90-day time-series arrays vs. nested category lists). Separating them isolates failures, allows tailored memory limits in Lambda, and keeps schemas clean.

### File Structure vs. Table Structure
* **File Format (Parquet + Snappy):** Defines how bytes are stored inside *one* file. Columnar storage groups identical data types together, allowing Snappy compression to shrink file sizes (~5.3 MB for 90 days of price history across 100 coins) and enabling query engines to skip unread columns.
* **Table Structure (Hive-Style Partitioning `dt=YYYY-MM-DD/`):** Defines how *multiple* files act like one SQL table. Naming folders `dt=2026-12-01/` enables **partition pruning**, so Athena only reads folders matching the `WHERE dt = ...` filter instead of scanning the entire bucket.

### Explicit Schema (`pyarrow.Schema`) Over Schema Inference
* **Why I defined explicit PyArrow schemas:**
  * JSON lacks strict numeric types—CoinGecko returns whole numbers as `int` and decimals as `float`, or returns `null` when data is missing. Enforcing `float64`, `int64`, `list_(string)`, and `timestamp("us", tz="UTC")` upfront guarantees a reliable data contract before data enters `curated/`.

---

## 2. Deployment, Automation & Cataloguing

### Cross-Platform Packaging for AWS Lambda (Windows → Linux)
```powershell
mkdir lambda\build_history -Force
pip install requests -t lambda\build_history `
    --platform manylinux2014_x86_64 --python-version 3.12 `
    --only-binary=:all: --implementation cp
copy lambda\coin_history.py lambda\build_history\
```
* **Why:** AWS Lambda runs on Linux, whereas my development machine is Windows. Installing Linux wheels (`manylinux2014_x86_64`) avoids `Archive creation error` and binary incompatibilities. Heavy C++ libraries like `pyarrow` belong in a local `requirements-dev.txt` for testing and in an AWS Lambda Layer (`AWSSDKPandas`) in production.

### Scheduling with EventBridge Scheduler (Terraform)
* **Why staggered `cron(...)` expressions:** Instead of `rate(1 day)` (which fires all scripts simultaneously), I scheduled each ingestion Lambda with staggered `cron(...)` expressions so they do not collide on CoinGecko's API rate limits.

### Data Cataloguing & Querying (AWS Glue + Athena)
* **Why AWS Glue Crawler + Athena:** S3 is object storage, not a database. Running a Glue Crawler over `s3://aws-coinflow-s3-bucket/curated/` infers the table definitions and registers `dt` partitions in the Glue Data Catalog so Amazon Athena can query the Parquet files directly with standard SQL.
* **Why I checked "Data Scanned" in Athena:** Athena bills per byte scanned ($5/TB). Comparing `SELECT *` against `SELECT coin_id, timestamp, price WHERE dt = '2026-12-01'` proved how **column pruning** (Parquet) and **partition pruning** (`dt=`) dramatically cut the bytes scanned.

---

## 3. Errors Encountered & How I Fixed Them

1. **S3 `AccessDenied` on Initial Upsert Run:**
   * *Cause:* Calling `s3.get_object()` on a file that does not exist yet returns `AccessDenied` (rather than `NoSuchKey`) when the IAM role lacks `s3:ListBucket`.
   * *Fix:* Caught both `NoSuchKey` and `AccessDenied` in `ClientError` to safely initialize an empty `{}` dictionary on the first run.
2. **Terminal Appearing Hung After `aws logs tail --follow`:**
   * *Cause:* Lambda finished cleanly (`END RequestId`), but `--follow` streams CloudWatch indefinitely until `Ctrl+C`.
   * *Fix:* Used `aws logs tail <log-group> --since 15m` for non-blocking log checks.
3. **Terraform `MalformedPolicyDocument` (`"://amazonaws.com"`):**
   * *Cause:* Typo in the IAM trust policy `Principal` service string in `glue.tf`.
   * *Fix:* Corrected the principal to `"://amazonaws.com"`.
4. **Athena `HIVE_INVALID_METADATA: Table descriptor contains duplicate columns`:**
   * *Cause:* `chart_days` existed both as a folder partition (`chart_days=90/`) and as a column inside `coin_price_history.parquet`, causing Glue Crawler to register `chart_days` twice.
   * *Fix:* Removed `chart_days=90/` from the S3 output path (keeping `dt=YYYY-MM-DD/` as the sole partition key), deleted the stale Glue table with `aws glue delete-table`, and re-ran the crawler.
5. **Athena Reserved Keyword (`timestamp`):**
   * *Cause:* `timestamp` is a reserved SQL keyword in Athena DDL.
   * *Fix:* Wrapped `` `timestamp` `` in backticks when writing manual `CREATE EXTERNAL TABLE` statements.

---

## 4. Useful CLI Commands Reference

```powershell
# Syntax check before deploying
python -c "import ast; ast.parse(open('lambda/coin_history.py', encoding='utf-8').read()); print('syntax OK')"

# Test Lambda with a 2-coin payload
'{"coin_ids":["bitcoin","ethereum"]}' | Out-File -Encoding ascii payload.json
aws lambda invoke --function-name coin_history_ingest --payload fileb://payload.json out.json
type out.json

# Trigger & monitor Glue Crawler
aws glue start-crawler --name coinflow-curated-crawler
aws glue get-crawler --name coinflow-curated-crawler --query "Crawler.State"

# Delete stale Glue table metadata before re-crawling
aws glue delete-table --database-name coinflow_curated --name coin_price_history
```
