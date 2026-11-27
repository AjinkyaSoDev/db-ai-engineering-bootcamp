"""Measure request charge (RU) and index usage for each Cosmos DB query variant.

Read-only; works with Cosmos DB Built-in Data Reader. Participants use it to verify a fix
instead of trusting a suggestion.

    python cosmosdb/measure.py               # all variants
    python cosmosdb/measure.py --variant 1   # one variant
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "workload"))
from labenv import cosmos_container, load_env  # noqa: E402

DAY = "2026-11-24"

VARIANTS = [
    {
        "label": "1. Baseline: dashboard query on 'orders' (default indexing)",
        "container": "orders",
        "query": "SELECT TOP 20 c.id, c.customerId, c.total FROM c "
                 "WHERE c.status = 'paid' AND c.orderDay = @day ORDER BY c.total DESC",
    },
    {
        "label": "2. Same query on 'orders_tuned' (composite index exists)",
        "container": "orders_tuned",
        "query": "SELECT TOP 20 c.id, c.customerId, c.total FROM c "
                 "WHERE c.status = 'paid' AND c.orderDay = @day ORDER BY c.total DESC",
    },
    {
        "label": "3. Rewritten ORDER BY on 'orders_tuned' (matches the composite index)",
        "container": "orders_tuned",
        "query": "SELECT TOP 20 c.id, c.customerId, c.total FROM c "
                 "WHERE c.status = 'paid' AND c.orderDay = @day "
                 "ORDER BY c.status ASC, c.orderDay ASC, c.total DESC",
    },
    {
        "label": "4. Contrast: one customer's history (single partition)",
        "container": "orders",
        "query": "SELECT TOP 20 c.id, c.orderDay, c.total FROM c "
                 "WHERE c.customerId = 'cust-00042' ORDER BY c.orderedAt DESC",
        "partition_key": "cust-00042",
    },
]


def run(variant: dict, env: dict) -> dict:
    container = cosmos_container(env, variant["container"])
    charges: list[float] = []
    headers: dict = {}

    def hook(response_headers, _results):
        charges.append(float(response_headers.get("x-ms-request-charge", 0)))
        headers.update(response_headers)

    kwargs = {
        "query": variant["query"],
        "parameters": [{"name": "@day", "value": DAY}],
        "populate_query_metrics": True,
        "populate_index_metrics": True,
        "response_hook": hook,
    }
    if "partition_key" in variant:
        kwargs["partition_key"] = variant["partition_key"]
    else:
        kwargs["enable_cross_partition_query"] = True
    rows = list(container.query_items(**kwargs))
    index_info = headers.get("x-ms-cosmos-index-utilization")
    if isinstance(index_info, str):
        import base64
        import json

        try:
            index_info = json.loads(base64.b64decode(index_info))
        except ValueError:
            pass
    return {"rows": rows, "ru": round(sum(charges), 2), "pages": len(charges), "index": index_info}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variant", type=int, choices=range(1, len(VARIANTS) + 1))
    args = parser.parse_args()
    env = load_env()
    results = {}
    for i, variant in enumerate(VARIANTS, start=1):
        if args.variant and args.variant != i:
            continue
        r = run(variant, env)
        results[i] = r
        print(f"\n{variant['label']}\n  RU: {r['ru']}   pages: {r['pages']}   rows: {len(r['rows'])}")
        if r["index"]:
            for key in ("UtilizedSingleIndexes", "PotentialSingleIndexes",
                        "UtilizedCompositeIndexes", "PotentialCompositeIndexes"):
                entries = r["index"].get(key) if isinstance(r["index"], dict) else None
                if entries:
                    print(f"  {key}: {entries}")
    if {1, 3}.issubset(results):
        totals_1 = [x["total"] for x in results[1]["rows"]]
        totals_3 = [x["total"] for x in results[3]["rows"]]
        ids_match = {x["id"] for x in results[1]["rows"]} == {x["id"] for x in results[3]["rows"]}
        verdict = "PASS" if totals_1 == totals_3 and len(totals_1) == 20 else "FAIL"
        note = "" if ids_match else " (ids differ only where totals tie at the boundary)"
        print(f"\nCorrectness, variant 1 vs 3 (same 20 totals in the same order): {verdict}{note}")


if __name__ == "__main__":
    main()
