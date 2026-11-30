terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.74.0"
    }
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.111.0" # awscc_agentregistry_registry_record; the aws provider has no record resource yet
    }
  }
}
