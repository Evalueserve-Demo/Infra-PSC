# =========================================================
# 590 - PRIVATE API GATEWAY
# PSC Backend API for Next.js Frontend
# =========================================================

locals {
  backend_gateway_name = "${var.project_name}-${var.environment}-backend-gateway"

  # Reuse an existing execute-api VPC endpoint when supplied.
  # Otherwise, create a new endpoint.

  create_execute_api_endpoint = var.existing_execute_api_vpc_endpoint_id == null

  execute_api_vpc_endpoint_id = local.create_execute_api_endpoint ? aws_vpc_endpoint.execute_api[0].id : var.existing_execute_api_vpc_endpoint_id

  # API Gateway resource policy

  backend_api_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid       = "DenyOutsideVpcEndpoint"
        Effect    = "Deny"
        Principal = "*"
        Action    = "execute-api:Invoke"
        Resource  = "execute-api:/*"

        Condition = {
          StringNotEquals = {
            "aws:sourceVpce" = local.execute_api_vpc_endpoint_id
          }
        }
      },
      {
        Sid       = "AllowInvoke"
        Effect    = "Allow"
        Principal = "*"
        Action    = "execute-api:Invoke"
        Resource  = "execute-api:/*"
      }
    ]
  })
}

# =========================================================
# 1. EXECUTE-API VPC ENDPOINT
# =========================================================

resource "aws_vpc_endpoint" "execute_api" {
  count = local.create_execute_api_endpoint ? 1 : 0

  vpc_id              = var.existing_vpc_id
  service_name        = "com.amazonaws.${var.region}.execute-api"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true

  subnet_ids = var.existing_subnet_ids

  security_group_ids = [
    aws_security_group.vpc_endpoints.id
  ]

  tags = {
    Name = "${var.project_name}-execute-api-vpce-${var.environment}"
  }
}

# =========================================================
# 2. PRIVATE REST API GATEWAY
# =========================================================

resource "aws_api_gateway_rest_api" "backend" {
  name        = local.backend_gateway_name
  description = "PSC backend API for Next.js frontend"

  endpoint_configuration {
    types = ["PRIVATE"]

    vpc_endpoint_ids = [
      local.execute_api_vpc_endpoint_id
    ]
  }

  policy = local.backend_api_policy

  tags = {
    Name = local.backend_gateway_name
  }
}

# =========================================================
# 3. /cases RESOURCE
# =========================================================

resource "aws_api_gateway_resource" "cases" {
  rest_api_id = aws_api_gateway_rest_api.backend.id
  parent_id   = aws_api_gateway_rest_api.backend.root_resource_id
  path_part   = "cases"
}

# =========================================================
# 4. /cases/{id} RESOURCE
# =========================================================

resource "aws_api_gateway_resource" "case_details" {
  rest_api_id = aws_api_gateway_rest_api.backend.id
  parent_id   = aws_api_gateway_resource.cases.id
  path_part   = "{id}"
}

# =========================================================
# 5. GET /cases METHOD
# =========================================================

resource "aws_api_gateway_method" "get_cases" {
  rest_api_id      = aws_api_gateway_rest_api.backend.id
  resource_id      = aws_api_gateway_resource.cases.id
  http_method      = "GET"
  authorization    = "AWS_IAM"
  api_key_required = false
}

# =========================================================
# 6. GET /cases/{id} METHOD
# =========================================================

resource "aws_api_gateway_method" "get_case_details" {
  rest_api_id      = aws_api_gateway_rest_api.backend.id
  resource_id      = aws_api_gateway_resource.case_details.id
  http_method      = "GET"
  authorization    = "AWS_IAM"
  api_key_required = false
}

# =========================================================
# 7. GET /cases LAMBDA INTEGRATION
# =========================================================

resource "aws_api_gateway_integration" "get_cases" {
  rest_api_id = aws_api_gateway_rest_api.backend.id
  resource_id = aws_api_gateway_resource.cases.id
  http_method = aws_api_gateway_method.get_cases.http_method

  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.backend_api.invoke_arn
}

# =========================================================
# 8. GET /cases/{id} LAMBDA INTEGRATION
# =========================================================

resource "aws_api_gateway_integration" "get_case_details" {
  rest_api_id = aws_api_gateway_rest_api.backend.id
  resource_id = aws_api_gateway_resource.case_details.id
  http_method = aws_api_gateway_method.get_case_details.http_method

  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.backend_api.invoke_arn
}

# =========================================================
# 9. API GATEWAY LAMBDA INVOCATION PERMISSIONS
# =========================================================

resource "aws_lambda_permission" "backend_api_gateway" {
  statement_id  = "AllowPSCAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.backend_api.function_name
  principal     = "apigateway.amazonaws.com"

  source_arn = "${aws_api_gateway_rest_api.backend.execution_arn}/${var.environment}/GET/cases"
}

resource "aws_lambda_permission" "backend_api_gateway_details" {
  statement_id  = "AllowPSCAPIGatewayDetailsInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.backend_api.function_name
  principal     = "apigateway.amazonaws.com"

  source_arn = "${aws_api_gateway_rest_api.backend.execution_arn}/${var.environment}/GET/cases/*"
}

# =========================================================
# 10. API DEPLOYMENT
# =========================================================

resource "aws_api_gateway_deployment" "backend" {
  rest_api_id = aws_api_gateway_rest_api.backend.id

  # Redeploy when API configuration changes.
  # Hash selected configuration attributes instead of
  # entire provider-managed resource objects.

  triggers = {
    redeployment = sha1(jsonencode({
      policy = local.backend_api_policy

      routes = [
        aws_api_gateway_resource.cases.path_part,
        aws_api_gateway_resource.case_details.path_part
      ]

      methods = [
        {
          http_method      = aws_api_gateway_method.get_cases.http_method
          authorization    = aws_api_gateway_method.get_cases.authorization
          api_key_required = aws_api_gateway_method.get_cases.api_key_required
        },
        {
          http_method      = aws_api_gateway_method.get_case_details.http_method
          authorization    = aws_api_gateway_method.get_case_details.authorization
          api_key_required = aws_api_gateway_method.get_case_details.api_key_required
        }
      ]

      integrations = [
        {
          type   = aws_api_gateway_integration.get_cases.type
          method = aws_api_gateway_integration.get_cases.integration_http_method
          uri    = aws_api_gateway_integration.get_cases.uri
        },
        {
          type   = aws_api_gateway_integration.get_case_details.type
          method = aws_api_gateway_integration.get_case_details.integration_http_method
          uri    = aws_api_gateway_integration.get_case_details.uri
        }
      ]
    }))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_api_gateway_integration.get_cases,
    aws_api_gateway_integration.get_case_details,
    aws_lambda_permission.backend_api_gateway,
    aws_lambda_permission.backend_api_gateway_details
  ]
}

# =========================================================
# 11. API STAGE
# =========================================================

resource "aws_api_gateway_stage" "backend" {
  deployment_id = aws_api_gateway_deployment.backend.id
  rest_api_id   = aws_api_gateway_rest_api.backend.id
  stage_name    = var.environment

  tags = {
    Name = "${local.backend_gateway_name}-stage"
  }
}

# =========================================================
# 12. OUTPUTS
# =========================================================

output "backend_api_gateway_id" {
  description = "PSC private REST API Gateway ID"
  value       = aws_api_gateway_rest_api.backend.id
}

output "backend_api_gateway_execution_arn" {
  description = "API Gateway execution ARN for ECS task IAM policy"
  value       = aws_api_gateway_rest_api.backend.execution_arn
}

output "backend_api_gateway_url" {
  description = "PSC backend API base URL (reachable through the private VPC endpoint)"
  value       = aws_api_gateway_stage.backend.invoke_url
}

output "backend_api_cases_url" {
  description = "PSC cases API endpoint (reachable through the private VPC endpoint)"
  value       = "${aws_api_gateway_stage.backend.invoke_url}/cases"
}

output "execute_api_vpc_endpoint_id" {
  description = "execute-api VPC endpoint the private API accepts traffic from"
  value       = local.execute_api_vpc_endpoint_id
}


resource "aws_api_gateway_deployment" "backend" {
  rest_api_id = aws_api_gateway_rest_api.backend.id

  # Redeploy when API configuration changes.
  # Hash selected configuration attributes instead of
  # entire provider-managed resource objects.

  triggers = {
    redeployment = sha1(jsonencode({
      policy = local.backend_api_policy

      routes = [
        aws_api_gateway_resource.cases.path_part,
        aws_api_gateway_resource.case_details.path_part,
        aws_api_gateway_resource.api.path_part,
        aws_api_gateway_resource.api_latest.path_part,
        aws_api_gateway_resource.api_summary.path_part
      ]

      methods = [
        {
          http_method      = aws_api_gateway_method.get_cases.http_method
          authorization    = aws_api_gateway_method.get_cases.authorization
          api_key_required = aws_api_gateway_method.get_cases.api_key_required
        },
        {
          http_method      = aws_api_gateway_method.get_case_details.http_method
          authorization    = aws_api_gateway_method.get_case_details.authorization
          api_key_required = aws_api_gateway_method.get_case_details.api_key_required
        },
        {
          http_method      = aws_api_gateway_method.get_api_latest.http_method
          authorization    = aws_api_gateway_method.get_api_latest.authorization
          api_key_required = aws_api_gateway_method.get_api_latest.api_key_required
        },
        {
          http_method      = aws_api_gateway_method.get_api_summary.http_method
          authorization    = aws_api_gateway_method.get_api_summary.authorization
          api_key_required = aws_api_gateway_method.get_api_summary.api_key_required
        }
      ]

      integrations = [
        {
          type   = aws_api_gateway_integration.get_cases.type
          method = aws_api_gateway_integration.get_cases.integration_http_method
          uri    = aws_api_gateway_integration.get_cases.uri
        },
        {
          type   = aws_api_gateway_integration.get_case_details.type
          method = aws_api_gateway_integration.get_case_details.integration_http_method
          uri    = aws_api_gateway_integration.get_case_details.uri
        },
        {
          type   = aws_api_gateway_integration.get_api_latest.type
          method = aws_api_gateway_integration.get_api_latest.integration_http_method
          uri    = aws_api_gateway_integration.get_api_latest.uri
        },
        {
          type   = aws_api_gateway_integration.get_api_summary.type
          method = aws_api_gateway_integration.get_api_summary.integration_http_method
          uri    = aws_api_gateway_integration.get_api_summary.uri
        }
      ]
    }))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_api_gateway_integration.get_cases,
    aws_api_gateway_integration.get_case_details,
    aws_api_gateway_integration.get_api_latest,
    aws_api_gateway_integration.get_api_summary,
    aws_lambda_permission.backend_api_gateway,
    aws_lambda_permission.backend_api_gateway_details,
    aws_lambda_permission.backend_api_gateway_latest,
    aws_lambda_permission.backend_api_gateway_summary
  ]
}