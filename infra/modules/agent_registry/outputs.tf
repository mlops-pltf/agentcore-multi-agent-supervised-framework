output "registry_id" {
  value = aws_agentregistry_registry.this.registry_id
}

output "registry_arn" {
  description = "Use it in IAM policies that allow searching the registry."
  value       = aws_agentregistry_registry.this.registry_arn
}
