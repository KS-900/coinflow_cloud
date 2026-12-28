# 1. Amazon ECR Repository for the dbt Runner Image
resource "aws_ecr_repository" "dbt_runner_repo" {
  name                 = "coinflow-dbt-runner"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
}

# 2. IAM Role for dbt Runner Lambda
resource "aws_iam_role" "dbt_lambda_role" {
  name = "coinflow-dbt-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "dbt_lambda_basic" {
  role       = aws_iam_role.dbt_lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "dbt_lambda_athena_glue_s3" {
  name = "coinflow-dbt-athena-glue-s3"
  role = aws_iam_role.dbt_lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "athena:StartQueryExecution",
          "athena:GetQueryExecution",
          "athena:GetQueryResults",
          "athena:StopQueryExecution",
          "athena:GetWorkGroup"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "glue:GetDatabase",
          "glue:GetDatabases",
          "glue:CreateDatabase",
          "glue:GetTable",
          "glue:GetTables",
          "glue:GetTableVersion",        
          "glue:GetTableVersions",       
          "glue:CreateTable",
          "glue:UpdateTable",
          "glue:DeleteTable",
          "glue:DeleteTableVersion",     
          "glue:BatchDeleteTable",       
          "glue:BatchDeleteTableVersion",
          "glue:GetPartition",
          "glue:GetPartitions",
          "glue:BatchGetPartition",      
          "glue:CreatePartition",
          "glue:BatchCreatePartition",   
          "glue:UpdatePartition",
          "glue:DeletePartition",
          "glue:BatchDeletePartition"    
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetBucketLocation",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = [
          "arn:aws:s3:::aws-coinflow-s3-bucket",
          "arn:aws:s3:::aws-coinflow-s3-bucket/*"
        ]
      }
    ]
  })
}

# 3. dbt Runner Lambda Function (Container Image)
resource "aws_lambda_function" "dbt_runner" {
  function_name = "coinflow-dbt-runner"
  role          = aws_iam_role.dbt_lambda_role.arn
  package_type  = "Image"
  image_uri     = "${aws_ecr_repository.dbt_runner_repo.repository_url}:latest"
  timeout       = 300
  memory_size   = 1024
}
