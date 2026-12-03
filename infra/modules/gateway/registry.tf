# The gateway's own record in the Agent Registry (record type MCP, name "gateway"), so an agent
# that is given only the registry can find the gateway's URL (agent.py: discover_gateway_url).
# The data is the MCP Registry server.json format the Agent Registry validates.

locals {
  gateway_record_name = "gateway" # agents look it up by this name (GATEWAY_RECORD in agent.py)
  gateway_server_json = jsonencode({
    "$schema"   = "https://static.modelcontextprotocol.io/schemas/2025-12-11/server.schema.json"
    name        = "agentcore/${var.name}"
    description = "Shared MCP tools for agents (${var.name})"
    version     = "1.0.0"
    remotes     = [{ type = "streamable-http", url = aws_bedrockagentcore_gateway.this.gateway_url }]
  })
}

resource "awscc_agentregistry_registry_record" "gateway" {
  registry_id    = var.registry_id
  name           = local.gateway_record_name
  record_type    = "MCP"
  display_name   = var.name
  description    = "MCP Gateway with the shared tools (${var.name})"
  record_version = "1.0.0"

  descriptors = {
    mcp_server = {
      data                = local.gateway_server_json
      data_schema_version = "2025-12-11"
    }
  }
}

# Same submit step as agent records: a record stays DRAFT (unsearchable) until submitted.
resource "terraform_data" "submit_gateway_record" {
  triggers_replace = [awscc_agentregistry_registry_record.gateway.record_id, sha256(local.gateway_server_json)]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = file("${path.module}/../agent_record/submit_record.sh")
    environment = {
      REGISTRY_ID = var.registry_id
      RECORD_ID   = awscc_agentregistry_registry_record.gateway.record_id
      AWS_REGION  = local.region
    }
  }
}
