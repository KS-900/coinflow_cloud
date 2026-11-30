# Curated Coin Markets
data "archive_file" "curated_coin_markets_zip" {
  type        = "zip"
  source_dir  = "${path.module}/curated_coin_markets/build"
  output_path = "${path.module}/curated_coin_markets/curated_coin_markets_ingest.zip"
}

resource "aws_iam_role" "curated_coin_markets" {
  name               = "curated_coin_markets_ingest-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "curated_coin_markets_perms" {
  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.raw.arn}/raw/curated_coin_markets/*"]
  }
  statement {
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:*:*:*"]
  }
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.raw.arn}/raw/curated_coin_markets/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = ["${aws_s3_bucket.raw.arn}"]
  }
}

resource "aws_iam_role_policy" "curated_coin_markets" {
  name   = "curated_coin_markets_ingest-policy"
  role   = aws_iam_role.curated_coin_markets.id
  policy = data.aws_iam_policy_document.curated_coin_markets_perms.json
}

resource "aws_lambda_function" "curated_coin_markets_ingest" {
  function_name    = "curated_coin_markets_ingest"
  role             = aws_iam_role.curated_coin_markets.arn
  handler          = "curated_coin_markets.lambda_handler"
  runtime          = "python3.12"
  filename         = data.archive_file.curated_coin_markets_zip.output_path
  source_code_hash = data.archive_file.curated_coin_markets_zip.output_base64sha256
  timeout          = 900
  memory_size      = 256

  environment {
    variables = {
      S3_BUCKET                   = aws_s3_bucket.raw.bucket
    }
  }
}