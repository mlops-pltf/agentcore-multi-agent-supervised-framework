# One MCP server end to end: image -> runtime (MCP protocol, IAM inbound) -> Gateway target and
# tool policies (gateway.tf). Agents never call the runtime directly.

module "image" {
  source = "../container_image"

  repository_name     = "${var.name}-mcp-${var.env}"
  source_dir          = var.source_dir
  force_delete_images = var.force_delete_images
}

module "runtime" {
  source = "../runtime"

  runtime_name          = "${var.name}_mcp_${var.env}"
  role_name             = "${replace(var.name, "_", "-")}-mcp-${var.env}-role"
  description           = "${var.name} MCP server (${var.env})"
  protocol              = "MCP"
  image_uri             = module.image.image_uri
  repository_arn        = module.image.repository_arn
  environment_variables = var.environment_variables
  extra_policy_json     = var.extra_policy_json
}
