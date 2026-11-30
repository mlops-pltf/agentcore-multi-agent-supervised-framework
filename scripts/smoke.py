"""Smoke-test an A2A agent: fetch its card, then send one message (message/send).

Local (agent started with `python agents/<agent>/agent.py`):
    python scripts/smoke.py --local http://localhost:9000/ "hello"

Deployed (uses your AWS profile; ARN from `terraform output`):
    python scripts/smoke.py --arn arn:aws:bedrock-agentcore:eu-central-1:...:runtime/echo_dev-XXXX "hello"
"""
import argparse
import json
import sys
import urllib.request
import uuid


def a2a_request(text: str) -> dict:
    return {
        "jsonrpc": "2.0",
        "id": str(uuid.uuid4()),
        "method": "message/send",
        "params": {
            "message": {
                "role": "user",
                "messageId": str(uuid.uuid4()),
                "parts": [{"kind": "text", "text": text}],
            }
        },
    }


def answer_text(response: dict) -> str:
    if "error" in response:
        return f"ERROR {response['error']}"
    result = response.get("result", {})
    state = result.get("status", {}).get("state")
    if state in ("failed", "rejected", "canceled"):
        return f"ERROR task {state}: {json.dumps(result['status'].get('message'), default=str)} (see the agent's logs)"
    parts =[p for a in result.get("artifacts", []) for p in a.get("parts", [])]
    parts = parts or result.get("parts", [])  # a plain Message instead of a Task
    return "".join(p.get("text", "") for p in parts if p.get("kind") == "text")


def run_local(url: str, text: str) -> dict:
    url = url.rstrip("/") + "/"
    with urllib.request.urlopen(url + ".well-known/agent-card.json", timeout=10) as r:
        print("card:", json.dumps(json.load(r), indent=2))
    request = urllib.request.Request(
        url, data=json.dumps(a2a_request(text)).encode(), headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(request, timeout=300) as r:
        return json.load(r)


def run_deployed(arn: str, text: str) -> dict:
    import boto3

    region = arn.split(":")[3]
    client = boto3.client("bedrock-agentcore", region_name=region)
    card = client.get_agent_card(agentRuntimeArn=arn)["agentCard"]
    print("card:", json.dumps(card, indent=2, default=str))
    response = client.invoke_agent_runtime(
        agentRuntimeArn=arn,
        runtimeSessionId=str(uuid.uuid4()),  # 36 chars; the runtime needs at least 33
        contentType="application/json",
        accept="application/json",
        payload=json.dumps(a2a_request(text)).encode(),
    )
    return json.loads(response["response"].read())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--local", metavar="URL")
    target.add_argument("--arn")
    parser.add_argument("text", nargs="?", default="hello")
    args = parser.parse_args()

    response = run_local(args.local, args.text) if args.local else run_deployed(args.arn, args.text)
    answer = answer_text(response)
    print("answer:", answer)
    return 1 if answer.startswith("ERROR") or not answer else 0


if __name__ == "__main__":
    sys.exit(main())
