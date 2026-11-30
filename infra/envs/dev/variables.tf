variable "region" {
  type    = string
  default = "eu-central-1"
}

variable "env" {
  type    = string
  default = "dev"
}

variable "model_id" {
  description = "Default model for agents. Check it exists: aws bedrock list-inference-profiles --region eu-central-1"
  type        = string
  default     = "eu.anthropic.claude-haiku-5-5"
}

variable "max_hops" {
  description = "Default longest chain of consults an agent may start (supervisor -> A -> B -> C is 3). Override per agent in local.agents."
  type        = number
  default     = 3
}

variable "whitelist_mode" {
  description = "Per-tool whitelist on the Gateway: start with LOG_ONLY, switch to ENFORCE once the logs show no unexpected denies."
  type        = string
  default     = "LOG_ONLY"
}
