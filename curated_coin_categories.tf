data "archive_file" "curated_coin_categories_zip" {
  type        = "zip"
  source_dir  = "${path.module}/curated_coin_categories/build"
  output_path = "${path.module}/curated_coin_categories/curated_coin_categories_ingest.zip"
}

resource "aws_iam_role" "curated_coin_categories" {
  name               = "curated_coin_categories_ingest-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "curated_coin_categories_perms" {
  statement {
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.raw.arn}/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = ["${aws_s3_bucket.raw.arn}"]
  }
  statement {
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:*:*:*"]
  }
}

resource "aws_iam_role_policy" "curated_coin_categories" {
  name   = "curated_coin_categories_ingest-policy"
  role   = aws_iam_role.curated_coin_categories.id
  policy = data.aws_iam_policy_document.curated_coin_categories_perms.json
}

resource "aws_lambda_function" "curated_coin_categories_ingest" {
  function_name    = "curated_coin_categories_ingest"
  role             = aws_iam_role.curated_coin_categories.arn
  handler          = "curated_coin_categories.lambda_handler"
  runtime          = "python3.12"
  filename         = data.archive_file.curated_coin_categories_zip.output_path
  source_code_hash = data.archive_file.curated_coin_categories_zip.output_base64sha256
  timeout          = 900
  memory_size      = 512
    layers = ["arn:aws:lambda:af-south-1:336392948345:layer:AWSSDKPandas-Python312:15"]

  environment {
    variables = {
      S3_BUCKET = aws_s3_bucket.raw.bucket
    }
  }
}
