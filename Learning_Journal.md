# CoinFlow Cloud — Data Engineering Learning Journal

**Last Updated:** December 29, 2026  
**AWS Region:** `af-south-1` (Cape Town)  
**Status:** End-to-End Production Pipeline Live & Automated (`SUCCEEDED`)

---

## 1. Architecture Overview

`coinflow_cloud` is a serverless, event-driven ELT data pipeline built on AWS and managed with Terraform:

1. **Orchestration & Scheduling**
   - **EventBridge Scheduler (`coinflow-daily-elt-schedule`):** Enabled daily trigger at **04:00 SAST (`Africa/Johannesburg`)**.
   - **AWS Step Functions (`coinflow-daily-pipeline`):** Coordinates sequential and parallel stages with retry policies and failure halting.
2. **Bronze Layer — Raw Ingestion (JSON in S3)**
   - **Lambdas:** `coin_categories_ingest`, `coin_markets_ingest`, and `coin_history_ingest` (executed in two sequential batches to respect CoinGecko API rate limits).
   - **Storage:** Partitioned raw JSON payloads landed in Amazon S3.
3. **Silver Layer — Curated Parquet Transformation**
   - **Parallel Lambdas:** `curated_coin_categories_ingest`, `curated_coin_markets_ingest`, and `curated_coin_price_ingest` run concurrently inside a Step Functions `Parallel` state (`ParallelCuratedIngest`).
   - **Runtime Dependencies:** Powered by the AWS-managed `AWSSDKPandas-Python312:15` Lambda Layer (`pyarrow`, `pandas`, `awswrangler`) with `512 MB` memory.
4. **Metadata Catalog**
   - **AWS Glue Crawler:** Automatically discovers schema and partitions from curated Parquet prefixes and updates the AWS Glue Data Catalog (`coinflow_curated`).
5. **Gold Layer — Analytics Engineering (`dbt-core` + Athena Iceberg)**
   - **Containerized Lambda (`coinflow-dbt-runner`):** Runs `dbt-core==1.12.8` and `dbt-athena-community==1.11.3` from an Amazon ECR image (`linux/amd64`, `1024 MB` memory).
   - **Models & Data Quality:** Builds staging views, incremental Apache Iceberg intermediate models (`int_coin_daily_metrics`), and Gold star-schema marts (`dim_coins`, `fct_daily_coin_performance`, `fct_market_summary`) in `coinflow_analytics`, followed by 13 automated `dbt test` checks.

---

## 2. Production Debugging & Root-Cause Log

### Issue 1: `Runtime.ImportModuleError: No module named 'curated_coin_price'`
- **Symptom:** `curated_coin_price_ingest` failed immediately on invocation inside Step Functions.
- **Root Cause:** Terraform's `data "archive_file"` zipped `${path.module}/curated_coin_price/build`, which did not contain `curated_coin_price.py` from `lambda/`. Additionally, the IAM policy for `curated_coin_price` restricted `s3:GetObject` and `s3:PutObject` to a narrow sub-prefix (`/raw/curated_coin_price/*`) rather than reading `raw/*` and writing `curated/*`.
- **Resolution:**
  - Copied `lambda/curated_coin_*.py` into each function's respective `build/` folder before packaging.
  - Updated IAM policies across all three curated Lambdas to allow `s3:GetObject` and `s3:PutObject` across `${aws_s3_bucket.raw.arn}/*` and `s3:ListBucket` on `${aws_s3_bucket.raw.arn}`.

### Issue 2: `Runtime.ImportModuleError: No module named 'pyarrow'`
- **Symptom:** `curated_coin_markets_ingest` and `curated_coin_price_ingest` failed during module import after zipping the scripts.
- **Root Cause:** Packaging `pyarrow` and `pandas` on Windows produces incompatible binaries and exceeds standard zip deployment limits.
- **Resolution:**
  - Attached the official AWS SDK for pandas managed layer (`arn:aws:lambda:af-south-1:336392948345:layer:AWSSDKPandas-Python312:15`) to all three curated Lambdas and increased `memory_size` from `256 MB` to `512 MB`.
  - **IAM Gotcha Learned:** Calling `lambda:ListLayerVersions` against AWS's public layer account (`336392948345`) returns `403 AccessDeniedException` because public layer policies only grant `lambda:GetLayerVersion` on explicit versioned ARNs. Hardcoding the full versioned ARN (`...:15`) directly in Terraform's `layers` list resolves this cleanly.

### Issue 3: `dbt run` Failure — `MERGE_TARGET_ROW_MULTIPLE_MATCHES`
- **Symptom:** `coinflow-dbt-runner` passed 6 of 9 models (`stg_*`, `int_coin_categories_unnested`, `int_coins_enriched`, `dim_coins`) but failed on `int_coin_daily_metrics` with:
  `MERGE_TARGET_ROW_MULTIPLE_MATCHES: One MERGE target table row matched more than one source row`.
- **Root Cause:** `int_coin_daily_metrics` uses an Iceberg `merge` strategy on `unique_key=['coin_id', 'date_stamp']`. While `history_info` properly grouped price points by `(coin_id, date_stamp)`, its `left join` to `market_info` (`stg_coins_markets`) was ungrouped. Because `stg_coins_markets` contains multiple daily snapshots (`dt`) per `coin_id`, the join duplicated rows per `(coin_id, date_stamp)`.
- **Resolution:**
  - Deduplicated `market_info` in `models/intermediate/int_coin_daily_metrics.sql` using `group by coin_id` with `arbitrary(coin_name) as name_of_coin`, guaranteeing a strict 1-to-1 join.
  - Rebuilt the Docker image with `--no-cache --platform linux/amd64 --provenance=false`, pushed `:latest` to Amazon ECR, and ran `aws lambda update-function-code` so Lambda pulled the updated container digest without needing a Terraform state change.

### Issue 4: Running `dbt-core` Inside AWS Lambda's Read-Only `/var/task`
- **Pattern Applied in `dbt_runner.py`:**
  - Replaced POSIX `multiprocessing.Lock` / `RLock` with `threading` equivalents because AWS Lambda lacks `/dev/shm`.
  - Copied `/var/task/coinflow_cloud_dbt` to `/tmp/coinflow_cloud_dbt` (ignoring local `target/`, `logs/`, and `*.msgpack` artifacts) and ran `dbt` with `--threads 1 --single-threaded`.

---

## 3. Key Takeaways & Best Practices

- **Iceberg `MERGE` Hygiene:** Always verify that every CTE joined into an incremental Iceberg model preserves the exact grain of `unique_key` before the final `SELECT`.
- **Managed Layers Over Cross-Platform Wheels:** When developing on Windows for Python Lambdas in `af-south-1`, use AWS-managed `AWSSDKPandas` layers with explicit versioned ARNs instead of bundling `pyarrow`/`pandas` locally.
- **Containerized `dbt` on Lambda:** Container images (`package_type = "Image"`) cleanly isolate `dbt-core` and `dbt-athena-community` dependencies; remember `--provenance=false` when building with Docker Buildx so AWS Lambda accepts the image manifest.
- **End-to-End Observability:** Combining Step Functions `get-execution-history` (to pinpoint the failing state) with CloudWatch `filter-log-events` (to inspect exact SQL/Python stack traces) isolates failures across serverless boundaries in minutes.

---

## 4. Next Roadmap Milestones

- [ ] **BI & Visualization:** Connect Power BI, Amazon QuickSight, or a Streamlit app to Athena `coinflow_analytics` marts.
- [ ] **Proactive Alerting:** Add an Amazon SNS topic and Step Functions `Catch` block to send email/Slack notifications on pipeline failure.
- [ ] **CI/CD Automation:** Configure GitHub Actions to run `dbt parse` / SQL linting, build & push the `coinflow-dbt-runner` ECR image, and apply Terraform changes on push to `main`.
