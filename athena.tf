# 1. Target Glue Database for dbt models (Gold / Analytics zone)
resource "aws_glue_catalog_database" "coinflow_analytics" {
  name        = "coinflow_analytics"
  description = "Analytics and mart models managed by dbt-athena"
}

# 2. Dedicated Athena Workgroup for dbt transformations
resource "aws_athena_workgroup" "dbt_workgroup" {
  name        = "coinflow-dbt-workgroup"
  description = "Workgroup for dbt-athena transformations"
  state       = "ENABLED"

  configuration {
    enforce_workgroup_configuration    = false
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = 10737418240 # 10 GB safety limit

    result_configuration {
      output_location = "s3://aws-coinflow-s3-bucket/athena-results/dbt/"
    }
  }
}