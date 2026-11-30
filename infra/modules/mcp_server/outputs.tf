output "runtime_arn" {
  value = module.runtime.runtime_arn
}

output "runtime_name" {
  value = module.runtime.runtime_name
}

output "invocation_url" {
  description = "MCP endpoint of the runtime; the Gateway target points here (Stage 2)."
  value       = "${module.runtime.invocation_url}?qualifier=DEFAULT"
}

output "role_arn" {
  value = module.runtime.role_arn
}

output "role_name" {
  value = module.runtime.role_name
}
