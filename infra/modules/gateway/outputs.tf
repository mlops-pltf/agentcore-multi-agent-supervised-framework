output "gateway_url" {
  description = "MCP endpoint agents connect to; agents read it from the registry record 'gateway'."
  value       = aws_bedrockagentcore_gateway.this.gateway_url
}

output "gateway_arn" {
  description = "Agents need bedrock-agentcore:InvokeGateway on this."
  value       = aws_bedrockagentcore_gateway.this.gateway_arn
}

output "gateway_id" {
  value = aws_bedrockagentcore_gateway.this.gateway_id
}

output "role_name" {
  description = "Gateway role; each MCP server lets it invoke its runtime."
  value       = aws_iam_role.this.name
}

output "policy_engine_id" {
  description = "Each MCP server adds its tool policies here."
  value       = aws_bedrockagentcore_policy_engine.this.policy_engine_id
}

output "registry_record_name" {
  description = "Name of the gateway's MCP record in the Agent Registry."
  value       = local.gateway_record_name
}
