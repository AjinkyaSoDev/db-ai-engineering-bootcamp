"""Shared helpers: read .env.lab and open Entra-authenticated connections to each engine."""
from __future__ import annotations

import os
import struct
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from azure.identity import DefaultAzureCredential

REPO_ROOT = Path(__file__).resolve().parent.parent
_credential: DefaultAzureCredential | None = None


def load_env() -> dict[str, str]:
    """Merge .env.lab (written by scripts/deploy.ps1) with process environment variables."""
    values: dict[str, str] = {}
    env_file = REPO_ROOT / ".env.lab"
    if env_file.exists():
        for line in env_file.read_text(encoding="utf-8-sig").splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value.strip()
    for key in list(values):
        values[key] = os.environ.get(key, values[key])
    return values


def credential() -> DefaultAzureCredential:
    global _credential
    if _credential is None:
        # Interactive browser is excluded so scripts never hang waiting for a hidden window.
        _credential = DefaultAzureCredential(exclude_interactive_browser_credential=True)
    return _credential


def _datetimeoffset(raw: bytes) -> datetime:
    # pyodbc cannot decode datetimeoffset (ODBC type -155), which Query Store views return.
    y, mo, d, h, mi, s, ns, tz_h, tz_m = struct.unpack("<6hI2h", raw)
    return datetime(y, mo, d, h, mi, s, ns // 1000, timezone(timedelta(hours=tz_h, minutes=tz_m)))


def sql_connect(env: dict[str, str], autocommit: bool = True):
    import pyodbc

    drivers = [d for d in pyodbc.drivers() if "ODBC Driver" in d and "SQL Server" in d]
    if not drivers:
        raise RuntimeError("Install Microsoft ODBC Driver 18 (or 17) for SQL Server.")
    driver = sorted(drivers)[-1]
    token = credential().get_token("https://database.windows.net/.default").token.encode("utf-16-le")
    token_struct = struct.pack(f"<I{len(token)}s", len(token), token)
    conn_str = (
        f"Driver={{{driver}}};Server=tcp:{env['SQL_SERVER']},1433;Database={env['SQL_DATABASE']};"
        "Encrypt=yes;TrustServerCertificate=no;Connection Timeout=60;"
    )
    # A paused serverless database answers the first login with error 40613 while it resumes
    # (usually under a minute), so allow about two minutes before giving up.
    for attempt in range(9):
        try:
            # 1256 = SQL_COPT_SS_ACCESS_TOKEN
            conn = pyodbc.connect(conn_str, attrs_before={1256: token_struct}, autocommit=autocommit)
            conn.add_output_converter(-155, _datetimeoffset)
            return conn
        except pyodbc.Error as exc:  # 40613 = database resuming, waking up or failing over
            if "40613" in str(exc) and attempt < 8:
                time.sleep(15)
                continue
            raise


def pg_connect(env: dict[str, str], user: str | None = None, dbname: str | None = None):
    import psycopg

    token = credential().get_token("https://ossrdbms-aad.database.windows.net/.default").token
    last_error: Exception | None = None
    # Corporate networks can rotate egress IPs per connection; retry before giving up.
    for attempt in range(6):
        try:
            return psycopg.connect(
                host=env["PG_HOST"],
                dbname=dbname or env.get("PG_DATABASE", "checkout"),
                user=user or env["PG_USER"],
                password=token,
                sslmode="require",
                connect_timeout=20,
                autocommit=True,
            )
        except psycopg.OperationalError as exc:
            last_error = exc
            time.sleep(2 + attempt)
    raise RuntimeError(
        "Could not reach PostgreSQL. If 'server closed the connection unexpectedly' repeats, "
        "your client IP is not in the server firewall (see docs/facilitator-guide.md, Networking)."
    ) from last_error


def cosmos_container(env: dict[str, str], name: str):
    from azure.cosmos import CosmosClient

    client = CosmosClient(env["COSMOS_ENDPOINT"], credential=credential())
    return client.get_database_client(env.get("COSMOS_DATABASE", "checkout")).get_container_client(name)
