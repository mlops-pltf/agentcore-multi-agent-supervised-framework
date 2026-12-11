variable "name" {
  description = "Server logical name: the folder under mcp_servers/, e.g. \"shared_tools_mcp\"."
  type        = string
}

variable "env" {
  type = string
}

variable "source_dir" {
  description = "Absolute path to mcp_servers/<name>; must contain mcp.yaml."
  type        = string
}

variable "gateway" {
  description = "The env's Gateway (modules/gateway outputs) this server is added to as a target."
  type = object({
    id               = string
    arn              = string
    role_name        = string
    policy_engine_id = string
  })
}

variable "agents" {
  description = "Agent names in this env (folders under agents/); \"*\" in mcp.yaml means all of these."
  type        = list(string)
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
