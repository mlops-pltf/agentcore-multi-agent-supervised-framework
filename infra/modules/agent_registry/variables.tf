variable "name" {
  description = "Registry name, e.g. \"agents-dev\"."
  type        = string
}

variable "description" {
  type    = string
  default = null
}

variable "auto_approve" {
  description = "Approve records automatically on submission. If false, a curator approves each record."
  type        = bool
  default     = true
}
