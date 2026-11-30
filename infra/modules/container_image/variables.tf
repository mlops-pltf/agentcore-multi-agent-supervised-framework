variable "repository_name" {
  description = "ECR repository name, e.g. \"echo-agent-dev\"."
  type        = string
}

variable "source_dir" {
  description = "Absolute path to the folder with the Dockerfile; it is the whole build context."
  type        = string
}

variable "force_delete_images" {
  description = "Let terraform destroy delete the repo while it still holds images. True for dev only."
  type        = bool
  default     = false
}
