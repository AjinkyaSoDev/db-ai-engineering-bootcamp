#Requires -Version 7.0
<#
.SYNOPSIS
  Pauses the lab between rehearsals and wakes it up before a session.

.DESCRIPTION
  Status  Shows the state of every engine and of the background workload.
  Stop    Stops the background workload and the PostgreSQL server (compute billing stops at once).
          Serverless Azure SQL Database pauses by itself once nobody has been connected for its
          auto-pause delay (60 minutes by default). Cosmos DB cannot pause; with the free tier the
          lab's 800 RU/s cost nothing, otherwise about USD 1.50 a day.
  Start   Starts PostgreSQL, wakes Azure SQL Database with a first login, checks that every engine
          is seeded, then starts the background workload so Database Hub shows fresh history.
          Run it 60-90 minutes before the session.

  Azure restarts a stopped PostgreSQL server automatically after seven days: run Stop again if the
  session is further away. On macOS and Linux keep the terminal open while the workload runs.

.EXAMPLE
  ./scripts/lab-power.ps1 -Action Start -WorkloadMinutes 240
.EXAMPLE
  ./scripts/lab-power.ps1 -Action Stop
#>
param(
    [Parameter(Mandatory)] [ValidateSet('Status', 'Start', 'Stop')] [string] $Action,
    [double] $WorkloadMinutes = 180,
    [string] $Engines = 'sql,pg,cosmos'
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$envFile = Join-Path $repoRoot '.env.lab'
if (-not (Test-Path $envFile)) { throw 'No .env.lab found. Run scripts/deploy.ps1 first.' }
$lab = @{}
foreach ($line in Get-Content $envFile) {
    if ($line -match '^\s*([A-Z_]+)\s*=\s*(.*)$') { $lab[$Matches[1]] = $Matches[2].Trim() }
}
$rg = $lab.RESOURCE_GROUP
$sqlServer = if ($lab.SQL_SERVER_NAME) { $lab.SQL_SERVER_NAME } else { ($lab.SQL_SERVER -split '\.')[0] }
$python = if ($IsWindows) { Join-Path $repoRoot '.venv/Scripts/python.exe' } else { Join-Path $repoRoot '.venv/bin/python' }
if (-not (Test-Path $python)) { $python = 'python' }
$stateDir = Join-Path $repoRoot '.lab'
$pidFile = Join-Path $stateDir 'workload.pid'

function Get-WorkloadProcess {
    if (-not (Test-Path $pidFile)) { return $null }
    $process = Get-Process -Id ([int](Get-Content $pidFile -Raw)) -ErrorAction SilentlyContinue
    # Guard against a reused process ID belonging to another program.
    if ($process -and $process.ProcessName -like 'python*') { return $process }
    return $null
}

function Get-PostgresState {
    az postgres flexible-server show -g $rg -n $lab.PG_SERVER_NAME --query state -o tsv
}

function Show-Status {
    $sql = az sql db show -g $rg -s $sqlServer -n $lab.SQL_DATABASE --query '{status:status, sku:currentServiceObjectiveName}' -o json | ConvertFrom-Json
    $cosmosFree = az cosmosdb show -g $rg -n $lab.COSMOS_ACCOUNT --query enableFreeTier -o tsv
    $workload = Get-WorkloadProcess
    [pscustomobject]@{
        'Azure SQL Database' = "$($sql.status) ($($sql.sku))"
        'PostgreSQL'         = Get-PostgresState
        'Cosmos DB'          = "always on (free tier: $cosmosFree)"
        'Workload'           = if ($workload) { "running (PID $($workload.Id)), log: .lab/workload.log" } else { 'not running' }
    } | Format-List
}

switch ($Action) {
    'Status' { Show-Status }

    'Stop' {
        $workload = Get-WorkloadProcess
        if ($workload) {
            Stop-Process -Id $workload.Id
            Write-Host "Stopped the workload (PID $($workload.Id))."
        }
        Remove-Item $pidFile -ErrorAction SilentlyContinue

        $pgState = Get-PostgresState
        if ($pgState -eq 'Ready') {
            Write-Host 'Stopping PostgreSQL (a few minutes)...'
            az postgres flexible-server stop -g $rg -n $lab.PG_SERVER_NAME -o none
            if ($LASTEXITCODE -ne 0) { throw 'PostgreSQL did not stop; see the Azure CLI error above.' }
        } else {
            Write-Host "PostgreSQL is already $pgState."
        }

        $sku = az sql db show -g $rg -s $sqlServer -n $lab.SQL_DATABASE --query currentServiceObjectiveName -o tsv
        if ($sku -like 'GP_S_*') {
            Write-Host 'Azure SQL Database pauses by itself after its auto-pause delay once every connection is closed.'
        } else {
            Write-Warning "Azure SQL Database uses provisioned compute ($sku) and keeps billing. Redeploy without -SqlProvisioned to make it pause."
        }
        Show-Status
    }

    'Start' {
        $pgState = Get-PostgresState
        if ($pgState -ne 'Ready') {
            Write-Host "Starting PostgreSQL (currently $pgState, a few minutes)..."
            az postgres flexible-server start -g $rg -n $lab.PG_SERVER_NAME -o none
            if ($LASTEXITCODE -ne 0) { throw 'PostgreSQL did not start; see the Azure CLI error above.' }
        }

        Write-Host 'Checking every engine. The first Azure SQL login resumes a paused database (about a minute)...'
        & $python (Join-Path $repoRoot 'scripts/smoke_test.py') --quick --only $Engines
        if ($LASTEXITCODE -ne 0) { throw 'Readiness check failed; fix the errors above before the session.' }

        if (Get-WorkloadProcess) {
            Write-Host 'The workload is already running.'
        } else {
            New-Item -ItemType Directory -Force $stateDir | Out-Null
            $log = Join-Path $stateDir 'workload.log'
            $startArgs = @{
                FilePath               = $python
                ArgumentList           = @('-u', 'workload/run_workload.py', '--minutes', $WorkloadMinutes, '--engines', $Engines, '--pid-file', '.lab/workload.pid')
                WorkingDirectory       = $repoRoot
                RedirectStandardOutput = $log
                RedirectStandardError  = "$log.err"
            }
            if ($IsWindows) { $startArgs.WindowStyle = 'Hidden' }
            Start-Process @startArgs
            Start-Sleep -Seconds 5
            Write-Host "Workload started for $WorkloadMinutes minutes; progress in .lab/workload.log."
        }
        Show-Status
    }
}
