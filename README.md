# From Database Operations to AI-Assisted Database Engineering

A hands-on lab (60 to 90 minutes) for database developers and administrators. Participants start in
[Database Hub](https://learn.microsoft.com/fabric/database/hub/overview), spot a database under
pressure, then use GitHub Copilot to investigate a deliberately slow workload on **Azure SQL
Database**, **Azure Database for PostgreSQL** or **Azure Cosmos DB**. They prove their fix with
evidence: **monitor → investigate → optimize → verify**.

- **Facilitators:** [docs/facilitator-guide.md](docs/facilitator-guide.md) covers deployment, the event-day runbook, costs and teardown.
- **Participants:** [docs/participant-guide.md](docs/participant-guide.md) covers sign-in, tools and the three tracks.

![How the lab works: the participant's journey, the architecture, the three tracks and the facilitator's runbook](docs/lab-walkthrough.png)

To edit the diagram, open [docs/lab-walkthrough.excalidraw](docs/lab-walkthrough.excalidraw) in Excalidraw.

## How the lab works

```mermaid
flowchart LR
    subgraph Participants["Participants (Entra lab accounts)"]
        Hub["Database Hub<br/>Fabric Free licence"]
        Tools["VS Code + GitHub Copilot<br/>Copilot CLI + Database Hub plugin"]
    end
    subgraph RG["One shared resource group"]
        SQL["Azure SQL Database<br/>serverless, auto-pause"]
        PG["Azure Database for PostgreSQL<br/>flexible server"]
        COS["Azure Cosmos DB for NoSQL<br/>free tier when available"]
    end
    Workload["Facilitator workload<br/>slow queries on every engine"] --> SQL & PG & COS
    Hub -- "Reader on the subscription" --> RG
    Tools -- "Read-only database roles<br/>Microsoft Entra sign-in" --> SQL & PG & COS
```

- **One shared environment for everyone.** Participants never change the shared databases: SQL
  participants rewrite a query and prove it returns the same rows, PostgreSQL participants test
  hypothetical indexes (hypopg) that exist only in their session, and Cosmos DB participants compare
  against a pre-built tuned container. They compare logical reads, buffers and request units (RU)
  rather than timings, so 40 people on one database don't distort the results.
- **Microsoft Entra ID only.** No database passwords or account keys exist. Participants get
  Reader on the subscription (a Database Hub requirement) and read-only database roles.
- **Pay only when it runs.** Deploy days ahead, then pause: serverless Azure SQL pauses itself,
  PostgreSQL is stopped and Cosmos DB uses the free tier. One command wakes everything before the session.

## Facilitator quick start

Requires PowerShell 7, Azure CLI with Bicep, Python 3.11+ and the Microsoft ODBC Driver 18 for SQL
Server. See the [facilitator guide](docs/facilitator-guide.md#1-prerequisites) for tenant settings and roles.

```powershell
python -m venv .venv
.venv/Scripts/python -m pip install -r workload/requirements.txt     # macOS/Linux: .venv/bin/python
az login --tenant <tenant-id>

./scripts/participants.ps1 -Count 40 -SkipTap                          # group + lab accounts
./scripts/deploy.ps1 -ResourceGroup rg-dbai-bootcamp `
    -ParticipantGroupName 'DB AI Bootcamp Participants' -AllowedIpRanges <your ranges>
.venv/Scripts/python scripts/setup_lab.py                             # data, monitoring, access
.venv/Scripts/python scripts/smoke_test.py                            # verify every track
./scripts/lab-power.ps1 -Action Stop                                   # pause until the event
```

On the event day run `./scripts/lab-power.ps1 -Action Start` 60 to 90 minutes before the session.
Afterwards run `./scripts/teardown.ps1 -ResourceGroup rg-dbai-bootcamp -RemoveParticipants`.

## Cost at a glance

Retail list prices in USD (Sweden Central and West Europe, November 2026), shared environment for all participants:

| | Running | Paused |
|---|---|---|
| Azure SQL Database, 2 vCores | about $0.57 per vCore-hour of actual use (serverless) | storage only, about $0.03/day |
| PostgreSQL flexible server, D2ds_v5 | $5.09/day | storage only, about $0.15/day |
| Cosmos DB, 2 × 400 RU/s | $0 with the free tier, otherwise $1.54/day | cannot pause |

The lab costs roughly $5 to $10 on the session day and cents per day while paused. Database Hub
itself is free: participants only need a free Fabric licence.

## Repository layout

| Path | Contents |
|---|---|
| `infra/` | Bicep template for the shared environment and participant access |
| `scripts/` | Deploy, lab accounts, setup, smoke test, start/stop and teardown |
| `sql/`, `postgresql/`, `cosmosdb/` | Participant exercises per engine; `facilitator/` folders hold setup and grants |
| `workload/` | Background workload that gives Database Hub real signals |
| `.github/copilot-instructions.md` | Guardrails for Copilot: read-only, evidence first |
| `docs/` | Facilitator and participant guides |
