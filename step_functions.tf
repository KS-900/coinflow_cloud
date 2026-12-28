# ------------------------------------------------------------------------------
# 1. IAM Role for AWS Step Functions State Machine
# ------------------------------------------------------------------------------
resource "aws_iam_role" "sfn_role" {
  name = "coinflow-sfn-orchestrator-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "states.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "sfn_execution_policy" {
  name = "coinflow-sfn-execution-policy"
  role = aws_iam_role.sfn_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "InvokeCoinFlowPipelineLambdas"
        Effect = "Allow"
        Action = ["lambda:InvokeFunction"]
        Resource = [
          "arn:aws:lambda:af-south-1:852009799643:function:coin_categories_ingest*",
          "arn:aws:lambda:af-south-1:852009799643:function:coin_markets_ingest*",
          "arn:aws:lambda:af-south-1:852009799643:function:coin_history_ingest*",
          "arn:aws:lambda:af-south-1:852009799643:function:curated_coin_categories_ingest*",
          "arn:aws:lambda:af-south-1:852009799643:function:curated_coin_markets_ingest*",
          "arn:aws:lambda:af-south-1:852009799643:function:curated_coin_price_ingest*",
          aws_lambda_function.dbt_runner.arn
        ]
      },
      {
        Sid    = "ManageGlueCrawler"
        Effect = "Allow"
        Action = [
          "glue:StartCrawler",
          "glue:GetCrawler"
        ]
        Resource = "*"
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# 2. Step Functions State Machine:
#    Sequential Raw Ingest (2 History Batches) -> Parallel Curated Ingest ->
#    Glue Crawler + Wait -> dbt Runner (run & test)
# ------------------------------------------------------------------------------
resource "aws_sfn_state_machine" "coinflow_pipeline" {
  name     = "coinflow-daily-pipeline"
  role_arn = aws_iam_role.sfn_role.arn

  definition = jsonencode({
    Comment = "CoinFlow Daily ELT Pipeline: Sequential Raw Ingest -> Curated Ingest -> Glue Crawler -> dbt Athena"
    StartAt = "IngestCoinCategories"
    States = {
      IngestCoinCategories = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = "coin_categories_ingest"
          "Payload.$"  = "$"
        }
        Retry = [{
          ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
          IntervalSeconds = 10
          MaxAttempts     = 3
          BackoffRate     = 2.0
        }]
        Next = "IngestCoinMarkets"
      }

      IngestCoinMarkets = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = "coin_markets_ingest"
          Payload      = {}
        }
        Retry = [{
          ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
          IntervalSeconds = 10
          MaxAttempts     = 3
          BackoffRate     = 2.0
        }]
        Next = "IngestCoinHistoryBatch1"
      }

      IngestCoinHistoryBatch1 = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = "coin_history_ingest"
          Payload = {
            coin_ids = [
              "bitcoin", "ethereum", "tether", "binancecoin", "usd-coin", "ripple", "solana", "tron",
              "figure-heloc", "hyperliquid", "dogecoin", "usds", "leo-token", "rain", "zcash", "stellar",
              "canton-network", "cardano", "monero", "chainlink", "the-open-network", "usd1-wlfi", "dai",
              "bitcoin-cash", "memecore", "hedera-hashgraph", "litecoin", "sui", "avalanche-2", "paypal-usd",
              "shiba-inu", "crypto-com-chain", "tether-gold", "blackrock-usd-institutional-digital-liquidity-fund",
              "ondo-us-dollar-yield", "bittensor", "pax-gold", "ondo-finance", "mantle", "world-liberty-financial",
              "ripple-usd", "polkadot", "aster-2"
            ]
          }
        }
        Retry = [{
          ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
          IntervalSeconds = 30
          MaxAttempts     = 3
          BackoffRate     = 1.5
        }]
        Next = "IngestCoinHistoryBatch2"
      }

      IngestCoinHistoryBatch2 = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = "coin_history_ingest"
          Payload = {
            coin_ids = [
              "htx-dao", "uniswap", "okb", "pi-network", "usdd", "sky", "bfusd", "internet-computer",
              "bitget-token", "audiera", "pepe", "morpho", "ethereum-classic", "dexe", "usdtb", "eutbl",
              "quant-network", "blockchain-capital", "aave", "cosmos", "siren-2", "kaspa",
              "janus-henderson-anemoy-treasury-fund", "kucoin-shares", "render-token", "algorand",
              "nexo", "ethena", "stable-2", "venice-token", "just", "bianrensheng", "gatechain-token",
              "beldex", "filecoin", "gho", "injective-protocol", "usual-usd", "aptos", "pump-fun",
              "ylds", "hash-2", "midnight-3"
            ]
          }
        }
        Retry = [{
          ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
          IntervalSeconds = 30
          MaxAttempts     = 3
          BackoffRate     = 1.5
        }]
        Next = "ParallelCuratedIngest"
      }

      ParallelCuratedIngest = {
        Type = "Parallel"
        Branches = [
          {
            StartAt = "IngestCuratedCoinCategories"
            States = {
              IngestCuratedCoinCategories = {
                Type     = "Task"
                Resource = "arn:aws:states:::lambda:invoke"
                Parameters = {
                  FunctionName = "curated_coin_categories_ingest"
                  Payload      = {}
                }
                Retry = [{
                  ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
                  IntervalSeconds = 5
                  MaxAttempts     = 3
                  BackoffRate     = 2.0
                }]
                End = true
              }
            }
          },
          {
            StartAt = "IngestCuratedCoinMarkets"
            States = {
              IngestCuratedCoinMarkets = {
                Type     = "Task"
                Resource = "arn:aws:states:::lambda:invoke"
                Parameters = {
                  FunctionName = "curated_coin_markets_ingest"
                  Payload      = {}
                }
                Retry = [{
                  ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
                  IntervalSeconds = 5
                  MaxAttempts     = 3
                  BackoffRate     = 2.0
                }]
                End = true
              }
            }
          },
          {
            StartAt = "IngestCuratedCoinPrice"
            States = {
              IngestCuratedCoinPrice = {
                Type     = "Task"
                Resource = "arn:aws:states:::lambda:invoke"
                Parameters = {
                  FunctionName = "curated_coin_price_ingest"
                  Payload      = {}
                }
                Retry = [{
                  ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException", "RuntimeError"]
                  IntervalSeconds = 5
                  MaxAttempts     = 3
                  BackoffRate     = 2.0
                }]
                End = true
              }
            }
          }
        ]
        Next = "StartGlueCrawler"
      }

      StartGlueCrawler = {
        Type     = "Task"
        Resource = "arn:aws:states:::aws-sdk:glue:startCrawler"
        Parameters = {
          Name = "coinflow-curated-crawler"
        }
        Catch = [{
          ErrorEquals = ["Glue.CrawlerRunningException"]
          Next        = "WaitForCrawler"
        }]
        Next = "WaitForCrawler"
      }

      WaitForCrawler = {
        Type    = "Wait"
        Seconds = 30
        Next    = "CheckCrawlerStatus"
      }

      CheckCrawlerStatus = {
        Type     = "Task"
        Resource = "arn:aws:states:::aws-sdk:glue:getCrawler"
        Parameters = {
          Name = "coinflow-curated-crawler"
        }
        Next = "IsCrawlerReady"
      }

      IsCrawlerReady = {
        Type = "Choice"
        Choices = [{
          Variable     = "$.Crawler.State"
          StringEquals = "READY"
          Next         = "RunDbtTransformations"
        }]
        Default = "WaitForCrawler"
      }

      RunDbtTransformations = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.dbt_runner.arn
          Payload = {
            commands = ["run", "test"]
          }
        }
        Retry = [{
          ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "RuntimeError"]
          IntervalSeconds = 10
          MaxAttempts     = 2
          BackoffRate     = 2.0
        }]
        End = true
      }
    }
  })
}
# ------------------------------------------------------------------------------
# 3. EventBridge Scheduler: Daily Trigger (04:00 SAST / Africa/Johannesburg)
# ------------------------------------------------------------------------------
resource "aws_iam_role" "scheduler_sfn_role" {
  name = "coinflow-scheduler-sfn-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "scheduler_sfn_policy" {
  name = "coinflow-scheduler-start-sfn"
  role = aws_iam_role.scheduler_sfn_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["states:StartExecution"]
      Resource = [aws_sfn_state_machine.coinflow_pipeline.arn]
    }]
  })
}

resource "aws_scheduler_schedule" "daily_coinflow_trigger" {
  name       = "coinflow-daily-elt-schedule"
  group_name = "default"

  flexible_time_window {
    mode = "OFF"
  }

  # Runs daily at 04:00 SAST (Africa/Johannesburg)
  schedule_expression          = "cron(0 4 * * ? *)"
  schedule_expression_timezone = "Africa/Johannesburg"

  target {
    arn      = aws_sfn_state_machine.coinflow_pipeline.arn
    role_arn = aws_iam_role.scheduler_sfn_role.arn
    input    = jsonencode({ trigger = "scheduled_daily" })
  }
}

