# This server on the env's Gateway: one target, the gateway role's permission to invoke the
# runtime, and one Cedar policy per tool from mcp.yaml in the policy engine.
# Agents see the tools as "<target>___<tool>", e.g. "agent-mesh-dev___ask_peer_agent".
#
# The principal is the calling agent's execution role, as the gateway sees it:
#   AgentCore::IamEntity::"arn:aws:sts::<account>:assumed-role/<agent>-agent-<env>-role"

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  region      = data.aws_region.current.region
  account_id  = data.aws_caller_identity.current.account_id
  target_name = "${replace(var.name, "_", "-")}-${var.env}"
  mcp_config  = yamldecode(file("${var.source_dir}/mcp.yaml"))

  # Role names follow the convention in modules/agent, so servers and agents can be created in parallel.
  agent_principals = {
    for agent in var.agents :
    agent => "arn:aws:sts::${local.account_id}:assumed-role/${agent}-agent-${var.env}-role"
  }

  # tool -> agents allowed to call it
  tool_agents = {
    for tool, allowed in local.mcp_config.tools : tool => contains(allowed, "*") ? var.agents : allowed
  }
}

resource "aws_iam_role_policy" "gateway_invoke" {
  name = "invoke-${local.target_name}"
  role = var.gateway.role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "bedrock-agentcore:InvokeAgentRuntime"
      Resource = [module.runtime.runtime_arn, "${module.runtime.runtime_arn}/runtime-endpoint/*"]
    }]
  })
}

resource "aws_bedrockagentcore_gateway_target" "this" {
  name               = local.target_name
  gateway_identifier = var.gateway.id

  credential_provider_configuration {
    gateway_iam_role {
      service = "bedrock-agentcore"
    }
  }

  target_configuration {
    mcp {
      mcp_server {
        endpoint = "https://bedrock-agentcore.${local.region}.amazonaws.com/runtimes/${urlencode(module.runtime.runtime_arn)}/invocations?qualifier=DEFAULT"
        # Fetch tools from the server on every list, so a redeployed server's tools show up
        # without a target sync.
        listing_mode = "DYNAMIC"
      }
    }
  }

  depends_on = [aws_iam_role_policy.gateway_invoke]
}

resource "aws_bedrockagentcore_policy" "tool" {
  for_each = local.tool_agents

  # Names: letters, digits, _; max 48. The hash keeps them unique after truncation.
  name             = "${substr(replace("${local.target_name}___${each.key}", "-", "_"), 0, 38)}_${substr(md5(each.key), 0, 8)}"
  description      = "${join(", ", each.value)} may call ${local.target_name}___${each.key}"
  policy_engine_id = var.gateway.policy_engine_id

  definition {
    cedar {
      statement = <<-EOT
        permit(
          principal is AgentCore::IamEntity,
          action == AgentCore::Action::"${local.target_name}___${each.key}",
          resource == AgentCore::Gateway::"${var.gateway.arn}"
        )
        when { ${jsonencode([for a in each.value : local.agent_principals[a]])}.contains(principal.id) };
      EOT
    }
  }

  lifecycle {
    precondition {
      condition     = alltrue([for a in each.value : contains(var.agents, a)])
      error_message = "mcp.yaml of ${var.name}: ${each.key} names an agent that is not in this env: ${join(", ", setsubtract(each.value, var.agents))}"
    }
  }

  # Cedar actions are checked against the gateway's tools, so the target must exist first.
  depends_on = [aws_bedrockagentcore_gateway_target.this]
}
