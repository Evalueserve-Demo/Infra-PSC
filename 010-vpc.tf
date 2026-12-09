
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

