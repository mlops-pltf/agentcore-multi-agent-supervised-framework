variable "name" {
  description = "Gateway name, e.g. \"agents-gw-dev\"."
  type        = string
}

variable "env" {
  type = string
}

variable "agents" {
  description = "Agent names in this env (folders under agents/); \"*\" in a whitelist means all of these."
  type        = list(string)
}

variable "targets" {
  description = <<-EOT
    MCP servers on Runtime, keyed by target name (the tool prefix):
    { "agent-mesh-dev" = { runtime_arn = ..., whitelist = yamldecode(file(".../whitelist.yaml")) } }
  EOT
  type = map(object({
    runtime_arn = string
    whitelist   = map(list(string)) # tool -> agents allowed to call it
  }))
}

variable "whitelist_mode" {
  description = "LOG_ONLY: log allow/deny decisions only. ENFORCE: block calls the whitelist does not allow."
  type        = string
  default     = "LOG_ONLY"

  validation {
    condition     = contains(["LOG_ONLY", "ENFORCE"], var.whitelist_mode)
    error_message = "whitelist_mode must be LOG_ONLY or ENFORCE."
  }
}

variable "registry_id" {
  description = "Agent Registry the gateway registers itself in (record \"gateway\", type MCP)."
  type        = string
}
