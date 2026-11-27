"""Seed both Cosmos DB containers (orders and orders_tuned) with identical synthetic orders.

Run as the facilitator (Cosmos DB Built-in Data Contributor). The script temporarily raises
container throughput for fast loading and restores it afterwards, using the Azure CLI.
scripts/setup_lab.py calls it automatically when the containers are empty.

    python cosmosdb/facilitator/seed.py --orders 100000
"""
from __future__ import annotations

import argparse
import asyncio
import json
import random
import subprocess
import sys
import time
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "workload"))
from labenv import load_env  # noqa: E402

SCENARIO_DAY = date(2026, 11, 24)  # Referenced by the lab guide and queries.
DAYS = 90
CUSTOMERS = 20_000
STATUSES = ["paid"] * 7 + ["shipped"] * 2 + ["cancelled"]
SKUS = [f"SKU-{n:04d}" for n in range(1, 401)]


def make_order(n: int, rng: random.Random) -> dict:
    day = SCENARIO_DAY - timedelta(days=n % DAYS)
    ordered_at = datetime.combine(day, datetime.min.time(), tzinfo=timezone.utc) + timedelta(
        seconds=(n * 7919) % 86_400
    )
    lines = [
        {"sku": rng.choice(SKUS), "qty": rng.randint(1, 4), "price": round(rng.uniform(4, 180), 2)}
        for _ in range(rng.randint(1, 5))
    ]
    return {
        "id": f"order-{n:07d}",
        "customerId": f"cust-{(n * 7) % CUSTOMERS:05d}",
        "status": STATUSES[n % len(STATUSES)],
        "orderDay": day.isoformat(),
        "orderedAt": ordered_at.isoformat(),
        "total": round(sum(l["qty"] * l["price"] for l in lines), 2),
        "currency": "EUR",
        "channel": rng.choice(["web", "app", "store"]),
        "lines": lines,
    }


def set_throughput(env: dict, container: str, rus: int) -> None:
    subprocess.run(
        [
            "az", "cosmosdb", "sql", "container", "throughput", "update",
            "-g", env["RESOURCE_GROUP"], "-a", env["COSMOS_ACCOUNT"], "-d", env.get("COSMOS_DATABASE", "checkout"),
            "-n", container, "--throughput", str(rus), "-o", "none",
        ],
        check=True,
        shell=(sys.platform == "win32"),
    )


async def load(env: dict, container_name: str, count: int, concurrency: int) -> None:
    from azure.cosmos.aio import CosmosClient
    from azure.identity.aio import DefaultAzureCredential

    async with DefaultAzureCredential(exclude_interactive_browser_credential=True) as cred:
        async with CosmosClient(env["COSMOS_ENDPOINT"], credential=cred) as client:
            container = client.get_database_client(env.get("COSMOS_DATABASE", "checkout")).get_container_client(
                container_name
            )
            queue: asyncio.Queue[int] = asyncio.Queue()
            for n in range(count):
                queue.put_nowait(n)
            done = 0
            started = time.perf_counter()

            async def worker() -> None:
                nonlocal done
                rng = random.Random()
                while True:
                    try:
                        n = queue.get_nowait()
                    except asyncio.QueueEmpty:
                        return
                    rng.seed(n)
                    await container.upsert_item(make_order(n, rng))
                    done += 1
                    if done % 10_000 == 0:
                        rate = done / (time.perf_counter() - started)
                        print(f"  {container_name}: {done:,}/{count:,} ({rate:,.0f}/s)", flush=True)

            await asyncio.gather(*(worker() for _ in range(concurrency)))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--orders", type=int, default=100_000)
    parser.add_argument("--load-rus", type=int, default=10_000)
    parser.add_argument("--run-rus", type=int, default=400)
    parser.add_argument("--concurrency", type=int, default=128)
    args = parser.parse_args()

    env = load_env()
    for name in ("orders", "orders_tuned"):
        print(f"Raising {name} to {args.load_rus} RU/s for loading")
        set_throughput(env, name, args.load_rus)
        try:
            asyncio.run(load(env, name, args.orders, args.concurrency))
        finally:
            print(f"Restoring {name} to {args.run_rus} RU/s")
            set_throughput(env, name, args.run_rus)
    print(json.dumps({"orders": args.orders, "scenarioDay": SCENARIO_DAY.isoformat()}))


if __name__ == "__main__":
    main()
