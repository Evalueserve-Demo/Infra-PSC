
# =========================================================
# 010 - VPC
# Project: Boeing Helpdesk Payment Status Check
# =========================================================

resource "aws_vpc" "psc" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc-${var.environment}"
  }
}


GENVARARG value
-target=aws_security_group.lambda -target=aws_vpc_security_group_egress_rule.lambda_https -target=aws_vpc_security_group_egress_rule.lambda_postgres -target=aws_security_group.rds_proxy -target=aws_vpc_security_group_ingress_rule.rds_proxy_from_lambda -target=aws_vpc_security_group_ingress_rule.vpce_from_vpc -target=aws_vpc_security_group_egress_rule.rds_proxy_to_aurora -target=aws_security_group.aurora -target=aws_vpc_security_group_ingress_rule.aurora_from_rds_proxy -target=aws_security_group.vpc_endpoints -target=aws_vpc_security_group_ingress_rule.vpce_from_lambda -target=aws_vpc_security_group_ingress_rule.frontend_from_boeing

        GENVARARG: >-
          -target=aws_security_group.frontend_alb
          -target=aws_vpc_security_group_ingress_rule.frontend_alb_ben
          -target=aws_vpc_security_group_egress_rule.frontend_alb_to_ecs
          -target=aws_vpc_security_group_ingress_rule.frontend_ecs_from_alb
          -target=aws_lb.frontend_alb
          -target=aws_lb_target_group.frontend_alb
          -target=aws_lb_listener.frontend_alb_http

        GENVARARG: >-
          -target=aws_vpc_endpoint.kms
          -target=aws_vpc_endpoint.step_functions
          -target=aws_vpc_endpoint.lambda
          -target=aws_kms_key.psc
          -target=aws_kms_alias.psc
          -target=aws_secretsmanager_secret.microsoft_graph
          -target=aws_secretsmanager_secret.psc_app_db
          -target=aws_s3_bucket.attachments
          -target=aws_s3_bucket_public_access_block.attachments
          -target=aws_s3_bucket_ownership_controls.attachments
          -target=aws_s3_bucket_versioning.attachments
          -target=aws_s3_bucket_server_side_encryption_configuration.attachments
          -target=aws_s3_bucket_policy.attachments
          -target=aws_s3_bucket_lifecycle_configuration.attachments