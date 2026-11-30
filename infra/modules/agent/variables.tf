variable "name" {
  description = "Agent logical name: the folder under agents/ and \"name\" in agent-card.json."
  type        = string
}

variable "env" {
  type = string
}

variable "agent_dir" {
  description = "Absolute path to agents/<name>."
  type        = string
}

variable "registry_id" {
  type = string
}

variable "model_id" {
  type = string
}

variable "max_hops" {
  description = "Longest chain of consults this agent may start (its MAX_HOPS)."
  type        = number
  default     = 3
}

variable "environment_variables" {
  type    = map(string)
  default = {}
}

variable "extra_policy_json" {
  type    = string
  default = null
}

variable "force_delete_images" {
  type    = bool
  default = false
}
