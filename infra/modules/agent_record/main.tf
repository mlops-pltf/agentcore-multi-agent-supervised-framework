# One AGENT record in the Agent Registry, built from the agent's own agent-card.json with the
# card's url replaced by the runtime's invocation URL (ask_agent reads the runtime ARN from it).

data "aws_region" "current" {}

locals {
  region = data.aws_region.current.region
  card = merge(jsondecode(var.agent_card_json), {
    url = "https://bedrock-agentcore.${local.region}.amazonaws.com/runtimes/${urlencode(var.runtime_arn)}/invocations/"
  })
  card_json = jsonencode(local.card)
}

resource "awscc_agentregistry_registry_record" "this" {
  registry_id    = var.registry_id
  name           = local.card.name
  record_type    = "AGENT"
  display_name   = local.card.name
  description    = local.card.description
  record_version = local.card.version

  descriptors = {
    a2_a_agent_card = {
      data                = local.card_json
      data_schema_version = "0.3"
    }
  }
}

# Creating or updating a record leaves it in DRAFT, which search never returns. There is no
# Terraform property for submission, so submit it with the AWS CLI whenever the record changes.
resource "terraform_data" "submit" {
  triggers_replace = [
    awscc_agentregistry_registry_record.this.record_id,
    sha256(local.card_json),
  ]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = file("${path.module}/submit_record.sh")
    environment = {
      REGISTRY_ID = var.registry_id
      RECORD_ID   = awscc_agentregistry_registry_record.this.record_id
      AWS_REGION  = local.region
    }
  }
}
