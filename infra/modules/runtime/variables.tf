variable "runtime_name" {
  description = "Runtime name: letters, digits and _ only, e.g. \"claims_dev\"."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,47}$", var.runtime_name))
    error_message = "Runtime names allow letters, digits and _ (no hyphens), up to 48 characters."
  }
}

variable "role_name" {
  description = "Execution role name, e.g. \"claims-agent-dev-role\"."
  type        = string
}

variable "description" {
  type    = string
  default = null
}

variable "protocol" {
  description = "A2A for agents (port 9000), MCP for MCP servers (port 8000, /mcp)."
  type        = string

  validation {
    condition     = contains(["A2A", "MCP", "HTTP"], var.protocol)
    error_message = "protocol must be A2A, MCP or HTTP."
  }
}

variable "image_uri" {
  description = "Container image for the runtime (output of container_image)."
  type        = string
}

variable "repository_arn" {
  description = "ECR repository the execution role may pull from."
  type        = string
}

variable "environment_variables" {
  type    = map(string)
  default = {}
}

variable "allow_bedrock" {
  description = "Let the runtime call Bedrock models (agents yes, most MCP servers no)."
  type        = bool
  default     = false
}

variable "extra_policy_json" {
  description = "Extra IAM policy document for the execution role. Null for none."
  type        = string
  default     = null
}
