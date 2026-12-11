# Order (Terraform follows the references, so this is also the apply order):
#   1. Sonnet inference profile and Agent Registry, in parallel
#   2. Gateway (no targets) + its policy engine + its "gateway" record in the registry
#   3. Agents (each with its card in the registry) and MCP servers (each a Gateway target with
#      its tool policies from mcp.yaml), in parallel

locals {
  agents_root      = abspath("${path.root}/../../../agents")
  mcp_servers_root = abspath("${path.root}/../../../mcp_servers")

  # One entry per folder under agents/. Optional per-agent overrides:
  #   model_id          - Bedrock model or inference profile for this agent (default: the Sonnet profile)
  #   max_hops          - longest chain of consults this agent may start (default var.max_hops);
  #                       give the supervisor more, e.g. supervisor = { max_hops = 5 }
  agents = {
    echo       = {}
    supervisor = {} # add max_hops = 5 to let its chains go deeper than 3
  }

  agent_max_hops = { for name, cfg in local.agents : name => try(cfg.max_hops, var.max_hops) }
}

data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# 1. Model and registry
# ---------------------------------------------------------------------------

# Application inference profile over the Sonnet cross-region profile: one ARN per env for the
# agents, and model usage and cost can be tracked per env.
resource "aws_bedrock_inference_profile" "sonnet" {
  name        = "agents-sonnet-${var.env}"
  description = "Model for the agents in ${var.env}"

  model_source {
    copy_from = "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:inference-profile/${var.sonnet_inference_profile}"
  }
}

module "registry" {
  source = "../../modules/agent_registry"

  name        = "agents-${var.env}"
  description = "Agents in ${var.env}; searched by agents to find each other."
}

# ---------------------------------------------------------------------------
# 2. Gateway: no targets yet; registers its URL in the registry, policy engine attached
# ---------------------------------------------------------------------------

module "gateway" {
  source = "../../modules/gateway"

  name           = "agents-gw-${var.env}"
  registry_id    = module.registry.registry_id
  whitelist_mode = var.whitelist_mode
}

locals {
  gateway = {
    id               = module.gateway.gateway_id
    arn              = module.gateway.gateway_arn
    role_name        = module.gateway.role_name
    policy_engine_id = module.gateway.policy_engine_id
  }
}

# ---------------------------------------------------------------------------
# 3a. Agents: each gets only REGISTRY_ID, finds the Gateway's URL in the registry, and reaches its
#     tools through the Gateway, signing with its own role
# ---------------------------------------------------------------------------

module "agents" {
  source   = "../../modules/agent"
  for_each = local.agents

  name                = each.key
  env                 = var.env
  agent_dir           = "${local.agents_root}/${each.key}"
  registry_id         = module.registry.registry_id
  model_id            = try(each.value.model_id, aws_bedrock_inference_profile.sonnet.arn)
  max_hops            = local.agent_max_hops[each.key]
  extra_policy_json   = data.aws_iam_policy_document.use_gateway.json
  force_delete_images = true
}

data "aws_iam_policy_document" "use_gateway" {
  statement {
    actions   = ["bedrock-agentcore:InvokeGateway"]
    resources = [module.gateway.gateway_arn]
  }
  statement {
    actions   = ["agent-registry:SearchDiscoverableRegistryRecords"]
    resources = [module.registry.registry_arn]
  }
}

# ---------------------------------------------------------------------------
# 3b. MCP servers: each one a Gateway target, tool policies from its mcp.yaml
# ---------------------------------------------------------------------------

# search_peer_agents / ask_peer_agent. Its role is the only one allowed to invoke agents.
module "shared_tools_mcp" {
  source = "../../modules/mcp_server"

  name                = "shared_tools_mcp"
  env                 = var.env
  source_dir          = "${local.mcp_servers_root}/shared_tools_mcp"
  gateway             = local.gateway
  agents              = keys(local.agents)
  force_delete_images = true
  environment_variables = {
    REGISTRY_ID      = module.registry.registry_id
    MAX_HOPS         = tostring(var.max_hops)
    MAX_HOPS_CEILING = tostring(max(var.max_hops, values(local.agent_max_hops)...))
  }
}

# Attached separately, not via extra_policy_json, so shared_tools_mcp does not wait for the agents.
resource "aws_iam_role_policy" "shared_tools_mcp" {
  name   = "shared-tools-mcp"
  role   = module.shared_tools_mcp.role_name
  policy = data.aws_iam_policy_document.shared_tools_mcp.json
}

data "aws_iam_policy_document" "shared_tools_mcp" {
  statement {
    sid       = "SearchRegistry"
    actions   = ["agent-registry:SearchDiscoverableRegistryRecords"]
    resources = [module.registry.registry_arn]
  }
  statement {
    sid     = "InvokeAgents"
    actions = ["bedrock-agentcore:InvokeAgentRuntime"]
    resources = flatten([
      for agent in module.agents : [agent.runtime_arn, "${agent.runtime_arn}/runtime-endpoint/*"]
    ])
  }
}
