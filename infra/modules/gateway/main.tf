# One MCP Gateway per env in front of the MCP servers on Runtime.
# Inbound: AWS_IAM (agents sign with their own role; Cedar uses that role from Stage 3).
# Outbound: the gateway's role signs calls to each MCP runtime (SigV4, service bedrock-agentcore).
# Agents see tools as "<target>___<tool>", e.g. "agent-mesh-dev___ask_peer_agent".

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:bedrock-agentcore:${local.region}:${local.account_id}:*"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = "${var.name}-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "invoke_targets" {
  statement {
    actions = ["bedrock-agentcore:InvokeAgentRuntime"]
    resources = flatten([
      for t in values(var.targets) : [t.runtime_arn, "${t.runtime_arn}/runtime-endpoint/*"]
    ])
  }
}

resource "aws_iam_role_policy" "invoke_targets" {
  name   = "invoke-targets"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.invoke_targets.json
}

resource "aws_bedrockagentcore_gateway" "this" {
  name            = var.name
  description     = "MCP tools for agents (${var.name})"
  role_arn        = aws_iam_role.this.arn
  authorizer_type = "AWS_IAM"
  protocol_type   = "MCP"

  protocol_configuration {
    mcp {
      streaming_configuration {
        enable_response_streaming = true
      }
    }
  }

  # Per-tool whitelist (whitelist.tf). LOG_ONLY records decisions without blocking; ENFORCE blocks.
  policy_engine_configuration {
    arn  = aws_bedrockagentcore_policy_engine.this.policy_engine_arn
    mode = var.whitelist_mode
  }

  depends_on = [aws_iam_role_policy.authorize]
}

resource "aws_bedrockagentcore_gateway_target" "this" {
  for_each = var.targets

  name               = each.key
  gateway_identifier = aws_bedrockagentcore_gateway.this.gateway_id

  credential_provider_configuration {
    gateway_iam_role {
      service = "bedrock-agentcore"
    }
  }

  target_configuration {
    mcp {
      mcp_server {
        endpoint = "https://bedrock-agentcore.${local.region}.amazonaws.com/runtimes/${urlencode(each.value.runtime_arn)}/invocations?qualifier=DEFAULT"
        # Fetch tools from the server on every list, so a redeployed server's tools show up
        # without a target sync.
        listing_mode = "DYNAMIC"
      }
    }
  }

  depends_on = [aws_iam_role_policy.invoke_targets]
}
