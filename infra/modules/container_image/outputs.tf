output "image_uri" {
  description = "Pushed image; depends on the build, so a runtime using it waits for the push."
  value       = local.image_uri
  depends_on  = [terraform_data.build]
}

output "repository_arn" {
  value = aws_ecr_repository.this.arn
}
