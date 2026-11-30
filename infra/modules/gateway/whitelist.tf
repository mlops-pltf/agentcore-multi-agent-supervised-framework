# Per-tool whitelist: each target's whitelist.yaml -> one Cedar policy per tool in a policy engine
# attached to the gateway. Everything not permitted is denied, and tools/list shows each agent
# only the tools it may call.
#
# The principal is the calling agent's execution role, as the gateway sees it:
#   AgentCore::IamEntity::"arn:aws:sts::<account>:assumed-role/<agent>-agent-<env>-role"

locals {
  # Role names follow the convention in modules/agent. They are derived here rather than read
  # from the agent modules, because agents depend on the gateway (GATEWAY_URL).
  agent_principals = {
    for agent in var.agents :
    agent => "arn:aws:sts::${local.account_id}:assumed-role/${agent}-agent-${var.env}-role"
  }

  # One entry per (target, tool): the Cedar action and the agents allowed to call it.
  tool_permissions = merge([
    for target, t in var.targets : {
      for tool, allowed in t.whitelist : "${target}/${tool}" => {
        action = "${target}___${tool}"
        agents = contains(allowed, "*") ? var.agents : allowed
      }
    }
  ]...)
}

resource "aws_bedrockagentcore_policy_engine" "this" {
  name        = replace("${var.name}_whitelist", "-", "_")
  description = "Per-tool agent whitelist for ${var.name}"
}

resource "aws_bedrockagentcore_policy" "tool" {
  for_each = local.tool_permissions

  # Names: letters, digits, _; max 48. The hash keeps them unique after truncation.
  name             = "${substr(replace(each.value.action, "-", "_"), 0, 38)}_${substr(md5(each.key), 0, 8)}"
  description      = "${join(", ", each.value.agents)} may call ${each.value.action}"
  policy_engine_id = aws_bedrockagentcore_policy_engine.this.policy_engine_id

  definition {
    cedar {
      statement = <<-EOT
        permit(
          principal is AgentCore::IamEntity,
          action == AgentCore::Action::"${each.value.action}",
          resource == AgentCore::Gateway::"${aws_bedrockagentcore_gateway.this.gateway_arn}"
        )
        when { ${jsonencode([for a in each.value.agents : local.agent_principals[a]])}.contains(principal.id) };
      EOT
    }
  }

  lifecycle {
    precondition {
      condition     = alltrue([for a in each.value.agents : contains(var.agents, a)])
      error_message = "whitelist for ${each.value.action} names an agent that is not in this env: ${join(", ", setsubtract(each.value.agents, var.agents))}"
    }
  }

  depends_on = [aws_bedrockagentcore_gateway_target.this]
}

# The gateway asks the policy engine about every tool call and tools/list.
data "aws_iam_policy_document" "authorize" {
  statement {
    actions = ["bedrock-agentcore:AuthorizeAction", "bedrock-agentcore:PartiallyAuthorizeActions"]
    resources = [
      aws_bedrockagentcore_policy_engine.this.policy_engine_arn,
      "arn:aws:bedrock-agentcore:${local.region}:${local.account_id}:gateway/*",
    ]
  }
  statement {
    actions   = ["bedrock-agentcore:GetPolicyEngine"]
    resources = [aws_bedrockagentcore_policy_engine.this.policy_engine_arn]
  }
}

resource "aws_iam_role_policy" "authorize" {
  name   = "authorize"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.authorize.json
}
