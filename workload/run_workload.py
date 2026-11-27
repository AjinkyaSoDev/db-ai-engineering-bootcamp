"""Generate steady background load so Database Hub has real signals to show.

Each engine runs its deliberately inefficient query in a loop:
  * Azure SQL Database: the DATEDIFF checkout query (CPU and logical reads)
  * PostgreSQL: the merchant dashboard query (sequential scans, CPU)
  * Cosmos DB: the cross-partition dashboard query (normalized RU consumption, throttling)

Run it as the facilitator 30-60 minutes before the session and keep it running:

    python workload/run_workload.py --minutes 120
    python workload/run_workload.py --engines pg,cosmos --pg-workers 4
"""
from __future__ import annotations

import argparse
import os
import random
import threading
import time
from collections import defaultdict
from datetime import date, timedelta
from pathlib import Path

from labenv import cosmos_container, load_env, pg_connect, sql_connect

STOP = threading.Event()
STATS: dict[str, dict[str, float]] = defaultdict(lambda: defaultdict(float))
LOCK = threading.Lock()


def record(engine: str, seconds: float, ru: float = 0.0, error: bool = False) -> None:
    with LOCK:
        s = STATS[engine]
        if error:
            s["errors"] += 1
        else:
            s["count"] += 1
            s["seconds"] += seconds
            s["ru"] += ru


def sql_worker(env: dict) -> None:
    conn = None
    while not STOP.is_set():
        try:
            if conn is None:
                conn = sql_connect(env)
                cur = conn.cursor()
                target_day = cur.execute("SELECT TargetDay FROM bootcamp.Scenario WHERE ScenarioId = 1").fetchone()[0]
            day = target_day - timedelta(days=random.choice([0, 0, 0, 1, 2, 3]))
            started = time.perf_counter()
            cur.execute(
                "SELECT /* checkout-lab: workload */ TOP (25) OrderId, CustomerId, OrderedUtc, OrderTotal "
                "FROM bootcamp.CheckoutOrders WHERE Status = 'Paid' AND DATEDIFF(day, OrderedUtc, ?) = 0 "
                "ORDER BY OrderTotal DESC, OrderId DESC",
                day,
            ).fetchall()
            record("sql", time.perf_counter() - started)
        except Exception as exc:  # keep the workload alive through transient failures
            record("sql", 0, error=True)
            print(f"[sql] {type(exc).__name__}: {str(exc)[:120]}")
            conn = None
            time.sleep(5)


def pg_worker(env: dict) -> None:
    conn = None
    while not STOP.is_set():
        try:
            if conn is None:
                conn = pg_connect(env)
            merchant = random.choice([7, 7, 7, *range(1, 21)])
            started = time.perf_counter()
            conn.execute(
                "SELECT /* checkout-lab: pg workload */ payment_id, customer_id, amount, created_at "
                "FROM payments.payment WHERE merchant_id = %s AND status = 'captured' "
                "ORDER BY created_at DESC LIMIT 20",
                (merchant,),
            ).fetchall()
            record("pg", time.perf_counter() - started)
        except Exception as exc:
            record("pg", 0, error=True)
            print(f"[pg] {type(exc).__name__}: {str(exc)[:120]}")
            conn = None
            time.sleep(5)


def cosmos_worker(env: dict, container) -> None:
    scenario_day = date(2026, 11, 24)
    while not STOP.is_set():
        charges: list[float] = []
        try:
            day = (scenario_day - timedelta(days=random.randint(0, 13))).isoformat()
            started = time.perf_counter()
            list(container.query_items(
                query="SELECT TOP 20 c.id, c.customerId, c.total FROM c "
                      "WHERE c.status = 'paid' AND c.orderDay = @day ORDER BY c.total DESC",
                parameters=[{"name": "@day", "value": day}],
                enable_cross_partition_query=True,
                response_hook=lambda h, _r: charges.append(float(h.get("x-ms-request-charge", 0))),
            ))
            record("cosmos", time.perf_counter() - started, ru=sum(charges))
        except Exception as exc:
            record("cosmos", 0, error=True)
            print(f"[cosmos] {type(exc).__name__}: {str(exc)[:120]}")
            time.sleep(5)


def reporter(interval: int) -> None:
    last: dict[str, dict[str, float]] = {}
    while not STOP.wait(interval):
        with LOCK:
            snapshot = {k: dict(v) for k, v in STATS.items()}
        parts = []
        for engine, s in sorted(snapshot.items()):
            prev = last.get(engine, {})
            n = s.get("count", 0) - prev.get("count", 0)
            secs = s.get("seconds", 0) - prev.get("seconds", 0)
            ru = s.get("ru", 0) - prev.get("ru", 0)
            errs = s.get("errors", 0) - prev.get("errors", 0)
            text = f"{engine}: {n / interval:.1f} q/s, avg {1000 * secs / n if n else 0:.0f} ms"
            if engine == "cosmos":
                text += f", {ru / interval:.0f} RU/s"
            if errs:
                text += f", {int(errs)} errors"
            parts.append(text)
        last = snapshot
        print(time.strftime("%H:%M:%S"), " | ".join(parts), flush=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--engines", default="sql,pg,cosmos")
    parser.add_argument("--minutes", type=float, default=60)
    parser.add_argument("--sql-workers", type=int, default=3)
    parser.add_argument("--pg-workers", type=int, default=3)
    parser.add_argument("--cosmos-workers", type=int, default=4)
    parser.add_argument("--report-every", type=int, default=30)
    parser.add_argument("--pid-file", help="Write this process ID to the file (used by scripts/lab-power.ps1)")
    args = parser.parse_args()

    if args.pid_file:
        Path(args.pid_file).write_text(str(os.getpid()), encoding="ascii")

    env = load_env()
    engines = {e.strip() for e in args.engines.split(",") if e.strip()}
    threads: list[threading.Thread] = []
    if "sql" in engines:
        threads += [threading.Thread(target=sql_worker, args=(env,), daemon=True) for _ in range(args.sql_workers)]
    if "pg" in engines:
        threads += [threading.Thread(target=pg_worker, args=(env,), daemon=True) for _ in range(args.pg_workers)]
    if "cosmos" in engines:
        container = cosmos_container(env, "orders")
        threads += [threading.Thread(target=cosmos_worker, args=(env, container), daemon=True)
                    for _ in range(args.cosmos_workers)]
    threads.append(threading.Thread(target=reporter, args=(args.report_every,), daemon=True))
    for t in threads:
        t.start()
    print(f"Workload running for {args.minutes:g} minutes on: {', '.join(sorted(engines))}. Ctrl+C to stop.")
    try:
        STOP.wait(args.minutes * 60)
    except KeyboardInterrupt:
        pass
    STOP.set()
    time.sleep(1)
    if args.pid_file:
        Path(args.pid_file).unlink(missing_ok=True)
    print("Workload stopped.")


if __name__ == "__main__":
    main()
