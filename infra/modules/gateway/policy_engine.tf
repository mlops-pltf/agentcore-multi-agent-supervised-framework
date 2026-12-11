# Policy engine attached to the gateway (main.tf). It starts empty: each MCP server adds one Cedar
# policy per tool from its mcp.yaml (modules/mcp_server/gateway.tf). Everything not permitted is
# denied, and tools/list shows each agent only the tools it may call.

resource "aws_bedrockagentcore_policy_engine" "this" {
  name        = replace("${var.name}_whitelist", "-", "_")
  description = "Per-tool agent whitelist for ${var.name}"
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
