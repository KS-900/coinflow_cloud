# New Things Learnt

## 1. Packaging Linux Dependencies for AWS Lambda (from Windows)
```powershell
mkdir lambda\build_history -Force
pip install requests -t lambda\build_history `
    --platform manylinux2014_x86_64 --python-version 3.12 `
    --only-binary=:all: --implementation cp
copy lambda\coin_history.py lambda\build_history\
```
* **Why:** Creates a deployment folder for Lambda containing Linux-compatible wheels (`requests`, `urllib3`, `certifi`, `idna`, and `charset_normalizer`). Without cross-platform packaging (`--platform manylinux2014_x86_64`), Windows binaries fail on AWS Lambda or Terraform throws an `Archive creation error`.
* **Local vs. Lambda Packages:** Keep heavy libraries like `pyarrow` and `boto3` in a local `requirements-dev.txt` for virtual environment testing (`python -m pip install boto3 pyarrow`). On AWS Lambda, `boto3` is built-in and `pyarrow` should be attached via the official **AWS SDK for pandas (`AWSSDKPandas`) Lambda Layer** instead of zipping Windows binaries.

---

## 2. Syntax Checking & Testing Lambda Functions
### Check for Python Syntax Errors Before Deploying
```powershell
python -c "import ast; ast.parse(open('lambda/coin_history.py', encoding='utf-8').read()); print('syntax OK')"
```

### Test with a Small Payload (2 Coins)
Start by passing two coins in a payload to verify the output structure quickly before running all 100 coins:
```powershell
'{"coin_ids":["bitcoin","ethereum"]}' | Out-File -Encoding ascii payload.json
aws lambda invoke --function-name coin_history_ingest --payload fileb://payload.json out.json
type out.json
```

### Run Full Lambda Invocation & Check Logs
```powershell
# Invoke full run (with extended CLI timeout for ~5 min runs)
aws lambda invoke --function-name coin_history_ingest --cli-read-timeout 900 out.json
type out.json

# View CloudWatch logs without hanging the terminal (avoid --follow)
aws logs tail /aws/lambda/coin_history_ingest --since 15m
```
* **Lesson Learnt:** Using `--follow` with `aws logs tail` streams CloudWatch indefinitely, making the terminal look hung even after Lambda prints `END RequestId` and `REPORT`. Always use `--since` for one-off log checks.

---

## 3. S3 Single-File Upsert Pattern & IAM `AccessDenied` Behavior
* **Consolidating Data (No Duplicates):** Instead of writing a new timestamped file on every run, write to a deterministic key (`latest.json`) using a **read-merge-write (upsert)** pattern keyed by `coin_id`. Each run loads the existing dictionary from S3, updates it with `.update()`, and overwrites `latest.json`—updating existing coins with the newest data while preserving older entries on partial runs.
* **S3 `AccessDenied` vs. `NoSuchKey`:** When calling `s3.get_object()` on a key that does not exist yet, S3 returns `AccessDenied` instead of `NoSuchKey` if the IAM role lacks `s3:ListBucket` permission. Handle both `NoSuchKey` and `AccessDenied` in `ClientError` to start with an empty `{}` on the first run.

---

## 4. Automating Daily Runs with EventBridge Scheduler (Terraform)
* Use `aws_scheduler_schedule` with **staggered `cron(...)` expressions** (e.g., `cron(0 1 * * ? *)`, `cron(15 1 * * ? *)`, `cron(30 1 * * ? *)`) rather than `rate(1 day)` so the three ingestion Lambdas do not fire at the exact same second and trigger CoinGecko `429` rate limits.
* Ensure Terraform resource references in `eventbridge.tf` match the exact resource names declared in `lambda.tf` (use `Select-String -Path *.tf -Pattern 'resource "aws_lambda_function"'` to verify).

---

## 5. Raw (Bronze) JSON to Curated (Silver) Parquet
* **File Structure vs. Table Structure:**
  * **File Format (Parquet):** Controls how bytes are laid out inside a *single* file. Columnar storage + **Snappy compression** groups identical data types together, shrinking file sizes and letting query engines read only selected columns.
  * **Table Format (Hive Partitions vs. Iceberg/Delta):** Controls how *many* files act as one table. Hive-style folders (`dt=YYYY-MM-DD/`) enable partition pruning, while open table formats (like Apache Iceberg) add transaction logs for ACID guarantees and time travel.
* **Explicit Schema (`pyarrow.Schema`):** Never rely on schema inference for production pipelines. Explicitly defining types (`float64`, `int64`, `timestamp("us", tz="UTC")`) prevents columns from drifting between `int` and `float` or breaking when a field is `null`.
* **Separate Curated Scripts per Dataset:** Keep `curated_coin_markets.py`, `curated_coin_price.py`, and `curated_coin_categories.py` separate so each dataset maintains its own schema, memory allocation, and failure isolation.
