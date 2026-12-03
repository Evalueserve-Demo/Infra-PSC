variable "load_balancer_subnet_ids" {
  description = "Private subnet IDs for the internal frontend ALB"
  type        = list(string)
  default     = []
}

variable "frontend_alb_allowed_cidrs" {
  description = "Approved Boeing BEN CIDR ranges for frontend access"
  type        = list(string)
  default     = []
}



# Frontend Application Load Balancer

load_balancer_subnet_ids = [
  "subnet-0571631490abe2988",
  "subnet-0e0580f0cc42d8393"
]

frontend_alb_allowed_cidrs = []



# ============================================================
# 650 - User to Frontend Connectivity
# Internal Application Load Balancer
# ============================================================

locals {
  frontend_alb_name = "${var.project_name}-${var.environment}-frontend-alb"
  frontend_tg_name  = "${var.project_name}-${var.environment}-frontend-tg"
}

# ------------------------------------------------------------
# Application Load Balancer Security Group
# ------------------------------------------------------------

resource "aws_security_group" "frontend_alb" {
  name        = local.frontend_alb_name
  description = "Security group for internal frontend ALB"
  vpc_id      = var.existing_vpc_id

  tags = {
    Name = local.frontend_alb_name
  }
}

# ------------------------------------------------------------
# Approved Boeing BEN Network to ALB
# ------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "frontend_alb_ben" {
  for_each = toset(var.frontend_alb_allowed_cidrs)

  security_group_id = aws_security_group.frontend_alb.id

  description = "Allow approved BEN users to access frontend"
  cidr_ipv4   = each.value
  from_port   = 80
  to_port     = 80
  ip_protocol = "tcp"
}

# ------------------------------------------------------------
# ALB to ECS Frontend
# ------------------------------------------------------------

resource "aws_vpc_security_group_egress_rule" "frontend_alb_to_ecs" {
  security_group_id            = aws_security_group.frontend_alb.id
  referenced_security_group_id = aws_security_group.frontend_ecs.id

  description = "Allow ALB traffic to ECS frontend"
  from_port   = 3000
  to_port     = 3000
  ip_protocol = "tcp"
}

# ------------------------------------------------------------
# ECS Frontend Ingress from ALB
# ------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "frontend_ecs_from_alb" {
  security_group_id            = aws_security_group.frontend_ecs.id
  referenced_security_group_id = aws_security_group.frontend_alb.id

  description = "Allow frontend traffic from internal ALB"
  from_port   = 3000
  to_port     = 3000
  ip_protocol = "tcp"
}

# ------------------------------------------------------------
# Internal Application Load Balancer
# ------------------------------------------------------------

resource "aws_lb" "frontend_alb" {
  name               = local.frontend_alb_name
  internal           = true
  load_balancer_type = "application"

  security_groups = [
    aws_security_group.frontend_alb.id
  ]

  subnets = var.load_balancer_subnet_ids

  enable_deletion_protection = false
  drop_invalid_header_fields = true

  idle_timeout = 60

  tags = {
    Name = local.frontend_alb_name
  }
}

# ------------------------------------------------------------
# Frontend Target Group
# ------------------------------------------------------------

resource "aws_lb_target_group" "frontend_alb" {
  name        = local.frontend_tg_name
  port        = 3000
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = var.existing_vpc_id

  deregistration_delay = 30

  health_check {
    enabled             = true
    protocol            = "HTTP"
    port                = "traffic-port"
    path                = "/"
    matcher             = "200-399"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Name = local.frontend_tg_name
  }
}

# ------------------------------------------------------------
# ALB HTTP Listener
# ------------------------------------------------------------

resource "aws_lb_listener" "frontend_alb_http" {
  load_balancer_arn = aws_lb.frontend_alb.arn

  port     = 80
  protocol = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.frontend_alb.arn
  }
}

# ------------------------------------------------------------
# Outputs
# ------------------------------------------------------------

output "frontend_alb_arn" {
  description = "Internal frontend ALB ARN"
  value       = aws_lb.frontend_alb.arn
}

output "frontend_alb_dns_name" {
  description = "Internal frontend ALB DNS name"
  value       = aws_lb.frontend_alb.dns_name
}

output "frontend_alb_url" {
  description = "Internal frontend application URL"
  value       = "http://${aws_lb.frontend_alb.dns_name}"
}

output "frontend_alb_target_group_arn" {
  description = "Frontend ALB target group ARN"
  value       = aws_lb_target_group.frontend_alb.arn
}


load_balancer {
  target_group_arn = aws_lb_target_group.frontend_alb.arn
  container_name   = "frontend"
  container_port   = 3000
}

health_check_grace_period_seconds = 60



aws_lb_listener.frontend_alb_http