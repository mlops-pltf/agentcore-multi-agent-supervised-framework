terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    awscc = {
      source  = "hashicorp/awscc"
      version = "~> 1.111"
    }
  }

  # Local state for now. Switch to S3 before a second person or CI applies (Stage 7):
  # backend "s3" {
  #   bucket       = "<state-bucket>"
  #   key          = "agentcore-platform/dev/terraform.tfstate"
  #   region       = "eu-central-1"
  #   use_lockfile = true
  # }
}

provider "awscc" {
  region = var.region
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project = "agentcore-platform"
      env     = var.env
    }
  }
}
