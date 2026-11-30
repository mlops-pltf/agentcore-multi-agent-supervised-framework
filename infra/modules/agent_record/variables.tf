variable "registry_id" {
  type = string
}

variable "agent_card_json" {
  description = "Contents of the agent's agent-card.json; the record is named after the card's \"name\"."
  type        = string

  validation {
    condition     = can(jsondecode(var.agent_card_json).name) && can(jsondecode(var.agent_card_json).description) && can(jsondecode(var.agent_card_json).version)
    error_message = "agent-card.json needs at least \"name\", \"description\" and \"version\"."
  }
}

variable "runtime_arn" {
  description = "The agent's runtime ARN; the registered card's url points at it."
  type        = string
}
