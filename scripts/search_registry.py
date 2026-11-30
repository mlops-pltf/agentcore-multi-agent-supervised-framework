"""Search the Agent Registry the way an agent will: plain-language need in, ranked agents out.

    python scripts/search_registry.py <registry-id> "who can check a claim"

The registry id is `terraform -chdir=infra/envs/dev output -raw registry_id`.
Only APPROVED records are returned.
"""
import argparse
import json
import sys

import boto3


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("registry_id")
    parser.add_argument("query")
    parser.add_argument("--region", default="eu-central-1")
    parser.add_argument("--max", type=int, default=5)
    args = parser.parse_args()

    client = boto3.client("agent-registry", region_name=args.region)
    response = client.search_discoverable_registry_records(
        searchQuery=args.query, registryIds=[args.registry_id], maxResults=args.max
    )
    records = response["registryRecords"]
    if not records:
        print("no matches (records must be APPROVED to be searchable)")
        return 1
    for rank, record in enumerate(records, 1):
        card = json.loads(record["descriptors"].get("a2aAgentCard", {}).get("data") or "{}")
        print(f"{rank}. {record['name']}  [{record['status']}]")
        print(f"   {record.get('description', '')}")
        print(f"   {card.get('url', '(no url)')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
