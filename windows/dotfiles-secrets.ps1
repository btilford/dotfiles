<#
.SYNOPSIS
    Fetch Infisical secrets into a login-time session cache. The Windows
    counterpart of commands/.local/bin/dotfiles-secrets.

.DESCRIPTION
    Read that script's header first — the reasoning is identical and is not
    repeated here. The short version: nothing calls infisical from shell startup,
    because a network call there hangs every new terminal when the gateway is
    unreachable. A login-time job fetches once and writes a cache; every shell
    does a plain read of that file.

    What differs on Windows, and why:

    CREDENTIAL STORE. The POSIX side keeps the machine identity in
    ~/.config/dotfiles/infisical-identity, mode 0600. NTFS has no mode bits, so
    this uses DPAPI instead: a PSCredential (client id as the user name, client
    secret as the password) written with Export-Clixml, which encrypts the
    SecureString with a key derived from this user on this machine. Copying the
    file to another machine or another account yields an unusable blob. That is
    strictly better than an ACL'd plaintext file, and it is what the plan called
    for. NOT SecretManagement/SecretStore: that is two extra modules to install
    and a vault password to unlock, which reintroduces exactly the prompt-at-login
    problem the Linux side spent two attempts removing.

    NEVER local.env. Same rule as POSIX: local.env is a manifest of non-secret
    values, it is read by things that cannot decrypt anything, and an empty
    placeholder for a client secret would fail every call on a fresh machine.

    EXIT CODES, deliberately the same contract as the POSIX script, because the
    whole point of a counterpart is that a consumer can treat them alike:
        0   fetched (or served from cache)
        78  EX_CONFIG     — nothing configured here; a normal state
        69  EX_UNAVAILABLE — configured, but no infisical binary found
        1   the fetch itself failed
    See the "A failed fetch must fail the unit" section of CLAUDE.md for why 78
    and 69 are distinct, and why the two platforms' login jobs treat 69
    oppositely.

.PARAMETER Cache
    Fetch every secret and write the session cache. This is what a login task
    runs.

.PARAMETER Get
    Print one secret. Resolves environment, then cache, then network — the same
    order as the POSIX script, for the same reason: the network path measured 10s
    against 4ms from cache.

.PARAMETER Fresh
    With -Get, skip the cache and go to the network. For use after a rotation.

.PARAMETER Check
    Report what is configured, which binary was resolved, and whether a fetch
    works. Prints no secret values.

.PARAMETER CachePath
    Print the cache path and exit.

.PARAMETER SetIdentity
    Store the machine identity. Prompts unless -ClientId/-ClientSecret are given.

.EXAMPLE
    pwsh -File windows\dotfiles-secrets.ps1 -SetIdentity

.EXAMPLE
    pwsh -File windows\dotfiles-secrets.ps1 -Check

.NOTES
    Values are never written to any log, and -Check never prints one.
#>

#Requires -Version 7.0

[CmdletBinding(DefaultParameterSetName = 'Check')]
param(
    [Parameter(ParameterSetName = 'Cache')][switch]$Cache,
    [Parameter(ParameterSetName = 'Get', Mandatory = $true)][string]$Get,
    [Parameter(ParameterSetName = 'Get')][switch]$Fresh,
    [Parameter(ParameterSetName = 'Check')][switch]$Check,
    [Parameter(ParameterSetName = 'CachePath')][switch]$CachePath,
    [Parameter(ParameterSetName = 'SetIdentity', Mandatory = $true)][switch]$SetIdentity,
    [Parameter(ParameterSetName = 'SetIdentity')][string]$ClientId,
    [Parameter(ParameterSetName = 'SetIdentity')][string]$ClientSecret
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$TimeoutSeconds = if ($env:DOTFILES_SECRETS_TIMEOUT) { [int]$env:DOTFILES_SECRETS_TIMEOUT } else { 10 }
$LocalEnv = if ($env:DOTFILES_LOCAL_ENV) { $env:DOTFILES_LOCAL_ENV } else { Join-Path $env:USERPROFILE '.config\dotfiles\local.env' }
$IdentityFile = if ($env:DOTFILES_INFISICAL_IDENTITY) { $env:DOTFILES_INFISICAL_IDENTITY } else { Join-Path $env:LOCALAPPDATA 'dotfiles\infisical-identity.xml' }
$CacheFile = if ($env:DOTFILES_SECRETS_CACHE) { $env:DOTFILES_SECRETS_CACHE } else { Join-Path $env:TEMP 'dotfiles\secrets.env' }
$LogFile = Join-Path $env:LOCALAPPDATA 'dotfiles\secrets.log'

# stderr AND a log file, for the same reason as the POSIX script: the important
# consumer swallows stderr, so a failure there would otherwise be a silent
# missing key with no trace. Values are never logged.
function Write-Note {
    param([string]$Message)
    [Console]::Error.WriteLine("[dotfiles-secrets] $Message")
    try {
        $dir = Split-Path $LogFile -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Add-Content -LiteralPath $LogFile -Value ("{0} {1}" -f (Get-Date -Format 'o'), $Message)
    }
    catch {
        # A log that cannot be written must not take the fetch down with it.
    }
}

function Exit-Die { param([string]$m) Write-Note $m; exit 1 }
function Exit-Skip { param([string]$m) Write-Note $m; exit 78 }
function Exit-Unavailable { param([string]$m) Write-Note $m; exit 69 }

function Get-ValueFromEnvFile {
    param([string]$Name)
    if (-not (Test-Path -LiteralPath $LocalEnv)) { return $null }
    foreach ($line in Get-Content -LiteralPath $LocalEnv) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        if ($t.Substring(0, $i) -eq $Name) { return $t.Substring($i + 1) }
    }
    return $null
}

# Resolve infisical at run time rather than trusting PATH, the same fix and for
# the same reason as the POSIX script: a login-time job does not inherit an
# interactive shell's PATH, so a tool installed by a version manager is invisible
# to it. Here the extra place to look is winget's Links shim directory, which is
# on an interactive PATH but not necessarily on a scheduled task's.
function Resolve-Infisical {
    $cmd = Get-Command infisical -ErrorAction Ignore
    if ($cmd) { return $cmd.Source }
    foreach ($candidate in @(
            (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\infisical.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\infisical\infisical.exe')
        )) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

# Bounded and non-interactive, always. The POSIX script uses `timeout` and
# </dev/null; PowerShell has no timeout builtin, so this drives the process
# directly: stdin is closed so the CLI can never sit waiting on a prompt, and
# WaitForExit takes a deadline so an unreachable host cannot stall a login.
function Invoke-Bounded {
    param([string]$FilePath, [string[]]$Arguments)

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.UseShellExecute = $false

    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $stdout = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
        try { $p.Kill($true) } catch { }
        return @{ TimedOut = $true; ExitCode = 124; Output = '' }
    }
    return @{ TimedOut = $false; ExitCode = $p.ExitCode; Output = $stdout.Result }
}

# Strip ANSI escapes and other non-printable bytes. Not optional: the CLI emits
# cursor-control sequences intermittently even with --plain --silent, and a token
# carrying them produces an auth header the server rejects, which reads as
# "logged out" rather than as a parse problem. The POSIX script carries the full
# account of the afternoon that cost.
function Remove-Control {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $noAnsi = [regex]::Replace($Text, "`e\[[0-9;?]*[a-zA-Z]", '')
    return ([regex]::Replace($noAnsi, '[^ -~]', '')).Trim()
}

function Get-Identity {
    if (-not (Test-Path -LiteralPath $IdentityFile)) { return $null }
    try {
        $cred = Import-Clixml -LiteralPath $IdentityFile
    }
    catch {
        # A DPAPI blob from another user or machine cannot be decrypted, and that
        # is the designed behaviour rather than corruption — say which it is.
        Exit-Die "cannot read $IdentityFile — DPAPI blobs are bound to this user on this machine; re-run -SetIdentity here"
    }
    if ($cred -isnot [System.Management.Automation.PSCredential]) {
        Exit-Die "$IdentityFile does not contain a PSCredential — re-run -SetIdentity"
    }
    return $cred
}

function Set-Identity {
    if (-not $ClientId) { $ClientId = Read-Host 'Infisical machine identity client ID' }
    $secure = if ($ClientSecret) {
        ConvertTo-SecureString $ClientSecret -AsPlainText -Force
    }
    else {
        Read-Host 'Client secret' -AsSecureString
    }
    if (-not $ClientId) { Exit-Die 'no client ID given' }

    $dir = Split-Path $IdentityFile -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.Management.Automation.PSCredential]::new($ClientId, $secure) |
        Export-Clixml -LiteralPath $IdentityFile
    # Belt and braces: DPAPI already makes the content useless to another
    # account, but there is no reason to leave it readable either.
    Protect-FileToUser -Path $IdentityFile
    Write-Host "stored machine identity at $IdentityFile (DPAPI, this user on this machine)"
}

# Owner-only ACL with inheritance disabled. %LOCALAPPDATA% and %TEMP% are
# already per-user, so this is defence in depth rather than the primary control —
# but the primary control on the POSIX side is an explicit chmod 600, and a
# counterpart that quietly relies on a directory default is a weaker promise.
function Protect-FileToUser {
    param([string]$Path)
    try {
        $acl = Get-Acl -LiteralPath $Path
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($rule in @($acl.Access)) { $acl.RemoveAccessRule($rule) | Out-Null }
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
                [System.Security.Principal.WindowsIdentity]::GetCurrent().User,
                'FullControl', 'Allow'))
        Set-Acl -LiteralPath $Path -AclObject $acl
    }
    catch {
        Write-Note "could not tighten the ACL on $Path — it is still in a per-user directory"
    }
}

$script:Domain = $null
$script:Project = $null
$script:InfisicalEnv = $null
$script:Bin = $null
$script:Token = $null

function Initialize-Setup {
    # ORDER MATTERS, same as the POSIX script: the configuration answers "is this
    # machine supposed to have secrets at all", so it is asked first. Only then
    # does a missing binary become a fault rather than a normal state.
    $script:Domain = if ($env:INFISICAL_DOMAIN) { $env:INFISICAL_DOMAIN } else { Get-ValueFromEnvFile 'INFISICAL_DOMAIN' }
    $script:Project = if ($env:INFISICAL_PROJECT) { $env:INFISICAL_PROJECT } else { Get-ValueFromEnvFile 'INFISICAL_PROJECT' }
    # ALWAYS pass --env explicitly: the CLI defaults to "dev", and this project
    # keeps its real values in "prod", so a default silently returns a DIFFERENT,
    # smaller set rather than failing.
    $script:InfisicalEnv = if ($env:INFISICAL_ENV) { $env:INFISICAL_ENV } else { Get-ValueFromEnvFile 'INFISICAL_ENV' }
    if (-not $script:InfisicalEnv) { $script:InfisicalEnv = 'prod' }

    if (-not $script:Domain) { Exit-Skip "INFISICAL_DOMAIN is unset and not in $LocalEnv" }
    if (-not $script:Project) { Exit-Skip "INFISICAL_PROJECT is unset and not in $LocalEnv" }

    $script:Bin = Resolve-Infisical
    if (-not $script:Bin) {
        Exit-Unavailable 'infisical is configured here but no binary was found — winget install infisical.infisical'
    }

    $cred = Get-Identity
    if ($cred) {
        $plain = $cred.GetNetworkCredential().Password
        $r = Invoke-Bounded -FilePath $script:Bin -Arguments @(
            'login', '--method=universal-auth', '--plain', '--silent',
            "--domain=$($script:Domain)",
            "--client-id=$($cred.UserName)",
            "--client-secret=$plain"
        )
        if ($r.TimedOut) { Exit-Die "timed out after ${TimeoutSeconds}s exchanging the machine identity — infisical unreachable?" }
        if ($r.ExitCode -ne 0) { Exit-Die 'machine identity was rejected — has the client secret been revoked?' }
        $script:Token = Remove-Control $r.Output
        if (-not $script:Token) { Exit-Die 'machine identity exchange returned no token' }
        # Every child reads this instead of consulting the CLI's own vault, so
        # nothing here touches a credential store that could prompt.
        $env:INFISICAL_TOKEN = $script:Token
    }
}

function Invoke-Infisical {
    param([string[]]$Arguments)
    return Invoke-Bounded -FilePath $script:Bin -Arguments (
        $Arguments + @("--domain=$($script:Domain)", "--projectId=$($script:Project)", "--env=$($script:InfisicalEnv)")
    )
}

function Get-Dotenv {
    $r = Invoke-Infisical @('export', '--format=dotenv')
    if ($r.TimedOut) { Exit-Die "timed out after ${TimeoutSeconds}s exporting secrets — infisical unreachable?" }
    if ($r.ExitCode -ne 0) { Exit-Die "infisical failed exporting secrets (exit $($r.ExitCode))" }
    if (-not $r.Output) { Exit-Die 'infisical returned no secrets for this project' }
    return $r.Output
}

function Invoke-Cache {
    Initialize-Setup
    # Fetch BEFORE touching the cache: a failed refresh must leave the previous
    # cache intact, or a gateway blip empties the environment of every shell
    # opened afterwards.
    $content = Get-Dotenv

    $dir = Split-Path $CacheFile -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = "$CacheFile.$PID"
    Set-Content -LiteralPath $tmp -Value $content -NoNewline
    Protect-FileToUser -Path $tmp
    Move-Item -LiteralPath $tmp -Destination $CacheFile -Force
    $count = ($content -split "`n" | Where-Object { $_ -match '^[A-Za-z_][A-Za-z0-9_]*=' }).Count
    Write-Host "wrote $count secrets to $CacheFile"
}

function Get-FromCache {
    param([string]$Name)
    if (-not (Test-Path -LiteralPath $CacheFile)) { return $null }
    foreach ($line in Get-Content -LiteralPath $CacheFile) {
        $i = $line.IndexOf('=')
        if ($i -lt 1) { continue }
        if ($line.Substring(0, $i) -eq $Name) { return $line.Substring($i + 1) }
    }
    return $null
}

function Invoke-Get {
    param([string]$Name)
    # Validated before it reaches any interpolation, exactly as the POSIX script
    # validates before its eval. This is a security boundary, not a nicety.
    if ($Name -notmatch '^[A-Za-z0-9_]+$') { Exit-Die "invalid secret name: $Name" }

    if (-not $Fresh) {
        $fromEnv = (Get-Item -LiteralPath "Env:$Name" -ErrorAction Ignore).Value
        if ($fromEnv) { Write-Output $fromEnv; return }
        $fromCache = Get-FromCache $Name
        if ($fromCache) { Write-Output $fromCache; return }
    }

    Initialize-Setup
    $r = Invoke-Infisical @('secrets', 'get', $Name, '--plain', '--silent')
    if ($r.TimedOut) { Exit-Die "timed out after ${TimeoutSeconds}s fetching $Name — infisical unreachable?" }
    if ($r.ExitCode -ne 0) { Exit-Die "infisical failed fetching $Name (exit $($r.ExitCode))" }
    $value = Remove-Control $r.Output
    if (-not $value) { Exit-Die "infisical returned nothing for $Name — does that secret exist in the project?" }
    Write-Output $value
}

function Invoke-Check {
    Initialize-Setup
    Write-Host "  domain:  $($script:Domain)"
    Write-Host "  project: $($script:Project)"
    Write-Host "  env:     $($script:InfisicalEnv)"
    # Name the resolved binary, not just that one exists: a winget Links shim and
    # a PATH install behave identically here but differ completely in whether a
    # scheduled task can see them, which is the failure this line exposes.
    Write-Host "  binary:  $($script:Bin)"
    if ($script:Token) {
        Write-Host '  auth:    machine identity (DPAPI, no prompt)'
    }
    else {
        Write-Host "  auth:    CLI vault — no machine identity at $IdentityFile"
    }
    Write-Host "  cache:   $CacheFile$(if (Test-Path -LiteralPath $CacheFile) { '' } else { ' (absent)' })"
    $r = Invoke-Infisical @('secrets', '--silent')
    if ($r.TimedOut) { Exit-Die "timed out after ${TimeoutSeconds}s — infisical unreachable" }
    if ($r.ExitCode -ne 0) { Exit-Die "cannot fetch (exit $($r.ExitCode))" }
    Write-Host '  OK fetch works'
}

switch ($PSCmdlet.ParameterSetName) {
    'Cache' { Invoke-Cache }
    'Get' { Invoke-Get $Get }
    'CachePath' { Write-Output $CacheFile }
    'SetIdentity' { Set-Identity }
    default { Invoke-Check }
}
