variable "name" {
  description = "Gateway name, e.g. \"agents-gw-dev\"."
  type        = string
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
