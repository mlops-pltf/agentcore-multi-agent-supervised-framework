"""supervisor agent: finds the right specialist for each request and hands it over. It does no planning or domain work."""
import functools
import json
import os
import time
from dataclasses import dataclass
from pathlib import Path

import boto3
import httpx
from a2a.types import AgentCard, DataPart, Part, TaskState
from bedrock_agentcore.runtime import serve_a2a
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest
from strands import Agent
from strands.hooks import BeforeToolCallEvent, HookProvider, HookRegistry
from strands.models import BedrockModel
from strands.multiagent.a2a.executor import StrandsA2AExecutor
from strands.tools.mcp import MCPClient

HERE = Path(__file__).parent


# 0. Config
# Terraform sets these env vars on the runtime (infra/modules/agent); export them for a local run.
@dataclass(frozen=True)
class Config:
    agent_name: str  # logical name, same as the agent folder and "name" in agent-card.json
    env: str
    region: str
    model_id: str
    max_hops: int
    gateway_url: str | None  # MCP Gateway with the shared tools; if unset, looked up in the registry
    registry_id: str | None  # Agent Registry with the gateway's record; unset (and no GATEWAY_URL) = no tools
    registry_region: str


def _required(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        raise RuntimeError(f"Environment variable {name} is not set")
    return value


def load_config() -> Config:
    return Config(
        agent_name=_required("AGENT_NAME"),
        env=_required("AGENT_ENV"),
        # AgentCore Runtime sets AWS_REGION in the container.
        region=os.environ.get("AWS_REGION") or _required("AWS_DEFAULT_REGION"),
        model_id=_required("MODEL_ID"),
        max_hops=int(os.environ.get("MAX_HOPS", "3")),
        gateway_url=os.environ.get("GATEWAY_URL"),
        registry_id=os.environ.get("REGISTRY_ID"),
        registry_region=os.environ.get("REGISTRY_REGION") or os.environ.get("AWS_REGION") or "",
    )


CFG = load_config()


# 1. Tool discovery
class GatewaySigV4(httpx.Auth):
    """Signs each request to the Gateway with this agent's AWS credentials (its execution role)."""

    requires_request_body = True

    def auth_flow(self, request: httpx.Request):
        credentials = boto3.Session().get_credentials().get_frozen_credentials()
        signed = AWSRequest(
            method=request.method,
            url=str(request.url),
            data=request.content,
            headers={"Content-Type": request.headers.get("Content-Type", "application/json")},
        )
        SigV4Auth(credentials, "bedrock-agentcore", CFG.region).add_auth(signed)
        request.headers.update(dict(signed.headers))
        yield request


GATEWAY_RECORD = "gateway"  # the gateway's MCP record in the registry (infra/modules/gateway/registry.tf)


@functools.cache  # once per process; a failed lookup is not cached, so the next agent retries
def discover_gateway_url() -> str:
    """The gateway's MCP URL, from its record in the Agent Registry."""
    registry = boto3.client("agent-registry", region_name=CFG.registry_region)
    records = registry.search_discoverable_registry_records(
        searchQuery=GATEWAY_RECORD, registryIds=[CFG.registry_id], searchType="KEYWORD", maxResults=10
    )["registryRecords"]
    for record in records:
        if record["name"] == GATEWAY_RECORD and record.get("recordType") == "MCP":
            server = json.loads(record["descriptors"]["mcpServer"]["data"])  # MCP server.json
            for remote in server.get("remotes", []):
                if remote.get("type") == "streamable-http":
                    return remote["url"]
    raise RuntimeError(f"No approved MCP record {GATEWAY_RECORD!r} with a streamable-http URL in registry {CFG.registry_id}")


def discover_tools() -> list:
    # The Gateway lists only the tools this agent may call (Cedar whitelist, Stage 3).
    if CFG.gateway_url:
        url = CFG.gateway_url
    elif CFG.registry_id:
        url = discover_gateway_url()
    else:
        return []
    return [MCPClient(url=url, auth_provider=GatewaySigV4())]


# 2. System prompt building
def build_system_prompt() -> str:
    template = (HERE / "system_prompt.md").read_text()
    return template.format(agent_name=CFG.agent_name, max_hops=CFG.max_hops)


# 3. Agent creation
HOP_KEY = "agentcore.hops/v1"  # A2A message metadata key, shared with the agent_mesh MCP server
ASK_TOOL = "ask_peer_agent"


def incoming_hop_context(invocation_state: dict) -> dict:
    """Hop context of the request being served: the caller's, or a fresh one if a user called us."""
    request = invocation_state.get("a2a_request_context")
    message = getattr(request, "message", None)
    received = (getattr(message, "metadata", None) or {}).get(HOP_KEY)
    if received:
        return received
    return {
        "hop": 0,
        "max_hops": CFG.max_hops,
        "path": [CFG.agent_name],
        "root_session_id": getattr(request, "context_id", None),
        "user_id": None,
    }


class HopHook(HookProvider):
    """Writes the current hop context into every ask_peer_agent call; the model never sets it.

    The agent_mesh server uses it to refuse consults past max_hops.
    """

    def register_hooks(self, registry: HookRegistry, **kwargs) -> None:
        registry.add_callback(BeforeToolCallEvent, self.before_tool_call)

    def before_tool_call(self, event: BeforeToolCallEvent) -> None:
        # Through the Gateway the tool is named "<target>___ask_peer_agent".
        if event.tool_use["name"].split("___")[-1] == ASK_TOOL:
            event.tool_use["input"]["hop_context"] = incoming_hop_context(event.invocation_state)


def create_agent(_context_id: str) -> Agent:
    return Agent(
        name=CFG.agent_name,
        model=BedrockModel(model_id=CFG.model_id, region_name=CFG.region),
        system_prompt=build_system_prompt(),
        tools=discover_tools(),
        hooks=[HopHook()],
    )


# 4. Invocation
PROGRESS_TYPE = "agentcore.progress/v1"  # DataPart "type" the VS Code extension renders


class ProgressA2AExecutor(StrandsA2AExecutor):
    """The stock Strands A2A executor (streams text), plus progress the extension can render:

    - tool_start / tool_end as status updates while the agent works
    - one final "metrics" artifact: tokens, latency, cycles, per-tool stats, and the metrics of
      every agent consulted through ask_peer_agent (nested, so the supervisor returns a tree)

    It overrides private methods of StrandsA2AExecutor; re-check them when upgrading strands-agents.
    """

    async def _stream_agent(self, agent, prompt, invocation_state, updater, stream_state):
        updater.progress = {  # per request; the updater object lives for one request
            "hop": incoming_hop_context(invocation_state)["hop"],
            "started": {},  # toolUseId -> (tool name, start time)
            "children": [],  # metrics returned by consulted agents
        }
        await super()._stream_agent(agent, prompt, invocation_state, updater, stream_state)

    async def _handle_streaming_event(self, event, updater, stream_state):
        await super()._handle_streaming_event(event, updater, stream_state)
        message = event.get("message")
        if not message:
            return
        for block in message["content"]:
            if "toolUse" in block:  # the model asked for a tool
                use = block["toolUse"]
                updater.progress["started"][use["toolUseId"]] = (use["name"], time.monotonic())
                await self._send_progress(updater, "tool_start", tool=use["name"], tool_use_id=use["toolUseId"])
            elif "toolResult" in block:  # the tool finished
                result = block["toolResult"]
                name, started = updater.progress["started"].pop(result["toolUseId"], ("?", time.monotonic()))
                await self._send_progress(
                    updater, "tool_end", tool=name, tool_use_id=result["toolUseId"], status=result.get("status"),
                    duration_ms=round((time.monotonic() - started) * 1000),
                )
                if name.split("___")[-1] == ASK_TOOL:
                    updater.progress["children"].extend(_child_metrics(result))

    async def _handle_agent_result(self, result, updater, stream_state):
        if result is not None:
            summary = result.metrics.get_summary()
            metrics = {
                "type": PROGRESS_TYPE,
                "event": "agent_metrics",
                "agent": CFG.agent_name,
                "hop": updater.progress["hop"],
                "cycles": summary["total_cycles"],
                "duration_s": round(summary["total_duration"], 3),
                "tokens": summary["accumulated_usage"],
                "latency_ms": summary["accumulated_metrics"].get("latencyMs"),
                "tools": {name: t["execution_stats"] for name, t in summary["tool_usage"].items()},
                "children": updater.progress["children"],
            }
            await updater.add_artifact([Part(root=DataPart(data=metrics))], name="metrics")
        await super()._handle_agent_result(result, updater, stream_state)  # final text + complete

    async def _send_progress(self, updater, event: str, **fields) -> None:
        data = {"type": PROGRESS_TYPE, "event": event, "agent": CFG.agent_name, "hop": updater.progress["hop"], **fields}
        await updater.update_status(TaskState.working, updater.new_agent_message([Part(root=DataPart(data=data))]))


def _child_metrics(tool_result: dict) -> list[dict]:
    """Metrics of the consulted agent, which agent_mesh returns next to its answer."""
    for content in tool_result.get("content", []):
        try:
            metrics = json.loads(content.get("text", "")).get("metrics")
        except (ValueError, AttributeError):
            continue
        if metrics:
            return [metrics]
    return []


def load_agent_card() -> AgentCard:
    # The card's "url" stays a localhost placeholder in the file. When deployed, AgentCore Runtime
    # sets AGENTCORE_RUNTIME_URL and serve_a2a() rewrites the url with it, so one file fits every env.
    data = json.loads((HERE / "agent-card.json").read_text())
    if data.get("name") != CFG.agent_name:
        raise ValueError(f"agent-card.json name {data.get('name')!r} does not match AGENT_NAME {CFG.agent_name!r}")
    return AgentCard.model_validate(data)


if __name__ == "__main__":
    serve_a2a(
        ProgressA2AExecutor(agent_factory=create_agent, enable_a2a_compliant_streaming=True),
        agent_card=load_agent_card(),
    )
