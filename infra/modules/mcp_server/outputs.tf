output "runtime_arn" {
  value = module.runtime.runtime_arn
}

output "runtime_name" {
  value = module.runtime.runtime_name
}

output "target_name" {
  description = "Gateway target name; agents see this server's tools as \"<target_name>___<tool>\"."
  value       = aws_bedrockagentcore_gateway_target.this.name
}

output "invocation_url" {
  description = "MCP endpoint of the runtime; the Gateway target points here."
  value       = "${module.runtime.invocation_url}?qualifier=DEFAULT"
}

output "role_arn" {
  value = module.runtime.role_arn
}

output "role_name" {
  value = module.runtime.role_name
}
