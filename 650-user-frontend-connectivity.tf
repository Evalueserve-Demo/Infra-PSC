# =========================================================
# 650 - USER TO FRONTEND CONNECTIVITY
# Internal Network Load Balancer
# =========================================================

# NLB Security Group

resource "aws_security_group" "frontend_nlb" {
  name        = "${local.frontend_name}-nlb-sg"
  description = "Security group for internal frontend NLB"
  vpc_id      = var.existing_vpc_id

  tags = {
    Name = "${local.frontend_name}-nlb-sg"
  }
}

# Allow NLB to communicate with ECS frontend

resource "aws_vpc_security_group_egress_rule" "frontend_nlb_to_ecs" {
  security_group_id            = aws_security_group.frontend_nlb.id
  referenced_security_group_id = aws_security_group.frontend.id

  description = "Allow NLB traffic to ECS frontend"
  ip_protocol = "tcp"
  from_port   = 3000
  to_port     = 3000
}

# Allow ECS frontend to receive traffic from NLB

resource "aws_vpc_security_group_ingress_rule" "frontend_ecs_from_nlb" {
  security_group_id            = aws_security_group.frontend.id
  referenced_security_group_id = aws_security_group.frontend_nlb.id

  description = "Allow frontend traffic from internal NLB"
  ip_protocol = "tcp"
  from_port   = 3000
  to_port     = 3000
}

# Internal Network Load Balancer

resource "aws_lb" "frontend_nlb" {
  name               = "${local.frontend_name}-nlb"
  internal           = true
  load_balancer_type = "network"

  subnets = var.existing_subnet_ids

  security_groups = [
    aws_security_group.frontend_nlb.id
  ]

  enable_cross_zone_load_balancing = true

  tags = {
    Name = "${local.frontend_name}-nlb"
  }
}

# Frontend Target Group

resource "aws_lb_target_group" "frontend_nlb" {
  name        = "${local.frontend_name}-tg"
  port        = 3000
  protocol    = "TCP"
  target_type = "ip"
  vpc_id      = var.existing_vpc_id

  health_check {
    enabled             = true
    protocol            = "TCP"
    port                = "traffic-port"
    interval            = 30
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }

  tags = {
    Name = "${local.frontend_name}-tg"
  }
}

# NLB Listener

resource "aws_lb_listener" "frontend_nlb" {
  load_balancer_arn = aws_lb.frontend_nlb.arn
  port              = 80
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.frontend_nlb.arn
  }
}

# Outputs

output "frontend_nlb_arn" {
  value = aws_lb.frontend_nlb.arn
}

output "frontend_nlb_dns_name" {
  value = aws_lb.frontend_nlb.dns_name
}

output "frontend_nlb_url" {
  value = "http://${aws_lb.frontend_nlb.dns_name}"
}

output "frontend_nlb_target_group_arn" {
  value = aws_lb_target_group.frontend_nlb.arn
}