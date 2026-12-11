output "registry_id" {
  value = module.registry.registry_id
}

output "model_arn" {
  value = aws_bedrock_inference_profile.sonnet.arn
}

output "agents" {
  value = module.agents
}

output "shared_tools_mcp" {
  value = module.shared_tools_mcp
}

output "gateway_url" {
  value = module.gateway.gateway_url
}
