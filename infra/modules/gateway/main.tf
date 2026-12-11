# One MCP Gateway per env, created without targets: each MCP server adds its own target and tool
# policies (modules/mcp_server). This module: gateway + policy engine (policy_engine.tf) + the
# gateway's record in the Agent Registry (registry.tf).
# Inbound: AWS_IAM (agents sign with their own role; Cedar uses that role).
# Outbound: the gateway's role signs calls to each MCP runtime (SigV4, service bedrock-agentcore).
# Agents see tools as "<target>___<tool>", e.g. "shared-tools-mcp-dev___ask_peer_agent".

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

  # Per-tool whitelist (policy_engine.tf). LOG_ONLY records decisions without blocking; ENFORCE blocks.
  policy_engine_configuration {
    arn  = aws_bedrockagentcore_policy_engine.this.policy_engine_arn
    mode = var.whitelist_mode
  }

  depends_on = [aws_iam_role_policy.authorize]
}
