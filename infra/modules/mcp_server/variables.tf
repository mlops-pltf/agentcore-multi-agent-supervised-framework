variable "name" {
  description = "Server logical name: the folder under mcp_servers/, e.g. \"agent_mesh\"."
  type        = string
}

variable "env" {
  type = string
}

variable "source_dir" {
  description = "Absolute path to mcp_servers/<name>."
  type        = string
}

variable "environment_variables" {
  type    = map(string)
  default = {}
}

variable "extra_policy_json" {
  description = "What the server itself may call in AWS. Null for nothing."
  type        = string
  default     = null
}

variable "force_delete_images" {
  type    = bool
  default = false
}
