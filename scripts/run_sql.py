"""Run a lab .sql file against Azure SQL Database or PostgreSQL with Microsoft Entra auth.

Facilitators use it to seed and configure the lab; it is also handy for rehearsing participant
scripts under participant permissions.

    python scripts/run_sql.py --engine sql --file sql/facilitator/00-setup.sql
    python scripts/run_sql.py --engine pg  --file postgresql/facilitator/00-setup.sql
    python scripts/run_sql.py --engine sql --file sql/01-baseline.sql --as-participant
    python scripts/run_sql.py --engine sql --file sql/facilitator/02-grant-participants.sql \
        --var ParticipantGroup="DB AI Bootcamp Participants"

T-SQL files are split on GO. PostgreSQL files are split into single statements (dollar quotes and
comments are respected) and psql meta-commands such as \\set are skipped, so statements like
CREATE INDEX CONCURRENTLY run outside a transaction.
"""
from __future__ import annotations

import argparse
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "workload"))
from labenv import load_env, pg_connect, sql_connect  # noqa: E402

PARTICIPANT_PROBE_SQL = "lab_probe"         # database user WITHOUT LOGIN in lab_participant
PARTICIPANT_ROLE_PG = "lab_participant"      # NOLOGIN role granted to the participant group


def substitute(text: str, variables: dict[str, str]) -> str:
    for key, value in variables.items():
        text = text.replace(f"$({key})", value)
    missing = sorted(set(re.findall(r"\$\((\w+)\)", text)))
    if missing:
        raise SystemExit(f"Missing --var for: {', '.join(missing)}")
    return text


def split_tsql(text: str) -> list[str]:
    batches, current = [], []
    for line in text.splitlines():
        if re.fullmatch(r"\s*GO\s*", line, flags=re.IGNORECASE):
            batches.append("\n".join(current))
            current = []
        else:
            current.append(line)
    batches.append("\n".join(current))
    return [b for b in batches if b.strip()]


def split_pg(text: str) -> list[str]:
    statements, buf, i, n = [], [], 0, len(text)
    dollar_tag = None
    in_single = False
    while i < n:
        ch = text[i]
        if dollar_tag:
            if text.startswith(dollar_tag, i):
                buf.append(dollar_tag)
                i += len(dollar_tag)
                dollar_tag = None
                continue
            buf.append(ch)
            i += 1
            continue
        if in_single:
            buf.append(ch)
            if ch == "'":
                in_single = False
            i += 1
            continue
        if ch == "'":
            in_single = True
            buf.append(ch)
            i += 1
            continue
        if text.startswith("--", i):
            end = text.find("\n", i)
            i = n if end == -1 else end
            continue
        if ch == "\\" and (i == 0 or text[i - 1] == "\n"):
            end = text.find("\n", i)  # psql meta-command, e.g. \set ON_ERROR_STOP on
            i = n if end == -1 else end
            continue
        m = re.match(r"\$[A-Za-z_]*\$", text[i:])
        if m:
            dollar_tag = m.group(0)
            buf.append(dollar_tag)
            i += len(dollar_tag)
            continue
        if ch == ";":
            statement = "".join(buf).strip()
            if statement:
                statements.append(statement)
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1
    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements


def print_rows(columns: list[str], rows: list) -> None:
    if not columns:
        return
    print(" | ".join(columns))
    for row in rows[:50]:
        print(" | ".join("" if v is None else str(v) for v in row))
    if len(rows) > 50:
        print(f"... {len(rows) - 50} more rows")


def run_tsql(env: dict, batches: list[str], as_participant: bool) -> None:
    conn = sql_connect(env)
    cur = conn.cursor()
    if as_participant:
        cur.execute(f"EXECUTE AS USER = '{PARTICIPANT_PROBE_SQL}';")
    for batch in batches:
        started = time.perf_counter()
        cur.execute(batch)
        while True:
            for _, message in getattr(cur, "messages", []) or []:
                print(f"  [msg] {message.split(']')[-1].strip()}")
            if cur.description:
                print_rows([c[0] for c in cur.description], cur.fetchall())
            if not cur.nextset():
                break
        print(f"-- batch ok ({time.perf_counter() - started:.1f}s)")
    if as_participant:
        cur.execute("REVERT;")
    conn.close()


def run_pg(env: dict, statements: list[str], as_participant: bool, dbname: str | None) -> None:
    conn = pg_connect(env, dbname=dbname)
    if as_participant:
        conn.execute(f"SET ROLE {PARTICIPANT_ROLE_PG}")
    for statement in statements:
        started = time.perf_counter()
        cur = conn.execute(statement)
        if cur.description:
            print_rows([c.name for c in cur.description], cur.fetchall())
        print(f"-- ok ({time.perf_counter() - started:.1f}s): {statement.splitlines()[0][:70]}")
    conn.close()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", choices=["sql", "pg"], required=True)
    parser.add_argument("--file", required=True)
    parser.add_argument("--var", action="append", default=[], help="Name=Value for $(Name) tokens")
    parser.add_argument("--database", help="PostgreSQL database override, e.g. postgres")
    parser.add_argument("--as-participant", action="store_true",
                        help="Run with participant permissions (EXECUTE AS / SET ROLE)")
    args = parser.parse_args()

    variables = dict(v.split("=", 1) for v in args.var)
    text = substitute(Path(args.file).read_text(encoding="utf-8-sig"), variables)
    env = load_env()
    if args.engine == "sql":
        run_tsql(env, split_tsql(text), args.as_participant)
    else:
        run_pg(env, split_pg(text), args.as_participant, args.database)


if __name__ == "__main__":
    main()
