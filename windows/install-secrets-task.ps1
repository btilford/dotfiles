<#
.SYNOPSIS
    Register the logon task that fills the secrets cache. The Windows
    counterpart of dotfiles-secrets.service and com.dotfiles.secrets.plist.

.DESCRIPTION
    Each platform needs a login-time job, because the hard constraint on all
    three is the same: no shell may call infisical at startup, or every new
    terminal hangs when the gateway is unreachable. The job fetches once; shells
    only ever read the file it wrote.

        Linux   dotfiles-secrets.service   (systemd user unit)
        macOS   com.dotfiles.secrets.plist (LaunchAgent)
        Windows this task                  (Task Scheduler, AtLogOn)

    THE EXIT-CODE MAPPING IS THE POINT, and it is why the action is a -Command
    wrapper rather than a bare -File call. dotfiles-secrets.ps1 exits 78 when
    nothing is configured and 69 when it is configured but has no infisical
    binary — neither is a transient failure, and both are states that can never
    clear by waiting. Task Scheduler judges failure by a non-zero exit code, so
    with retries configured it would re-run both forever. This maps 78 and 69 to
    0 and lets a real failure (1) through, which is exactly what the macOS plist
    does for the same reason. Linux is the one platform that can afford to fail
    on 69, because StartLimitBurst bounds its retries.

    Retries are bounded here the way systemd bounds them: three attempts, one
    minute apart. The network is often not up at logon, which is the failure the
    Linux unit added retries for in the first place.

.PARAMETER TaskName
    Scheduled task name. Default: dotfiles-secrets.

.PARAMETER Remove
    Unregister the task instead of creating it.

.EXAMPLE
    pwsh -File windows\install-secrets-task.ps1 -WhatIf

.EXAMPLE
    pwsh -File windows\install-secrets-task.ps1

.NOTES
    Runs as the current user, in the user context, with no stored password and no
    elevation: the DPAPI blob holding the machine identity is bound to this user,
    so any other principal would be unable to decrypt it anyway.
#>

#Requires -Version 7.0

[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$TaskName = 'dotfiles-secrets',
    [switch]$Remove
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script = Join-Path $PSScriptRoot 'dotfiles-secrets.ps1'
if (-not $Remove -and -not (Test-Path -LiteralPath $script)) {
    Write-Error "not found: $script"
    exit 1
}

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction Ignore

if ($Remove) {
    if (-not $existing) {
        Write-Host "no such task: $TaskName"
        exit 0
    }
    if ($PSCmdlet.ShouldProcess($TaskName, 'unregister scheduled task')) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "removed: $TaskName"
    }
    exit 0
}

# pwsh is resolved at run time and the path is baked into the task, because Task
# Scheduler has no PATH lookup of its own. Not committed anywhere — the task
# lives in the Windows task store, not in this repo.
$pwsh = (Get-Command pwsh -ErrorAction Ignore)?.Source
if (-not $pwsh) {
    Write-Error 'pwsh is not on PATH; install Microsoft.PowerShell (winget) first'
    exit 127
}

# Single-quoted inside the -Command string so nothing expands at registration
# time. 78 and 69 -> 0; see the header for why.
$command = @"
& '$script' -Cache; `$rc = `$LASTEXITCODE; if (`$rc -eq 78 -or `$rc -eq 69) { exit 0 }; exit `$rc
"@

$action = New-ScheduledTaskAction -Execute $pwsh -Argument "-NoProfile -NonInteractive -Command `"$command`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5) `
    -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

$verb = if ($existing) { 'replace scheduled task' } else { 'register scheduled task' }
if ($PSCmdlet.ShouldProcess($TaskName, $verb)) {
    if ($existing) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false }
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Description `
        'Fetch Infisical secrets into the session cache (dotfiles).' | Out-Null
    Write-Host "registered: $TaskName (AtLogOn, $env:USERNAME)"
    Write-Host "run it now:  Start-ScheduledTask -TaskName $TaskName"
}
else {
    Write-Host "would $verb`: $TaskName"
    Write-Host "  execute: $pwsh"
    Write-Host "  script:  $script -Cache"
    Write-Host '  mapping: exit 78/69 -> 0 (nothing configured / no binary), 1 stays a failure'
}
