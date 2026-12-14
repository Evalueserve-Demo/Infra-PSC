
# =========================================================
# 340 - AGENTCORE POLICY ENGINE
# =========================================================

# ---------------------------------------------------------
# 1. INVESTIGATION POLICY ENGINE
# ---------------------------------------------------------

resource "aws_bedrockagentcore_policy_engine" "investigation" {
  name = var.investigation_policy_engine_name

  description = "Authorization policy engine for payment investigation gateway tools"

  encryption_key_arn = aws_kms_key.psc.arn

  tags = {
    Name        = var.investigation_policy_engine_name
    Environment = var.environment
    Project     = var.project_name
  }
}

# ---------------------------------------------------------
# 2. POLICIES
# ---------------------------------------------------------
# The engine refuses what no policy permits once the gateway's mode is ENFORCE (see
# investigation_gateway_policy_mode in 360; LOG_ONLY only records what would be refused).
# The default policies permit each gateway tool, nothing else. Rules of the client's own, such as
# requiring an argument or refusing a case, go in investigation_policies. The syntax is Cedar.

locals {
  # tool name => the gateway target that serves it. The gateway names each tool "<target>___<tool>".
  investigation_gateway_tools = {
    s4_get_invoice_reconciliation = var.s4hana_gateway_target_name
    s4_get_payment_status         = var.s4hana_gateway_target_name
    spvr_get_supplier_block       = "spvr-target"
    validate_invoice_id           = "payment-rules-target"
    route_helpdesk                = "root-cause-map-target"
    build_draft_reply             = "draft-builder-target"
  }

  investigation_default_policies = var.investigation_policy_enabled ? {
    for tool, target in local.investigation_gateway_tools : "allow_${tool}" => {
      description = "Permit the ${tool} tool"
      statement   = "permit(principal, action == AgentCore::Action::\"${target}___${tool}\", resource == AgentCore::Gateway::\"${aws_bedrockagentcore_gateway.investigation.gateway_arn}\");"
    }
  } : {}
}

resource "aws_bedrockagentcore_policy" "investigation" {
  for_each = merge(local.investigation_default_policies, var.investigation_policies)

  name             = each.key
  description      = each.value.description
  policy_engine_id = aws_bedrockagentcore_policy_engine.investigation.policy_engine_id

  definition {
    cedar {
      statement = each.value.statement
    }
  }
}

# ---------------------------------------------------------
# 3. OUTPUTS
# ---------------------------------------------------------

output "investigation_policy_engine_arn" {
  description = "Investigation AgentCore Policy Engine ARN"
  value       = aws_bedrockagentcore_policy_engine.investigation.policy_engine_arn
}

output "investigation_policy_engine_id" {
  description = "Investigation AgentCore Policy Engine ID"
  value       = aws_bedrockagentcore_policy_engine.investigation.policy_engine_id
}

