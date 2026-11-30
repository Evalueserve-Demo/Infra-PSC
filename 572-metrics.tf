# =========================================================
# METRICS AGGREGATION LAMBDA
# Project: Boeing Helpdesk Payment Status Check
# =========================================================

locals {
  metrics_aggregation_name   = "${var.project_name}-${var.environment}-metrics"
  metrics_aggregation_prefix = "metrics"
}

# ---------------------------------------------------------
# 1. DEPLOYMENT ARCHIVE
# ---------------------------------------------------------

data "archive_file" "metrics_aggregation" {
  type        = "zip"
  source_dir  = "${path.module}/build/metrics_aggregation"
  output_path = "${path.module}/build/metrics_aggregation.zip"
}

# ---------------------------------------------------------
# 2. CLOUDWATCH LOG GROUP
# ---------------------------------------------------------

resource "aws_cloudwatch_log_group" "metrics_aggregation" {
  name              = "/aws/lambda/${local.metrics_aggregation_name}"
  retention_in_days = 30

  tags = {
    Name = "${local.metrics_aggregation_name}-logs"
  }
}

# ---------------------------------------------------------
# 3. IAM EXECUTION ROLE - BOEING REQUIREMENTS
# ---------------------------------------------------------

resource "aws_iam_role" "metrics_aggregation" {
  name = "${local.metrics_aggregation_name}-role"

  path = "/tenant_iac_bound/"

  permissions_boundary = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:policy/TenantIaCDeployerBoundaryPolicy"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "lambda.amazonaws.com"
        }

        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Name = "${local.metrics_aggregation_name}-role"
  }
}

# ---------------------------------------------------------
# 4. AWS MANAGED LAMBDA BASELINE POLICY
# ---------------------------------------------------------

resource "aws_iam_role_policy_attachment" "metrics_aggregation_baseline" {
  role       = aws_iam_role.metrics_aggregation.name
  policy_arn = local.lambda_baseline_policy_arn
}

# ---------------------------------------------------------
# 5. APPLICATION IAM PERMISSIONS
# ---------------------------------------------------------

resource "aws_iam_role_policy" "metrics_aggregation_s3" {
  name = "${local.metrics_aggregation_name}-s3-policy"
  role = aws_iam_role.metrics_aggregation.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "UseAttachmentsKmsKey"
        Effect = "Allow"

        Action = [
          "kms:Decrypt",
          "kms:GenerateDataKey"
        ]

        Resource = aws_kms_key.psc.arn
      },
      {
        Sid    = "ReadAgentOutput"
        Effect = "Allow"

        Action = [
          "s3:GetObject"
        ]

        Resource = "${aws_s3_bucket.attachments.arn}/${local.sqs2_export_prefix}/*"
      },
      {
        Sid    = "ReadWriteDeleteMetrics"
        Effect = "Allow"

        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]

        Resource = "${aws_s3_bucket.attachments.arn}/${local.metrics_aggregation_prefix}/*"
      },
      {
        Sid    = "ListMetricsDailyFiles"
        Effect = "Allow"

        Action = [
          "s3:ListBucket"
        ]

        Resource = aws_s3_bucket.attachments.arn

        Condition = {
          StringLike = {
            "s3:prefix" = [
              "${local.metrics_aggregation_prefix}/daily/*"
            ]
          }
        }
      }
    ]
  })
}

# ---------------------------------------------------------
# 6. METRICS AGGREGATION LAMBDA
# ---------------------------------------------------------

resource "aws_lambda_function" "metrics_aggregation" {
  function_name = local.metrics_aggregation_name
  description   = "Aggregates payment processing metrics from S3 JSON output"

  role          = aws_iam_role.metrics_aggregation.arn
  runtime       = "python3.12"
  handler       = "lambda_function.lambda_handler"
  architectures = ["x86_64"]

  filename         = data.archive_file.metrics_aggregation.output_path
  source_code_hash = data.archive_file.metrics_aggregation.output_base64sha256

  timeout     = 30
  memory_size = 256

  reserved_concurrent_executions = 1

  # Boeing existing VPC subnet pattern

  vpc_config {
    subnet_ids = var.existing_subnet_ids

    security_group_ids = [
      aws_security_group.lambda.id
    ]
  }

  environment {
    variables = {
      BUCKET     = aws_s3_bucket.attachments.bucket
      OUT_PREFIX = local.metrics_aggregation_prefix
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.metrics_aggregation,
    aws_iam_role_policy_attachment.metrics_aggregation_baseline,
    aws_iam_role_policy.metrics_aggregation_s3
  ]

  tags = {
    Name = local.metrics_aggregation_name
  }
}

# ---------------------------------------------------------
# 7. ALLOW S3 TO INVOKE METRICS LAMBDA
# ---------------------------------------------------------

resource "aws_lambda_permission" "metrics_s3_trigger" {
  statement_id  = "AllowS3Invoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.metrics_aggregation.function_name
  principal     = "s3.amazonaws.com"

  source_arn     = aws_s3_bucket.attachments.arn
  source_account = data.aws_caller_identity.current.account_id
}

# ---------------------------------------------------------
# 8. S3 EVENT NOTIFICATION
# ---------------------------------------------------------

resource "aws_s3_bucket_notification" "metrics_trigger" {
  bucket = aws_s3_bucket.attachments.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.metrics_aggregation.arn

    events = [
      "s3:ObjectCreated:*"
    ]

    filter_prefix = "${local.sqs2_export_prefix}/"
    filter_suffix = ".json"
  }

  depends_on = [
    aws_lambda_permission.metrics_s3_trigger
  ]
}

# ---------------------------------------------------------
# 9. OUTPUTS
# ---------------------------------------------------------

output "metrics_aggregation_lambda_arn" {
  description = "Metrics Aggregation Lambda ARN"
  value       = aws_lambda_function.metrics_aggregation.arn
}

output "metrics_aggregation_lambda_name" {
  description = "Metrics Aggregation Lambda name"
  value       = aws_lambda_function.metrics_aggregation.function_name
}

output "metrics_aggregation_s3_path" {
  description = "S3 location for aggregated metrics"
  value       = "s3://${aws_s3_bucket.attachments.bucket}/${local.metrics_aggregation_prefix}/"
}