# Learning Journal: AWS CoinGecko Data Pipeline

## Phase 1: Ingest, Convert & Catalogue (Bronze → Silver)

### 1. Architecture Decisions: Why I Built It This Way
* **Bronze (`raw/`) vs. Silver (`curated/`):**
  * `raw/` preserves immutable JSON responses from CoinGecko as a source of truth.
  * `curated/` converts raw JSON into **Snappy-compressed Parquet** with strict schemas so analytical queries run faster, scan fewer bytes, and never fail on unexpected data types.
* **Single Upserted File (`latest.json`):**
  * Implemented a read-merge-write (upsert) pattern keyed by `coin_id` instead of creating duplicate timestamped files, ensuring each coin updates with the latest snapshot while preserving older records on partial runs.
* **Three Separate Conversion Scripts (`curated_coin_markets.py`, `curated_coin_price.py`, `curated_coin_categories.py`):**
  * Kept conversion scripts separate because each dataset has a different grain (flat rows vs. exploded 90-day time-series arrays vs. nested category lists), isolating failures and memory needs.
* **File Structure vs. Table Structure:**
  * **File Format (Parquet + Snappy):** Columnar layout inside a single file that shrinks storage and lets query engines skip unread columns.
  * **Table Structure (Hive Partitions `dt=YYYY-MM-DD/`):** Folder naming convention enabling **partition pruning** in Athena.
* **Explicit `pyarrow.Schema` Over Inference:**
  * Enforced strict types (`float64`, `int64`, `list_(string)`, `timestamp("us", tz="UTC")`) upfront so `null` values or integer/float shifts in JSON fail at ingestion rather than breaking downstream SQL.

### 2. Phase 1 Errors & Fixes
* **S3 `AccessDenied` on Initial Upsert:** Calling `s3.get_object()` on a non-existent key returns `AccessDenied` (not `NoSuchKey`) when `s3:ListBucket` is omitted. Handled both error codes to initialize `{}` on first run.
* **Terminal Appearing Hung After `aws logs tail --follow`:** Lambda finished cleanly (`END RequestId`), but `--follow` streams logs forever. Switched to `aws logs tail <log-group> --since 15m`.
* **Terraform `MalformedPolicyDocument`:** Fixed typo in IAM trust policy principal to `"amazonaws.com"`.
* **Athena `HIVE_INVALID_METADATA` (Duplicate Columns):** Removed `chart_days=90/` from the S3 folder path because `chart_days` already existed inside the Parquet schema; deleted stale Glue table metadata and re-crawled.

---

## Phase 2: Transform Where the Data Lives (Silver → Gold with `dbt-athena`)

### 1. Separating Storage, Metadata, and Compute (COIN-101)
* **Why `dbt-athena`:** Rather than moving data into an expensive always-on warehouse, `dbt-athena` transforms data directly where it lives on S3 using serverless Trino/Presto SQL.
* **Why a Dedicated Athena Workgroup (`coinflow-dbt-workgroup`):**
  * Isolates dbt query output metadata (`s3://aws-coinflow-s3-bucket/athena-results/dbt/`) from ad-hoc console queries.
  * Enforces a **10 GB per-query scan limit** (`bytes_scanned_cutoff_per_query`) as a cost-protection guardrail.
* **Why Separate Glue Databases (`coinflow_curated` vs. `coinflow_analytics`):**
  * `coinflow_curated` is managed by the AWS Glue Crawler (Silver layer).
  * `coinflow_analytics` is managed by dbt (Staging views, Intermediate models, and Gold marts), preventing the Glue Crawler from accidentally scanning temporary dbt staging folders.
* **Why `s3_data_dir` (`s3://aws-coinflow-s3-bucket/analytics/`):** Keeps Gold/analytics Parquet/Iceberg files cleanly separated from `raw/` and `curated/`.

### 2. Source Declarations & Staging Layer (COIN-102)
* **Why `sources.yml`:** Declaring `coinflow_curated` tables as dbt sources tracks data lineage from Silver to Gold and enables source freshness checks.
* **Why Staging Models (`stg_*`) Materialize as Views:**
  * Staging models (`stg_coins_markets`, `stg_coin_price_history`, `stg_coin_categories`) rename fields, cast types safely (`try_cast`, `double`, `bigint`), and handle Athena/Trino SQL rules (such as quoting reserved keywords like `"timestamp"`).
  * Materializing staging as `view` costs **$0 in S3 storage** and executes on-the-fly when downstream tables build.

### 3. Phase 2 Errors, Environment Gotchas & Fixes
* **Windows AppLocker Blocking `pip.exe` & `dbt.exe`:**
  * *Cause:* Windows Application Control blocked standalone `.exe` shims inside `coinflow_env\Scripts\`.
  * *Fix:* Invoked both tools as Python modules (`python -m pip install dbt-core dbt-athena-community` and `function dbt { python -m dbt.cli.main @args }`).
* **Trino/Athena SQL Dialect Differences:**
  * *Fix:* Used double quotes (`"timestamp"`) instead of MySQL/Hive backticks for reserved words, `double` instead of `float64`, and `try_cast(... as date)` for safe date parsing.
* **Repository Hygiene (`.gitignore`):**
  * Excluded `.terraform/`, `*.tfstate`, `coinflow_env/`, `lambda/build*/`, `payload.json`, `out.json`, `profiles.yml`, and `coinflow_dbt/target/` so secrets, Terraform state, and large binaries are never committed to Git.

---

## Useful CLI Commands Reference

```powershell
# --- Python & Packaging ---
python -m pip install boto3 pyarrow dbt-core dbt-athena-community
python -c "import ast; ast.parse(open('lambda/coin_history.py', encoding='utf-8').read()); print('syntax OK')"

# --- AWS Lambda & Glue ---
aws lambda invoke --function-name coin_history_ingest --cli-read-timeout 900 out.json
aws logs tail /aws/lambda/coin_history_ingest --since 15m
aws glue start-crawler --name coinflow-curated-crawler
aws glue get-tables --database-name coinflow_analytics --query "TableList[].{Name:Name, Type:TableType}" --output table

# --- dbt-athena (with Windows AppLocker workaround) ---
function dbt { python -m dbt.cli.main @args }
dbt debug
dbt run --select staging
dbt show --select stg_coins_markets --limit 5
