"""Check that the lab is ready and that participant permissions behave as intended.

    python scripts/smoke_test.py                   # full participant checks on every engine
    python scripts/smoke_test.py --quick           # connectivity and seed checks only
    python scripts/smoke_test.py --only pg,cosmos

Runs as the facilitator. SQL checks impersonate the lab_probe database user (EXECUTE AS) and
PostgreSQL checks switch to the lab_participant role (SET ROLE), so they exercise exactly the
grants participants receive. The first Azure SQL login also resumes a paused serverless database.
Exits with a non-zero code if any check fails.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "workload"))
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "cosmosdb"))
from labenv import cosmos_container, load_env, pg_connect, sql_connect  # noqa: E402
from run_sql import split_pg, split_tsql  # noqa: E402

FAILURES: list[str] = []


def check(name: str, fn, *args) -> bool:
    try:
        detail = fn(*args)
    except Exception as exc:  # report every failure, then exit non-zero
        FAILURES.append(name)
        message = " ".join(str(exc).split())[:300]
        print(f"FAIL  {name}: {type(exc).__name__}: {message}", flush=True)
        return False
    print(f"PASS  {name}" + (f": {detail}" if detail else ""), flush=True)
    return True


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8-sig")


# ---------------------------------------------------------------- Azure SQL Database
def sql_run_file(cur, path: str) -> list[tuple[list[str], list]]:
    results = []
    for batch in split_tsql(read(path)):
        cur.execute(batch)
        while True:
            if cur.description:
                results.append(([c[0] for c in cur.description], cur.fetchall()))
            if not cur.nextset():
                break
    return results


def sql_ready(env: dict) -> str:
    cur = sql_connect(env).cursor()
    orders = cur.execute("SELECT COUNT_BIG(*) FROM bootcamp.CheckoutOrders").fetchone()[0]
    query_store = cur.execute("SELECT actual_state_desc FROM sys.database_query_store_options").fetchone()[0]
    if not orders:
        raise RuntimeError("bootcamp.CheckoutOrders is empty; run scripts/setup_lab.py")
    return f"{orders:,} orders, Query Store {query_store}"


def sql_participant(env: dict) -> None:
    cur = sql_connect(env).cursor()
    cur.execute("EXECUTE AS USER = 'lab_probe';")

    def baseline() -> str:
        rows = sql_run_file(cur, "sql/01-baseline.sql")[-1][1]
        if len(rows) != 25:
            raise AssertionError(f"expected 25 rows, got {len(rows)}")
        return "25 orders"

    def diagnose() -> str:
        return f"{len(sql_run_file(cur, 'sql/02-diagnose.sql')[-1][1])} Query Store rows"

    def prove() -> str:
        verdict = str(sql_run_file(cur, "sql/03-optimize-and-prove.sql")[-1][1][0][0])
        if not verdict.startswith("PASS"):
            raise AssertionError(verdict)
        return verdict

    def read_only() -> str:
        try:
            cur.execute("CREATE TABLE bootcamp.smoke_probe (i int);")
        except Exception as exc:
            if "permission" in str(exc).lower():
                return "CREATE TABLE is denied"
            raise
        cur.execute("DROP TABLE bootcamp.smoke_probe;")
        raise AssertionError("participants can create tables")

    try:
        check("SQL as participant: 01-baseline.sql", baseline)
        check("SQL as participant: 02-diagnose.sql", diagnose)
        check("SQL as participant: 03-optimize-and-prove.sql", prove)
        check("SQL as participant: read-only", read_only)
    finally:
        cur.execute("REVERT;")


# ---------------------------------------------------------------- PostgreSQL
def pg_ready(env: dict) -> str:
    payments = pg_connect(env).execute("SELECT count(*) FROM payments.payment").fetchone()[0]
    if not payments:
        raise RuntimeError("payments.payment is empty; run scripts/setup_lab.py")
    return f"{payments:,} payments"


def pg_participant(env: dict) -> None:
    import psycopg

    conn = pg_connect(env)
    conn.execute("SET ROLE lab_participant")

    def run_file(path: str) -> list[str]:
        plans = []
        for statement in split_pg(read(path)):
            cur = conn.execute(statement)
            rows = cur.fetchall() if cur.description else []
            if statement.lstrip().upper().startswith("EXPLAIN"):
                plans.append("\n".join(str(r[0]) for r in rows))
        return plans

    def investigate() -> str:
        plan = run_file("postgresql/01-investigate.sql")[0]
        match = re.search(r"Execution Time: ([\d.]+) ms", plan)
        return f"baseline executes in {match.group(1)} ms" if match else "ok"

    def what_if() -> str:
        # hypopg names its indexes like <13474>btree_payments_payment_merchant_id_status_created_at
        if not any("btree_" in plan for plan in run_file("postgresql/02-what-if-index.sql")):
            raise AssertionError("the planner did not use the hypothetical index")
        return "the planner uses the hypothetical index"

    def read_only() -> str:
        try:
            conn.execute("CREATE INDEX smoke_probe ON payments.payment (amount)")
        except psycopg.errors.InsufficientPrivilege:
            return "CREATE INDEX is denied"
        conn.execute("DROP INDEX payments.smoke_probe")
        raise AssertionError("participants can create indexes")

    check("PostgreSQL as participant: 01-investigate.sql", investigate)
    check("PostgreSQL as participant: 02-what-if-index.sql", what_if)
    check("PostgreSQL as participant: read-only", read_only)


# ---------------------------------------------------------------- Cosmos DB
def cosmos_ready(env: dict) -> str:
    counts = {}
    for name in ("orders", "orders_tuned"):
        items = cosmos_container(env, name).query_items("SELECT VALUE COUNT(1) FROM c", enable_cross_partition_query=True)
        counts[name] = sum(items)
    if not counts["orders"] or counts["orders"] != counts["orders_tuned"]:
        raise RuntimeError(f"containers are empty or differ {counts}; run scripts/setup_lab.py")
    return f"{counts['orders']:,} orders in each container"


def cosmos_tracks(env: dict) -> str:
    import measure

    baseline = measure.run(measure.VARIANTS[0], env)
    rewritten = measure.run(measure.VARIANTS[2], env)
    totals = [row["total"] for row in baseline["rows"]]
    if len(totals) != 20 or totals != [row["total"] for row in rewritten["rows"]]:
        raise AssertionError("the rewritten query returns different orders")
    if rewritten["ru"] >= baseline["ru"]:
        raise AssertionError(f"the rewrite did not lower the request charge ({baseline['ru']} -> {rewritten['ru']} RU)")
    return f"{baseline['ru']} RU -> {rewritten['ru']} RU for the same 20 orders"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--quick", action="store_true", help="Only check connectivity and seed data")
    parser.add_argument("--only", default="sql,pg,cosmos", help="Comma-separated engines: sql, pg, cosmos")
    args = parser.parse_args()
    engines = {e.strip() for e in args.only.split(",") if e.strip()}

    env = load_env()
    if "sql" in engines and check("SQL: connect and seed", sql_ready, env) and not args.quick:
        sql_participant(env)
    if "pg" in engines and check("PostgreSQL: connect and seed", pg_ready, env) and not args.quick:
        pg_participant(env)
    if "cosmos" in engines and check("Cosmos DB: connect and seed", cosmos_ready, env) and not args.quick:
        check("Cosmos DB: rewrite lowers RU, same result", cosmos_tracks, env)

    if FAILURES:
        print(f"\n{len(FAILURES)} check(s) failed: {', '.join(FAILURES)}")
        sys.exit(1)
    print("\nAll checks passed.")


if __name__ == "__main__":
    main()
