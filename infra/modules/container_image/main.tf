# ECR repo plus an arm64 image built from one folder (an agent now, MCP servers from Stage 2).
# Needs docker with buildx and the AWS CLI on the machine running terraform.

data "aws_region" "current" {}

locals {
  # The tag is a hash of the folder, so a code change gives a new tag (and a runtime update)
  # and an unchanged folder makes `terraform apply` a no-op.
  source_files = sort([
    for f in fileset(var.source_dir, "**") : f
    if !can(regex("(__pycache__|\\.venv|\\.pytest_cache)/", f))
  ])
  source_hash = substr(sha1(join("", [for f in local.source_files : filesha1("${var.source_dir}/${f}")])), 0, 12)
  image_uri   = "${aws_ecr_repository.this.repository_url}:${local.source_hash}"
}

resource "aws_ecr_repository" "this" {
  name                 = var.repository_name
  image_tag_mutability = "MUTABLE"
  force_delete         = var.force_delete_images

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  repository = aws_ecr_repository.this.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}

resource "terraform_data" "build" {
  triggers_replace = [local.image_uri]

  provisioner "local-exec" {
    working_dir = var.source_dir
    command     = <<-EOT
      set -e
      aws ecr get-login-password --region ${data.aws_region.current.region} \
        | docker login --username AWS --password-stdin ${split("/", aws_ecr_repository.this.repository_url)[0]}
      docker buildx build --platform linux/arm64 --provenance=false -t ${local.image_uri} --push .
    EOT
  }
}
