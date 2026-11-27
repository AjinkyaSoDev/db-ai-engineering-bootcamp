# Facilitator guide

This guide takes you from an empty subscription to a running lab and back to nothing. Budget about
one hour for the first deployment and 15 minutes on the event day.

| When | What | Command |
|---|---|---|
| Once, up to 7 days before | Lab accounts, deployment, data, checks, pause | sections 2 and 3 |
| Day before | Issue Temporary Access Passes (TAPs) | section 4 |
| 90 minutes before | Wake the lab and start the workload | `./scripts/lab-power.ps1 -Action Start` |
| After the session | Delete everything and remove access | `./scripts/teardown.ps1` |

## 1. Prerequisites

### Roles

| Task | Role |
|---|---|
| Deploy, and give participants Reader on the subscription | **Owner** of the Azure subscription |
| Create lab accounts and the participant group | Entra **User Administrator** |
| Issue TAPs | Entra **Authentication Administrator** |
| Enable the TAP method | Entra **Authentication Policy Administrator** |
| Turn on Database Hub | **Fabric Administrator** |

The first run of `scripts/participants.ps1` asks for consent to the Microsoft Graph permissions
`User.ReadWrite.All`, `Group.ReadWrite.All` and `UserAuthenticationMethod.ReadWrite.All`.

### Tenant settings (once per tenant)

1. **Database Hub:** in the Fabric admin portal, enable **Users can access the Database hub (preview)**
   for everyone or for the participant group.
2. **Fabric Free licences:** participants need a free Fabric licence. Either allow self-service
   sign-up (Entra authorization policy `allowedToSignUpEmailBasedSubscriptions`), so participants get
   it on first sign-in, or assign **Microsoft Fabric (Free)** licences to the group.
3. **Temporary Access Pass:** in the Entra admin center, go to **Protection > Authentication methods >
   Temporary Access Pass**, enable it for the participant group, and set a maximum lifetime that
   covers the session (for example 10 hours).

Database Hub itself needs no Fabric capacity and no extra licence.

### Azure

- A subscription you can dedicate to the event. Participants get **Reader on the whole
  subscription**, so they can see the settings of every resource in it, though not keys or data.
  Keep unrelated resources elsewhere.
- A region that supports Database Hub performance monitoring, such as West Europe, North Europe or
  Sweden Central ([list](https://learn.microsoft.com/fabric/database/hub/add-sql#regional-availability-and-data-handling)).
  `deploy.ps1` can place each engine in a different region if one lacks capacity.
- Quota for 2 Standard Ddsv5 vCores (PostgreSQL) and 2 serverless Gen5 vCores (Azure SQL).

### Tools on the facilitator machine

PowerShell 7, Azure CLI 2.60 or later (`az bicep upgrade`), Python 3.11 or later, the
[Microsoft ODBC Driver 18 for SQL Server](https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server)
and the Microsoft Graph PowerShell module (`Install-Module Microsoft.Graph.Authentication`).

```powershell
git clone <this repository>; cd db-ai-engineering-bootcamp
python -m venv .venv
.venv/Scripts/python -m pip install -r workload/requirements.txt   # macOS/Linux: .venv/bin/python
az login --tenant <tenant-id>
az account set --subscription <subscription-id>
```

## 2. Create lab accounts

```powershell
./scripts/participants.ps1 -Count 40 -SkipTap
```

This creates the security group **DB AI Bootcamp Participants** and the accounts
`dbai-user01` to `dbai-user40` on the tenant's default domain. Each account gets a long random
password that nobody uses: participants sign in with a TAP. Use `-Prefix`, `-GroupName` and
`-UsageLocation` to change the defaults.

## 3. Deploy and prepare the lab

### Deploy

```powershell
./scripts/deploy.ps1 -ResourceGroup rg-dbai-bootcamp `
    -ParticipantGroupName 'DB AI Bootcamp Participants' `
    -AllowedIpRanges 203.0.113.0/24, 198.51.100.17 `
    -ExpiresOn 2027-01-31
```

- `-AllowedIpRanges`: the public IP addresses participants connect from, such as the venue's
  egress range. See [Networking](#7-networking).
- Optional: `-Location`, `-SqlLocation`, `-PostgresLocation`, `-CosmosLocation`, `-SqlVCores 4`,
  `-CosmosFreeTier Auto|On|Off` and `-SqlProvisioned` (always-on SQL, not recommended).
- Use `-WhatIf` to preview changes to an existing deployment.

The script creates `.env.lab`, which every other script reads, and `.env.participant`, which holds
host names (no secrets) to share with participants. Both are gitignored. Re-running the deployment
is safe, for example to change the allowed IP ranges.

### Load data, enable monitoring and grant access

```powershell
.venv/Scripts/python scripts/setup_lab.py
```

| Step | What it does |
|---|---|
| `sql` | Loads 300,000 orders, enables Database Hub performance monitoring, grants read-only access |
| `pg` | Loads 2,000,000 payments, maps the participant group to a PostgreSQL role, grants read-only access |
| `pg-users` | Creates a PostgreSQL login for every group member, so they can sign in with their own account name |
| `cosmos` | Loads 100,000 orders into `orders` and `orders_tuned` (briefly raises throughput to 10,000 RU/s) |

Finished steps are detected and skipped, so you can re-run the script safely. If you add lab
accounts later, run `--only pg-users` again.

### Verify every track

```powershell
.venv/Scripts/python scripts/smoke_test.py
```

The smoke test runs the participant scripts with participant permissions (`EXECUTE AS` the
`lab_probe` user in SQL, `SET ROLE lab_participant` in PostgreSQL), checks that each fix returns the
same rows, and checks that writes are denied. Every line should read `PASS`.

Then sign in as one lab account (see section 4 to issue a TAP) and confirm that
[Database Hub](https://powerbi.com/workloads/fdh/databaseHub) lists the three resources. Role
assignments and the first monitoring data can take 15 minutes to appear.

### Pause until the event

```powershell
./scripts/lab-power.ps1 -Action Stop
```

This stops the workload and PostgreSQL. Azure SQL pauses itself after 60 minutes without
connections. Azure restarts a stopped PostgreSQL server after **7 days**, so run `Stop` again if the
event is further away. `-Action Status` shows the state of every engine.

## 4. Issue Temporary Access Passes

```powershell
./scripts/participants.ps1 -Count 40 -TapStart '2027-01-21T07:00:00Z' -TapLifetimeMinutes 600
```

The TAPs become valid at `-TapStart` (UTC) and can be used repeatedly until they expire. The script
writes a CSV with user names and passes to your Documents folder, **outside the repository**. Give
each participant only their own line, for example on a printed card. Don't email the list in bulk.
Running the command again replaces each participant's TAP.

## 5. Event day

| When | Action |
|---|---|
| T-90 min | `./scripts/lab-power.ps1 -Action Start -WorkloadMinutes 240` starts PostgreSQL, wakes Azure SQL, checks every engine and starts the workload. Its log is in `.lab/workload.log`. |
| T-30 min | In Database Hub, confirm that CPU or RU charts show activity for all three resources. |
| T-10 min | Share the repository and the contents of `.env.participant`. |
| During | Optionally apply the agreed PostgreSQL index live with `postgresql/facilitator/10-apply-fix.sql`, then let everyone re-run `01-investigate.sql`. Reset with `11-reset.sql`. |
| After | `./scripts/lab-power.ps1 -Action Stop` if you run another cohort later, otherwise tear down. |

Keep the facilitator machine awake while the workload runs. On macOS and Linux, keep the terminal open.

### Suggested 90-minute agenda

| Minutes | Activity |
|---|---|
| 0-10 | The incident: checkout is slow. How the lab works and the Copilot guardrails |
| 10-25 | Monitor: find the resource under pressure in Database Hub and with the Copilot CLI plugin |
| 25-70 | Investigate and optimize in pairs: one track per pair (SQL, PostgreSQL or Cosmos DB) |
| 70-80 | Verify: compare evidence before and after; optional live PostgreSQL fix |
| 80-90 | Debrief: what Copilot got right, what it got wrong, and how you could tell |

For the opening 10 minutes, show the [lab walkthrough diagram](lab-walkthrough.png): it covers the
journey, the architecture, the three tracks and this runbook on one page.

For a 60-minute session, shorten the track work to 30 minutes and skip the live fix.

## 6. Costs

| Engine | Running | Paused |
|---|---|---|
| Azure SQL Database, serverless, 2 vCores max | about $0.57 per vCore-hour of actual use | storage only, about $0.03/day |
| PostgreSQL flexible server, Standard_D2ds_v5 | $5.09/day | storage only, about $0.15/day |
| Cosmos DB, 2 containers × 400 RU/s | $0 with the free tier, otherwise $1.54/day | cannot pause |

Retail list prices in USD (Sweden Central and West Europe, November 2026). The session day costs
roughly $5 to $10. Only one Cosmos DB account per subscription can use the free tier, and only when
the account is created: `-CosmosFreeTier Auto` applies it when no other account in the subscription
uses it. Database Hub and its performance monitoring are free.

## 7. Networking

The databases accept Microsoft Entra sign-ins only from `-AllowedIpRanges`.

- Allow the public egress ranges of the venue or corporate network, plus remote participants' addresses.
- Some corporate networks send database traffic from different addresses than web traffic. If
  PostgreSQL reports `server closed the connection unexpectedly`, the client's database egress
  address isn't allowed.
- **Policies that disable public network access.** Some organizations use Azure Policy to force
  `publicNetworkAccess = Disabled` on Azure SQL and Cosmos DB. Participants
  then can't connect, and the SQL firewall rule fails to deploy. Options: associate both resources
  with a [Network Security Perimeter](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts)
  (public preview for SQL Database and Cosmos DB), request a policy exemption from your governance
  team, or use a subscription without that policy.

## 8. Teardown

```powershell
./scripts/teardown.ps1 -ResourceGroup rg-dbai-bootcamp -RemoveParticipants -Count 40
```

This removes the participants' subscription Reader role, which lives outside the resource group,
deletes the resource group, the lab accounts and the participant group, and so invalidates every TAP.
Without `-RemoveParticipants` the accounts and the group are kept for another event.

## 9. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| SQL error 40613 "database is not currently available" | A paused database is resuming. Retry after a minute; the scripts retry automatically. |
| `server closed the connection unexpectedly` (PostgreSQL) | The client IP isn't in `-AllowedIpRanges`. Re-run `deploy.ps1` with the right ranges. |
| Cosmos DB 403 that mentions the account firewall | Same as above, for Cosmos DB. |
| Database Hub shows nothing | Check the Reader role, the Fabric licence and the tenant setting, and wait 15 minutes after granting. |
| SQL Performance page is empty | Run `setup_lab.py --only sql` (enables monitoring) and keep the workload running. |
| `Continuous access evaluation ... InteractionRequired` from the Azure CLI | Your sign-in is stale. Run `az login --tenant <tenant-id>` again. |
| `participants.ps1` can't issue a TAP | Enable TAP for the group and check that its maximum lifetime allows `-TapLifetimeMinutes`. |

## 10. What has been tested

- **PostgreSQL:** deployed in Azure and tested end to end: setup, every participant check in the smoke test, and `lab-power.ps1` start, status and stop.
- **Azure SQL Database:** the template is validated with what-if, and every participant and
  facilitator script was rehearsed on SQL Server 2019 (LocalDB): the baseline reads 990 pages, the
  rewrite reads 15, and both return the same 25 orders. It hasn't yet run in Azure because the test
  subscription blocks public network access.
- **Cosmos DB:** deployed in Azure, but loading data and the query exercises haven't run there yet,
  for the same reason.

Run `scripts/smoke_test.py` after every deployment: it covers all three tracks.

## Facilitator-only scripts

| Script | Purpose |
|---|---|
| `scripts/run_sql.py` | Run any lab `.sql` file with Entra sign-in; `--as-participant` uses participant permissions |
| `postgresql/facilitator/10-apply-fix.sql` / `11-reset.sql` | Apply the agreed index live, then reset between cohorts |
| `sql/facilitator/90-workload.sql` | A manual SQL workload, if you can't run the Python workload |
| `sql/facilitator/99-cleanup.sql` | Remove only the lab schema from a database you keep |
