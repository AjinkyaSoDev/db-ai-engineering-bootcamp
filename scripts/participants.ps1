#Requires -Version 7.0
<#
.SYNOPSIS
  Creates (or removes) the participant group, the bootcamp lab accounts and their Temporary Access Passes.

.DESCRIPTION
  Creates the participant security group if it does not exist, then for each participant a
  cloud-only Entra user in that group, and (unless -SkipTap) a Temporary Access Pass (TAP) that
  lets the participant sign in to Azure, Fabric/Database Hub, Azure CLI and the VS Code database
  extensions. Run it once without TAPs before deploying, and again with -TapStart shortly before
  the session.

  Prerequisites (tenant administrator, once):
    * Temporary Access Pass enabled in Entra admin center > Protection > Authentication methods,
      targeted at the participant group (lifetime must allow -TapLifetimeMinutes).
    * Microsoft Graph PowerShell (Microsoft.Graph.Authentication) and an admin who can consent to
      User.ReadWrite.All, Group.ReadWrite.All and UserAuthenticationMethod.ReadWrite.All.

  The credentials CSV is written OUTSIDE the repository by default. Never commit it.

.EXAMPLE
  ./scripts/participants.ps1 -Count 40 -SkipTap
.EXAMPLE
  ./scripts/participants.ps1 -Count 40 -TapStart '2027-01-21T07:00:00Z' -TapLifetimeMinutes 600
.EXAMPLE
  ./scripts/participants.ps1 -Count 40 -Remove -RemoveGroup
#>
param(
    [int] $Count = 40,
    [string] $Prefix = 'dbai-user',
    [string] $GroupName = 'DB AI Bootcamp Participants',
    [string] $UsageLocation = 'NL',
    [int] $TapLifetimeMinutes = 480,
    [string] $TapStart = '',
    [string] $OutputCsv = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'dbai-bootcamp-participants.csv'),
    [switch] $SkipTap,
    [switch] $Remove,
    [switch] $RemoveGroup
)
$ErrorActionPreference = 'Stop'

Import-Module Microsoft.Graph.Authentication
Connect-MgGraph -NoWelcome -Scopes 'User.ReadWrite.All', 'Group.ReadWrite.All', 'UserAuthenticationMethod.ReadWrite.All'

$domain = (Invoke-MgGraphRequest GET 'https://graph.microsoft.com/v1.0/domains').value |
    Where-Object { $_.isDefault } | Select-Object -ExpandProperty id
$group = (Invoke-MgGraphRequest GET "https://graph.microsoft.com/v1.0/groups?`$filter=displayName eq '$GroupName'").value | Select-Object -First 1

$names = 1..$Count | ForEach-Object { '{0}{1:d2}' -f $Prefix, $_ }

if ($Remove) {
    foreach ($n in $names) {
        $upn = "$n@$domain"
        try {
            Invoke-MgGraphRequest DELETE "https://graph.microsoft.com/v1.0/users/$upn" | Out-Null
            Write-Host "Deleted $upn"
        } catch { Write-Host "Skipped $upn ($($_.Exception.Message.Split([Environment]::NewLine)[0]))" }
    }
    if ($RemoveGroup -and $group) {
        Invoke-MgGraphRequest DELETE "https://graph.microsoft.com/v1.0/groups/$($group.id)" | Out-Null
        Write-Host "Deleted group '$GroupName'"
    }
    return
}

if (-not $group) {
    $group = Invoke-MgGraphRequest POST 'https://graph.microsoft.com/v1.0/groups' -Body @{
        displayName     = $GroupName
        description     = 'Lab accounts for the DB AI engineering bootcamp'
        mailEnabled     = $false
        mailNickname    = ($GroupName -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
        securityEnabled = $true
    }
    Write-Host "Created group '$GroupName' ($($group.id))"
}

function New-RandomPassword {
    $bytes = [byte[]]::new(24)
    [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    'Lab!' + [Convert]::ToBase64String($bytes).Replace('/', 'x').Replace('+', 'y')
}

$rows = foreach ($n in $names) {
    $upn = "$n@$domain"
    $user = try { Invoke-MgGraphRequest GET "https://graph.microsoft.com/v1.0/users/$upn" } catch { $null }
    if (-not $user) {
        # The password is never shared: participants sign in with their Temporary Access Pass.
        $user = Invoke-MgGraphRequest POST 'https://graph.microsoft.com/v1.0/users' -Body @{
            accountEnabled    = $true
            displayName       = "DB AI Bootcamp $($n.Substring($Prefix.Length))"
            mailNickname      = $n
            userPrincipalName = $upn
            usageLocation     = $UsageLocation
            passwordProfile   = @{ forceChangePasswordNextSignIn = $false; password = (New-RandomPassword) }
        }
        Write-Host "Created $upn"
    }
    # A new group or user can take a few seconds to replicate before it accepts members.
    for ($attempt = 1; ; $attempt++) {
        try {
            Invoke-MgGraphRequest POST "https://graph.microsoft.com/v1.0/groups/$($group.id)/members/`$ref" -Body @{
                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($user.id)"
            } | Out-Null
            break
        } catch {
            if ($_.Exception.Message -match 'already exist') { break }
            if ($attempt -ge 6) { throw }
            Start-Sleep -Seconds 5
        }
    }

    $tap = ''
    $tapStartOut = ''
    if (-not $SkipTap) {
        $body = @{ lifetimeInMinutes = $TapLifetimeMinutes; isUsableOnce = $false }
        if ($TapStart) { $body.startDateTime = $TapStart }
        $existing = (Invoke-MgGraphRequest GET "https://graph.microsoft.com/v1.0/users/$($user.id)/authentication/temporaryAccessPassMethods").value
        foreach ($e in $existing) {
            Invoke-MgGraphRequest DELETE "https://graph.microsoft.com/v1.0/users/$($user.id)/authentication/temporaryAccessPassMethods/$($e.id)" | Out-Null
        }
        $created = try {
            Invoke-MgGraphRequest POST "https://graph.microsoft.com/v1.0/users/$($user.id)/authentication/temporaryAccessPassMethods" -Body $body
        } catch {
            throw "Could not issue a Temporary Access Pass for $upn. Check that TAP is enabled for '$GroupName' and that its maximum lifetime allows $TapLifetimeMinutes minutes. $($_.Exception.Message)"
        }
        $tap = $created.temporaryAccessPass
        $tapStartOut = $created.startDateTime
    }
    [pscustomobject]@{ userPrincipalName = $upn; temporaryAccessPass = $tap; validFromUtc = $tapStartOut; lifetimeMinutes = $TapLifetimeMinutes }
}

$rows | Export-Csv -Path $OutputCsv -NoTypeInformation -Encoding utf8
Write-Host "`n$($rows.Count) participants ready in group '$GroupName' ($($group.id))."
Write-Host "Credentials written to $OutputCsv (do not commit or email in bulk)."
