"""shared_tools_mcp: MCP server that lets any agent find other agents and consult them.

Tools
  search_peer_agents(need)                       -> agents from the Agent Registry, best match first
  ask_peer_agent(agent, question, hop_context)   -> the agent's answer (and its metrics), over A2A

Hop limit: every consult carries a hop context in the A2A message metadata under HOP_KEY.
The server refuses a consult when the caller is already at max_hops, so a chain of
consults can never be longer than max_hops (supervisor -> A -> B -> C for max_hops=3).
max_hops is set by the agent that starts the chain and is the same for every agent in it.

Env
  REGISTRY_ID           Agent Registry to search (required unless LOCAL_PEERS is set)
  AWS_REGION            set by AgentCore Runtime
  MAX_HOPS              hop limit used when the caller sends no hop context (default 3)
  MAX_HOPS_CEILING      highest limit any caller may ask for (default MAX_HOPS); set to the highest
                        max_hops of any agent, e.g. the supervisor's
  ASK_TIMEOUT_SECONDS   how long one consult may take (default 300)
  LOCAL_PEERS           local testing only: "echo=http://localhost:9000/,claims=http://localhost:9001/";
                        replaces the registry and AgentCore with plain HTTP to local agents
"""
import json
import logging
import os
import re
import time
import urllib.request
import uuid
from urllib.parse import unquote

import boto3
from botocore.config import Config as BotoConfig
from mcp.server.fastmcp import FastMCP

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("shared_tools_mcp")

REGION = os.environ.get("AWS_REGION", "eu-central-1")
REGISTRY_ID = os.environ.get("REGISTRY_ID")
DEFAULT_MAX_HOPS = int(os.environ.get("MAX_HOPS", "3"))
MAX_HOPS_CEILING = int(os.environ.get("MAX_HOPS_CEILING", str(DEFAULT_MAX_HOPS)))
ASK_TIMEOUT_SECONDS = int(os.environ.get("ASK_TIMEOUT_SECONDS", "300"))
LOCAL_PEERS = dict(
    pair.split("=", 1) for pair in os.environ.get("LOCAL_PEERS", "").split(",") if "=" in pair
)

HOP_KEY = "agentcore.hops/v1"
CACHE_SECONDS = 300
_RUNTIME_ARN = re.compile(r"arn:aws[a-z-]*:bedrock-agentcore:[a-z0-9-]+:\d{12}:runtime/[A-Za-z0-9_-]+")

if not LOCAL_PEERS and not REGISTRY_ID:
    raise RuntimeError("Set REGISTRY_ID (or LOCAL_PEERS for a local test)")

_registry = boto3.client("agent-registry", region_name=REGION)
_agentcore = boto3.client(
    "bedrock-agentcore",
    region_name=REGION,
    config=BotoConfig(read_timeout=ASK_TIMEOUT_SECONDS, retries={"mode": "adaptive", "max_attempts": 5}),
)

# AgentCore Runtime MCP contract: 0.0.0.0:8000/mcp, stateless streamable HTTP.
mcp = FastMCP("shared_tools_mcp", host="0.0.0.0", stateless_http=True)


# ---------------------------------------------------------------------------
# Registry lookups
# ---------------------------------------------------------------------------

def _summary(name: str, card: dict) -> dict:
    return {
        "agent": name,
        "description": card.get("description", ""),
        "skills": [f"{s.get('name')}: {s.get('description', '')}" for s in card.get("skills", [])],
    }


def _search(need: str, max_results: int, search_type: str = "HYBRID") -> list[tuple[str, dict]]:
    """(record name, card) pairs from the registry, best match first."""
    response = _registry.search_discoverable_registry_records(
        searchQuery=need, registryIds=[REGISTRY_ID], maxResults=max_results, searchType=search_type
    )
    return [
        (record["name"], json.loads(record["descriptors"]["a2aAgentCard"]["data"]))
        for record in response["registryRecords"]
        if record.get("recordType") == "AGENT" and record["descriptors"].get("a2aAgentCard", {}).get("data")
    ]


def _local_cards() -> list[tuple[str, dict]]:
    cards = []
    for name, url in LOCAL_PEERS.items():
        try:
            with urllib.request.urlopen(url.rstrip("/") + "/.well-known/agent-card.json", timeout=10) as r:
                cards.append((name, json.load(r)))
        except OSError as exc:
            logger.warning("local peer %s at %s is not reachable: %s", name, url, exc)
    return cards


_arn_cache: dict[str, tuple[float, str]] = {}


def _runtime_arn(agent: str) -> str:
    """Runtime ARN of an agent, read from the url in its registered card."""
    cached = _arn_cache.get(agent)
    if cached and time.monotonic() - cached[0] < CACHE_SECONDS:
        return cached[1]
    for name, card in _search(agent, max_results=10, search_type="KEYWORD"):
        if name == agent:
            match = _RUNTIME_ARN.search(unquote(card.get("url", "")))
            if not match:
                raise ValueError(f"Agent {agent!r} is registered without an AgentCore runtime URL")
            _arn_cache[agent] = (time.monotonic(), match.group(0))
            return match.group(0)
    raise ValueError(f"No agent named {agent!r}; use search_peer_agents to find agent names")


# ---------------------------------------------------------------------------
# A2A
# ---------------------------------------------------------------------------

def _a2a_request(question: str, hop: dict) -> dict:
    return {
        "jsonrpc": "2.0",
        "id": str(uuid.uuid4()),
        "method": "message/send",
        "params": {
            "message": {
                "role": "user",
                "messageId": str(uuid.uuid4()),
                "parts": [{"kind": "text", "text": question}],
                "metadata": {HOP_KEY: hop},
            }
        },
    }


def _send(agent: str, request: dict) -> dict:
    body = json.dumps(request).encode()
    if LOCAL_PEERS:
        if agent not in LOCAL_PEERS:
            raise ValueError(f"No agent named {agent!r}; known: {', '.join(LOCAL_PEERS)}")
        http_request = urllib.request.Request(
            LOCAL_PEERS[agent], data=body, headers={"Content-Type": "application/json"}
        )
        with urllib.request.urlopen(http_request, timeout=ASK_TIMEOUT_SECONDS) as r:
            return json.load(r)
    response = _agentcore.invoke_agent_runtime(
        agentRuntimeArn=_runtime_arn(agent),
        runtimeSessionId=str(uuid.uuid4()),  # a fresh session per consult; needs >= 33 chars
        contentType="application/json",
        accept="application/json",
        payload=body,
    )
    return json.loads(response["response"].read())


def _answer(agent: str, response: dict) -> tuple[str, dict | None]:
    """The agent's text answer, and the metrics its executor attached (if any)."""
    if "error" in response:
        raise RuntimeError(f"{agent} returned an error: {response['error'].get('message', response['error'])}")
    result = response.get("result", {})
    state = result.get("status", {}).get("state")
    if state in ("failed", "rejected", "canceled"):
        raise RuntimeError(f"{agent} could not answer (task {state})")
    parts = [p for a in result.get("artifacts", []) for p in a.get("parts", [])] or result.get("parts", [])
    text = "".join(p.get("text", "") for p in parts if p.get("kind") == "text")
    metrics = next(
        (p["data"] for p in parts if p.get("kind") == "data" and p.get("data", {}).get("event") == "agent_metrics"),
        None,
    )
    return text, metrics


# ---------------------------------------------------------------------------
# Tools
# ---------------------------------------------------------------------------

@mcp.tool()
def search_peer_agents(need: str, max_results: int = 5) -> list[dict]:
    """Find other agents that can help with a need, best match first.

    Args:
        need: What you need help with, in plain language, e.g. "check the status of an insurance claim".
        max_results: How many agents to return (1-10).
    """
    max_results = max(1, min(max_results, 10))
    pairs = _local_cards()[:max_results] if LOCAL_PEERS else _search(need, max_results)
    return [_summary(name, card) for name, card in pairs]


@mcp.tool()
def ask_peer_agent(agent: str, question: str, hop_context: dict | None = None) -> dict:
    """Ask another agent a question and get its answer. Find agent names with search_peer_agents first.

    The other agent starts with no knowledge of your conversation, so make the question self-contained.
    If the consult is refused because the hop limit is reached, answer with what you have.

    Args:
        agent: The agent's name exactly as search_peer_agents returned it.
        question: A complete, self-contained question.
        hop_context: Leave empty; the platform fills it in.
    """
    hop_context = hop_context or {}
    hop = int(hop_context.get("hop", 0))
    # The agent that starts a chain sets its limit (its own MAX_HOPS); never above the ceiling.
    max_hops = min(int(hop_context.get("max_hops", DEFAULT_MAX_HOPS)), MAX_HOPS_CEILING)
    path = list(hop_context.get("path", []))
    if hop >= max_hops:
        raise RuntimeError(
            f"Hop limit reached ({hop}/{max_hops}, path {' -> '.join(path) or '(start)'}): "
            f"{agent} cannot be consulted. Answer with what you have."
        )

    child_hop = {
        "hop": hop + 1,
        "max_hops": max_hops,
        "path": [*path, agent],
        "root_session_id": hop_context.get("root_session_id"),
        "user_id": hop_context.get("user_id"),
    }
    started = time.monotonic()
    answer, metrics = _answer(agent, _send(agent, _a2a_request(question, child_hop)))
    logger.info("consulted %s at hop %d in %.1fs", agent, hop + 1, time.monotonic() - started)
    return {"agent": agent, "answer": answer, "hop": hop + 1, "metrics": metrics}


if __name__ == "__main__":
    mcp.run(transport="streamable-http")
