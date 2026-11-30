# =========================================================
# 640 - FRONTEND TO BACKEND CONNECTIVITY
# Project: Boeing Helpdesk Payment Status Check
# =========================================================

# Lambda VPC Endpoint Security Group

resource "aws_security_group" "frontend_lambda_endpoint" {
  name        = "${local.frontend_name}-lambda-vpce-sg"
  description = "Allow ECS frontend to access Lambda API"
  vpc_id      = var.existing_vpc_id

  tags = {
    Name = "${local.frontend_name}-lambda-vpce-sg"
  }
}

# Allow HTTPS from Frontend ECS Security Group

resource "aws_vpc_security_group_ingress_rule" "frontend_lambda_endpoint_https" {
  security_group_id = aws_security_group.frontend_lambda_endpoint.id

  referenced_security_group_id = aws_security_group.frontend.id

  description = "Allow HTTPS from frontend ECS tasks"
  ip_protocol = "tcp"
  from_port   = 443
  to_port     = 443
}

# Lambda Interface VPC Endpoint

resource "aws_vpc_endpoint" "frontend_lambda" {
  vpc_id              = var.existing_vpc_id
  service_name        = "com.amazonaws.${var.region}.lambda"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true

  subnet_ids = var.existing_subnet_ids

  security_group_ids = [
    aws_security_group.frontend_lambda_endpoint.id
  ]

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid       = "AllowFrontendBackendInvocation"
        Effect    = "Allow"
        Principal = "*"

        Action = [
          "lambda:InvokeFunction"
        ]

        Resource = aws_lambda_function.backend_api.arn

        Condition = {
          ArnEquals = {
            "aws:PrincipalArn" = aws_iam_role.frontend_task.arn
          }
        }
      }
    ]
  })

  tags = {
    Name = "${local.frontend_name}-lambda-vpce"
  }
}

# ECS Task Role - Backend Lambda Invoke Permission

resource "aws_iam_role_policy" "frontend_backend_invoke" {
  name = "${local.frontend_name}-backend-invoke-policy"
  role = aws_iam_role.frontend_task.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "InvokeBackendLambda"
        Effect = "Allow"

        Action = [
          "lambda:InvokeFunction"
        ]

        Resource = aws_lambda_function.backend_api.arn
      }
    ]
  })
}

# Outputs

output "frontend_lambda_vpc_endpoint_id" {
  value = aws_vpc_endpoint.frontend_lambda.id
}

output "frontend_lambda_endpoint_security_group_id" {
  value = aws_security_group.frontend_lambda_endpoint.id
}

output "frontend_backend_lambda_arn" {
  value = aws_lambda_function.backend_api.arn
}