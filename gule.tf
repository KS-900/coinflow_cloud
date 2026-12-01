# 1. Glue Catalog Database
resource "aws_glue_catalog_database" "coinflow_db" {
  name = "coinflow_curated"
}

# 2. IAM Role for Glue Crawler
resource "aws_iam_role" "glue_crawler_role" {
  name = "coinflow-glue-crawler-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "glue.amazonaws.com" }
        Action    = "sts:AssumeRole"
      }
    ]
  })
}

# Attach AWS managed Glue service policy
resource "aws_iam_role_policy_attachment" "glue_service_policy" {
  role       = aws_iam_role.glue_crawler_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSGlueServiceRole"
}

# Allow Glue Crawler to read your curated S3 prefix
resource "aws_iam_role_policy" "glue_s3_read" {
  name = "coinflow-glue-s3-read"
  role = aws_iam_role.glue_crawler_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = "arn:aws:s3:::aws-coinflow-s3-bucket"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "arn:aws:s3:::aws-coinflow-s3-bucket/curated/*"
      }
    ]
  })
}

# 3. Glue Crawler over curated/
resource "aws_glue_crawler" "curated_crawler" {
  name          = "coinflow-curated-crawler"
  database_name = aws_glue_catalog_database.coinflow_db.name
  role          = aws_iam_role.glue_crawler_role.arn

  s3_target {
    path = "s3://aws-coinflow-s3-bucket/curated/"
  }

  # Optional: run automatically every day after your curated Lambdas finish
  schedule = "cron(30 2 * * ? *)"

  schema_change_policy {
    delete_behavior = "LOG"
    update_behavior = "UPDATE_IN_DATABASE"
  }
}
