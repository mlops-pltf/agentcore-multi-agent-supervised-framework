locals {
  agents_root      = abspath("${path.root}/../../../agents")
  mcp_servers_root = abspath("${path.root}/../../../mcp_servers")

  # One entry per folder under agents/. Optional per-agent overrides:
  #   model_id          - Bedrock model for this agent (default var.model_id)
  #   max_hops          - longest chain of consults this agent may start (default var.max_hops);
  #                       give the supervisor more, e.g. supervisor = { max_hops = 5 }
  #   discover_gateway  - true: the agent gets only the registry (REGISTRY_ID, REGISTRY_REGION) and
  #                       finds the gateway's URL in it; false (default): it gets GATEWAY_URL
  agents = {
    echo       = {}
    supervisor = { discover_gateway = true } # add max_hops = 5 to let its chains go deeper than 3
  }

  agent_max_hops = { for name, cfg in local.agents : name => try(cfg.max_hops, var.max_hops) }
}

module "registry" {
  source = "../../modules/agent_registry"

  name        = "agents-${var.env}"
  description = "Agents in ${var.env}; searched by agents to find each other."
}

# ---------------------------------------------------------------------------
# Agents: each reaches its tools through the Gateway, signing with its own role
# ---------------------------------------------------------------------------

module "agents" {
  source   = "../../modules/agent"
  for_each = local.agents

  name        = each.key
  env         = var.env
  agent_dir   = "${local.agents_root}/${each.key}"
  registry_id = module.registry.registry_id
  model_id    = try(each.value.model_id, var.model_id)
  max_hops    = local.agent_max_hops[each.key]
  environment_variables = try(each.value.discover_gateway, false) ? {
    REGISTRY_ID     = module.registry.registry_id
    REGISTRY_REGION = var.region
  } : { GATEWAY_URL = module.gateway.gateway_url }
  extra_policy_json = (try(each.value.discover_gateway, false)
    ? data.aws_iam_policy_document.use_gateway_via_registry.json
  : data.aws_iam_policy_document.use_gateway.json)
  force_delete_images = true
}

data "aws_iam_policy_document" "use_gateway" {
  statement {
    actions   = ["bedrock-agentcore:InvokeGateway"]
    resources = [module.gateway.gateway_arn]
  }
}

# For agents that find the gateway in the registry: also search the registry
data "aws_iam_policy_document" "use_gateway_via_registry" {
  source_policy_documents = [data.aws_iam_policy_document.use_gateway.json]
  statement {
    actions   = ["agent-registry:SearchDiscoverableRegistryRecords"]
    resources = [module.registry.registry_arn]
  }
}

# ---------------------------------------------------------------------------
# Gateway and MCP servers
# ---------------------------------------------------------------------------

module "gateway" {
  source = "../../modules/gateway"

  name           = "agents-gw-${var.env}"
  env            = var.env
  registry_id    = module.registry.registry_id
  agents         = keys(local.agents)
  whitelist_mode = var.whitelist_mode
  targets = {
    "agent-mesh-${var.env}" = {
      runtime_arn = module.agent_mesh.runtime_arn
      whitelist   = yamldecode(file("${local.mcp_servers_root}/agent_mesh/whitelist.yaml"))
    }
  }
}

# search_peer_agents / ask_peer_agent. Its role is the only one allowed to invoke agents.
module "agent_mesh" {
  source = "../../modules/mcp_server"

  name                = "agent_mesh"
  env                 = var.env
  source_dir          = "${local.mcp_servers_root}/agent_mesh"
  force_delete_images = true
  environment_variables = {
    REGISTRY_ID      = module.registry.registry_id
    MAX_HOPS         = tostring(var.max_hops)
    MAX_HOPS_CEILING = tostring(max(var.max_hops, values(local.agent_max_hops)...))
  }
}

# Attached separately, not via extra_policy_json: agents depend on the gateway, which depends
# on agent_mesh, so agent_mesh itself must not depend on the agents.
resource "aws_iam_role_policy" "agent_mesh" {
  name   = "agent-mesh"
  role   = module.agent_mesh.role_name
  policy = data.aws_iam_policy_document.agent_mesh.json
}

data "aws_iam_policy_document" "agent_mesh" {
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
