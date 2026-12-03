output "gateway_url" {
  description = "MCP endpoint agents connect to (GATEWAY_URL)."
  value       = aws_bedrockagentcore_gateway.this.gateway_url
}

output "gateway_arn" {
  description = "Agents need bedrock-agentcore:InvokeGateway on this."
  value       = aws_bedrockagentcore_gateway.this.gateway_arn
}

output "gateway_id" {
  value = aws_bedrockagentcore_gateway.this.gateway_id
}

output "registry_record_name" {
  description = "Name of the gateway's MCP record in the Agent Registry."
  value       = local.gateway_record_name
}
