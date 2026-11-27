# Participant guide

**The incident:** customers say checkout pages are slow. Your job is to find the database under
pressure, work out which query causes it, improve it with GitHub Copilot as your pair, and prove
the improvement with evidence: **monitor → investigate → optimize → verify**.

The lab databases are shared and read-only for you. Nothing you try can break them, so experiment freely.

For the whole exercise on one page, see the [lab walkthrough diagram](lab-walkthrough.png).

## Before the session (15 minutes)

1. Install [VS Code](https://code.visualstudio.com/) with these extensions: GitHub Copilot Chat,
   SQL Server (mssql), PostgreSQL, Azure Cosmos DB and Azure Resources. Opening this repository in
   VS Code offers them automatically.
2. Install the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and
   [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/set-up/install-copilot-cli).
3. Optional, for the Cosmos DB proof script: Python 3.11 or later.
4. Clone this repository and open the folder in VS Code.

Sign in to GitHub Copilot with your own GitHub account, the one your organizers enabled.

## Sign in to the lab

Your facilitator gives you a lab account (for example `dbai-user07@contoso.onmicrosoft.com`) and a
**Temporary Access Pass** (TAP). Enter the TAP wherever you're asked for a password or sign-in code.

1. **Azure CLI:** `az login --tenant <tenant-id>`, then sign in with the lab account and TAP.
2. **Database Hub:** open [Database Hub](https://powerbi.com/workloads/fdh/databaseHub) in a private
   browser window and sign in with the lab account. Accept the free Fabric licence if you're asked.
3. **VS Code:** when an extension asks you to sign in to Azure or Microsoft Entra ID, choose the lab account.
4. **Connection details:** save the text your facilitator shares (`.env.participant`) as `.env.lab`
   in the repository folder, and set `PG_USER` to your lab account.

## Step 1. Monitor: find the database under pressure (15 minutes)

1. In Database Hub, open **Estate** and find the lab's Azure SQL database, PostgreSQL server and
   Cosmos DB account.
2. Open **Performance**. Which resource shows sustained CPU, or request units (RU) near their limit?
   Note the time window.
3. Ask the same question in the terminal with the Database Hub plugin for Copilot CLI:

   ```powershell
   copilot plugin marketplace add microsoft/microsoft-sql
   copilot plugin install microsoft-sql-fdh@microsoft-sql
   copilot
   ```

   Try: *"Which of my databases has been under the most pressure in the last hour? Show the metrics you used."*

Database Hub and its plugin show resource-level signals. They don't show query text or plans.
Finding the query is the next step.

## Step 2. Investigate and optimize: choose one track (45 minutes)

Work in pairs. Use Copilot Chat in **Agent mode** with the database extension, or the files below
directly. This repository's `.github/copilot-instructions.md` tells Copilot to stay read-only, quote
its evidence and propose a correctness check with every change.

### Track A: Azure SQL Database

Connect with the SQL Server extension: server `SQL_SERVER`, authentication **Microsoft Entra ID**,
database `checkoutdb`.

1. Run `sql/01-baseline.sql` with **Enable Actual Plan** on. Note the logical reads (Messages tab)
   and the operator that reads `CheckoutOrders`.
2. Run `sql/02-diagnose.sql` to find the statement in Query Store and the indexes that exist.
3. Ask Copilot: *"Why can't this query seek on IX_Bootcamp_Checkout_Status_Ordered? Propose a fix
   that doesn't need a new index."*
4. Run `sql/03-optimize-and-prove.sql`. It must report `PASS`, and the logical reads should drop
   sharply. Explain why.

### Track B: Azure Database for PostgreSQL

Connect with the PostgreSQL extension: server `PG_HOST`, authentication **Microsoft Entra ID**, user
name = your lab account, database `checkout`.

1. Run `postgresql/01-investigate.sql`. Read the plan: how many buffers does it touch, and why does
   the `status` index barely help?
2. Ask Copilot to propose an index from the plan and `pg_stat_statements` evidence. Ask it to list
   the existing indexes first.
3. Test the idea with `postgresql/02-what-if-index.sql`. Hypothetical indexes exist only in your
   session and are never built. Compare at least two candidates and explain which one the planner prefers.

### Track C: Azure Cosmos DB

Open the account in the Azure Cosmos DB extension (sign in with the lab account), database `checkout`.

1. Run `cosmosdb/queries/01-baseline.sql` against `orders`. Note the request charge and the index metrics.
2. Run `02-tuned-container.sql` against `orders_tuned`, which has a composite index. Did the charge change?
3. Ask Copilot why the composite index isn't used, then run `03-rewritten-order-by.sql` against `orders_tuned`.
4. Compare with `04-single-partition.sql`: what does a partition key filter change?
5. Prove it: `python cosmosdb/measure.py` (after `python -m pip install -r workload/requirements.txt`)
   shows the RU for every variant and checks that the rewrite returns the same 20 orders.

## Step 3. Verify (10 minutes)

Before you call it fixed, answer these:

- **Same result?** The rewrite or index must return exactly the same rows.
- **Less work?** Compare logical reads, buffers or RU. Elapsed time is noisy on a shared database.
- **Copilot's evidence:** what did Copilot observe, and what did it infer? Where was it wrong, and how did you notice?
- **Trade-offs:** what would this change cost in production, such as write overhead, index size or a rollback plan?

## If something doesn't work

| Problem | Try this |
|---|---|
| SQL error 40613 | The database is waking up. Wait a minute and run again. |
| Sign-in loops or asks for a password | Use the TAP as the password, in a private browser window. |
| PostgreSQL rejects your user name | Use your full lab account, or ask your facilitator. |
| Connection blocked by a firewall | Tell your facilitator; your network address must be allowed. |
| Database Hub is empty | Wait a few minutes after your first sign-in, then refresh. |
