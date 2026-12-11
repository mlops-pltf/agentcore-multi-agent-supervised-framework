# AgentCore multi-agent platform

Specialist A2A agents on AgentCore Runtime, shared MCP tools behind one Gateway, a per-tool
whitelist in Cedar, and a supervisor that hands over. The design and the stage plan are in the
build guide doc; this repo follows its Conventions section.

Current stage: **5 — Supervisor and live progress** (code only; nothing deployed yet).

```
user (VS Code, SSO) --A2A--> agent --MCP, SigV4 as the agent's role--> Gateway agents-gw-<env>
                                                                         |  SigV4 as the gateway role
                                                                         v
                                        shared_tools_mcp MCP runtime: search_peer_agents, ask_peer_agent
                                                                         |  A2A, SigV4 as the mesh role
                                                                         v
                                                                    other agents
```

```
agents/<name>/                  self-contained agent: agent.py, system_prompt.md, agent-card.json,
                                requirements.txt, Dockerfile
agents/supervisor/              entry point: finds the right specialist and hands the request over
agents/echo/                    smoke-test specialist
mcp_servers/shared_tools_mcp/   MCP server: search_peer_agents, ask_peer_agent (hop limit enforced here)
                                + mcp.yaml: which agents may call each tool
infra/modules/
  container_image/              ECR repo + arm64 image built from one folder
  runtime/                      execution role + AgentCore Runtime (A2A or MCP)
  agent_record/                 registry record from agent-card.json, submitted for approval
  agent_registry/               one Agent Registry per env
  agent/                        image -> runtime (A2A) -> record; envs call this once per agent
  mcp_server/                   image -> runtime (MCP) -> Gateway target + tool policies from
                                mcp.yaml; envs call this once per MCP server
  gateway/                      one MCP Gateway per env, no targets (IAM in, SigV4 out) + policy
                                engine + the gateway's record in the registry
infra/envs/dev/                 eu-central-1, local state
vscode_extension/               the AgentCore Chat VS Code extension (renders tool steps + metrics);
                                own README; test with `npm ci && npm test` (needs its own .venv)
scripts/smoke.py                card + one message/send, locally or against a deployed runtime
scripts/search_registry.py      plain-language search, as agents will do it
```

## Prerequisites

- Python 3.13 and [uv](https://docs.astral.sh/uv/)
- Terraform >= 1.10
- AWS CLI v2, recent enough to have `aws agent-registry-control` (2.11 is too old)
- Docker with buildx (Docker Desktop is fine; images are built for linux/arm64)

## Run an agent locally

```sh
uv venv -p 3.13 .venv && uv pip install -r agents/echo/requirements.txt
aws sso login --profile <profile> && export AWS_PROFILE=<profile>

AGENT_NAME=echo AGENT_ENV=local AWS_REGION=eu-central-1 MODEL_ID=eu.anthropic.claude-haiku-5-5 \
  .venv/bin/python agents/echo/agent.py

# in another terminal
.venv/bin/python scripts/smoke.py --local http://localhost:9000/ "hello"
```

## Run the shared_tools_mcp server locally

`LOCAL_PEERS` replaces the registry and AgentCore with plain HTTP to agents running locally, so
both tools can be tried without AWS (an agent still needs AWS credentials for Bedrock to answer).

```sh
uv venv -p 3.13 .venv-mesh && VIRTUAL_ENV=.venv-mesh uv pip install -r mcp_servers/shared_tools_mcp/requirements.txt
LOCAL_PEERS="echo=http://localhost:9000/" .venv-mesh/bin/python mcp_servers/shared_tools_mcp/server.py
# MCP endpoint: http://localhost:8000/mcp  (try it with: npx @modelcontextprotocol/inspector)
```

Hop limit, in two halves:

- **shared_tools_mcp** (`ask_peer_agent`) sends `{hop, max_hops, path, root_session_id, user_id}` to the
  called agent in the A2A message metadata under `agentcore.hops/v1`, with `hop` + 1. It refuses when
  the caller is already at `max_hops`, and never lets a caller raise `max_hops` above its own `MAX_HOPS`.
- **each agent** (`HopHook` in `agent.py`) reads that metadata from the request it is serving and
  writes it into the `hop_context` argument of its own `ask_peer_agent` calls, replacing whatever the
  model put there. A request from a user (no metadata) starts at hop 0 with the agent's own `MAX_HOPS`.

The agent that starts a chain sets its limit, and every agent in that chain follows it. Default is 3
(`var.max_hops`); give one agent more in `local.agents`, e.g. `supervisor = { max_hops = 5 }`.
Terraform sets the mesh's ceiling (`MAX_HOPS_CEILING`) to the highest agent value automatically.

An agent run locally without `REGISTRY_ID` has no tools; with `REGISTRY_ID` it finds the deployed
Gateway in the registry (needs AWS credentials):

```sh
AGENT_NAME=echo AGENT_ENV=local AWS_REGION=eu-central-1 MODEL_ID=eu.anthropic.claude-haiku-5-5 \
  .venv/bin/python agents/echo/agent.py
```

## Deploy order

`infra/envs/dev/main.tf` follows it; Terraform derives the same order from the references:

1. Sonnet application inference profile (`aws_bedrock_inference_profile.sonnet`, copied from the
   `eu.` cross-region profile in `var.sonnet_inference_profile`) and the Agent Registry, in parallel.
2. Gateway, created without targets, with its policy engine attached and its URL in the registry
   record `gateway`.
3. Agents and MCP servers, in parallel. Each agent adds its card to the registry; each MCP server
   adds itself as a Gateway target and adds one Cedar policy per tool in its `mcp.yaml`.

## Gateway

One Gateway per env (`agents-gw-<env>`); each MCP server is a target named `<server>-<env>`, so agents
see tools as `shared-tools-mcp-dev___ask_peer_agent`. `discover_tools()` in `agent.py` connects with SigV4
as the agent's own role (`bedrock-agentcore:InvokeGateway`).

How an agent finds the Gateway: every agent gets only `REGISTRY_ID` (set by `modules/agent`; the
registry is in the agent's own region). The Gateway registers itself in the Agent Registry as an MCP
record named `gateway` (`infra/modules/gateway/registry.tf`, MCP `server.json` with a
`streamable-http` remote), and `discover_gateway_url()` reads the URL from it once per process.

Targets use `listing_mode = "DYNAMIC"`, so a redeployed server's tools appear without a target
sync, and a new target's tools reach every new conversation without redeploying agents. To add an
MCP server: `mcp_servers/<server>/` with its code, Dockerfile and `mcp.yaml`, and one
`module "<server>"` (mcp_server) block in the env with `gateway = local.gateway`.

## Supervisor and progress events

The supervisor is an ordinary agent (same `agent.py` as every other) whose prompt makes it route only:
`search_peer_agents` -> pick the best specialist -> `ask_peer_agent` -> return the answer as is.

Every agent serves A2A through `ProgressA2AExecutor` (`agent.py` section 4): the stock Strands
executor plus DataParts with `"type": "agentcore.progress/v1"`:

| `event` | Sent as | Fields |
|---|---|---|
| `tool_start` | status-update (working) | `agent`, `hop`, `tool`, `tool_use_id` |
| `tool_end` | status-update (working) | same + `status`, `duration_ms` |
| `agent_metrics` | final artifact named `metrics` | `agent`, `hop`, `cycles`, `duration_s`, `tokens`, `latency_ms`, `tools`, `children` |

`shared_tools_mcp` passes each consulted agent's `agent_metrics` back with its answer, so `children`
nests: the supervisor's metrics are a tree of every agent in the request. Tokens are per agent.
Text still streams as the `agent_response` artifact, as before.

## Per-tool whitelist

Each MCP server has an `mcp.yaml` next to its code:

```yaml
tools:
  search_claims: [claims, supervisor]   # agent names = folders under agents/
  disburse_payment: [claims]
  ask_peer_agent: ["*"]                 # every agent in the env
```

`modules/mcp_server/gateway.tf` turns every tool into one Cedar policy in the Gateway's policy engine:

```cedar
permit(
  principal is AgentCore::IamEntity,
  action == AgentCore::Action::"business-tools-dev___disburse_payment",
  resource == AgentCore::Gateway::"<gateway arn>"
)
when { ["arn:aws:sts::<account>:assumed-role/claims-agent-dev-role"].contains(principal.id) };
```

- Anything not permitted is denied: an unlisted tool, or an agent not named for a tool.
- `tools/list` shows each agent only the tools it may call.
- An agent name that is not in `local.agents` fails the plan.
- Role names are part of the identity: never rename `<agent>-agent-<env>-role`.

Roll-out: `whitelist_mode = "LOG_ONLY"` (default) records allow/deny decisions without blocking.
Once the logs show no unexpected denies, set `whitelist_mode = "ENFORCE"` and apply.

## Deploy to dev

```sh
export AWS_PROFILE=<profile>          # the docker push and registry submit steps use it too
                                      # it also needs bedrock-agentcore:InvokeGateway (Cedar policy creation checks it)
terraform -chdir=infra/envs/dev init
terraform -chdir=infra/envs/dev apply

ARN=$(terraform -chdir=infra/envs/dev output -json agents | jq -r .echo.runtime_arn)
REGISTRY=$(terraform -chdir=infra/envs/dev output -raw registry_id)
.venv/bin/python scripts/smoke.py --arn "$ARN" "hello"
.venv/bin/python scripts/search_registry.py "$REGISTRY" "repeat what I say"
```

The image tag is a hash of `agents/<agent>/`. Changing anything in it rebuilds the image and updates the runtime. Changing the card also updates and resubmits the registry record. When nothing has changed, `terraform apply` is a no-op.

## Stage 0 done when

- [ ] `terraform apply` creates the runtime from a clean account
- [ ] `smoke.py --arn` prints the card with the real `https://bedrock-agentcore.eu-central-1.amazonaws.com/runtimes/.../invocations/` URL and an `echo: hello` answer
- [ ] the VS Code extension (region eu-central-1) lists `echo_dev` and streams a reply
- [ ] a second `terraform apply` shows no changes

## Stage 1 done when

- [ ] two or three specialists are ported and each answers in the extension
- [ ] `search_registry.py` with a question like "who can check a claim" returns the right agent first
- [ ] changing a card's description and re-applying updates the record (and it stays APPROVED)

Search quality depends on the card's `description` and `skills`. Write them for someone choosing between agents.

## Adding an agent

Each agent folder is self-contained: all its code is in `agent.py`, it has its own
dependencies, and it is the whole Docker build context. Nothing is shared between agents.

1. Copy `agents/echo/` to `agents/<name>/`. `<name>` uses lowercase letters, digits and `_`.
2. In `agent-card.json`, set `"name"` to `<name>` and write the `description` and `skills`.
3. Put the agent's prompt in `system_prompt.md`, and its model and tools in `agent.py` sections 1 and 3.
   Keep `HopHook` in `hooks=[...]` and serve with `ProgressA2AExecutor`; sections 0, 1 and 4 are
   identical in every agent, so copy them from echo unchanged.
4. Add `<name> = {}` to `local.agents` in `infra/envs/dev/main.tf` and apply.
