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
