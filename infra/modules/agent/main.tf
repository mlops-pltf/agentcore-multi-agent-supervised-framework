# One agent end to end: image -> runtime -> registry record. Envs call this once per agent.

locals {
  card_json = file("${var.agent_dir}/agent-card.json")
}

module "image" {
  source = "../container_image"

  repository_name     = "${var.name}-agent-${var.env}"
  source_dir          = var.agent_dir
  force_delete_images = var.force_delete_images
}

module "runtime" {
  source = "../runtime"

  runtime_name   = "${var.name}_${var.env}"
  role_name      = "${var.name}-agent-${var.env}-role"
  description    = "${var.name} agent (${var.env})"
  protocol       = "A2A"
  image_uri      = module.image.image_uri
  repository_arn = module.image.repository_arn
  allow_bedrock  = true
  environment_variables = merge(var.environment_variables, {
    AGENT_NAME  = var.name
    AGENT_ENV   = var.env
    MODEL_ID    = var.model_id
    MAX_HOPS    = tostring(var.max_hops)
    REGISTRY_ID = var.registry_id # the agent finds the Gateway's URL here (agent.py)
  })
  extra_policy_json = var.extra_policy_json
}

module "record" {
  source = "../agent_record"

  registry_id     = var.registry_id
  agent_card_json = local.card_json
  runtime_arn     = module.runtime.runtime_arn
}

check "card_name_matches_folder" {
  assert {
    condition     = jsondecode(local.card_json).name == var.name
    error_message = "agents/${var.name}/agent-card.json has name \"${jsondecode(local.card_json).name}\"; it must be \"${var.name}\"."
  }
}
