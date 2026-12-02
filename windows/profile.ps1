<#
    windows/profile.ps1 — the tracked content of the pwsh 7 profile.

    THIS FILE IS NOT $PROFILE, AND IT IS NOT LINKED THERE.

    On this machine $PROFILE resolves to

        C:\Users\<user>\OneDrive\Documents\PowerShell\profile.ps1

    because the Documents folder is OneDrive-redirected, and pwsh derives the
    profile path from [Environment]::GetFolderPath("MyDocuments") with no way to
    override it. The plan's own risk list says to keep linker targets out of
    OneDrive, and it is right: OneDrive does not reliably preserve a symlink (it
    is liable to upload the target's content instead), it would sync this repo's
    file to every other machine on the account, and a sync conflict would rewrite
    a tracked file behind the stow symlink.

    So the seam is a dot-source instead of a link. $PROFILE stays a small real
    file, machine-local and untracked, containing one guarded line:

        if (Test-Path "$HOME\dotfiles\windows\profile.ps1") { . "$HOME\dotfiles\windows\profile.ps1" }

    The Test-Path guard is not decoration: that stub DOES sync to every other
    machine on the OneDrive account, where the path will not exist, and without
    the guard each of those machines gets an error on every pwsh launch. An
    absolute path in the stub is acceptable for the same reason ~/.gitconfig.local
    carries one — it is untracked and machine-local, and the repo rule it would
    otherwise break ("no absolute paths in configs") is about tracked files.

    Everything here must be safe to run on a machine where none of it is
    installed yet: a profile that fails takes the shell's usability with it.
#>

# ---------------------------------------------------------------------------
# mise
# ---------------------------------------------------------------------------
# Guarded, because the winget package (jdx.mise, declared in
# metapac/.config/metapac/groups/windows.toml) may not be installed yet on a
# fresh machine, and a profile that throws on a missing tool is worse than one
# that silently does less.
#
# This affects pwsh sessions ONLY. Putting mise's shims on PATH for GUI apps is a
# persistent user-environment change, which a profile cannot make on their behalf
# — see windows/README.md for that one-time bootstrap command. A profile that
# rewrote persistent environment on every launch would be the wrong shape.
# -ErrorAction Ignore, not SilentlyContinue: both suppress the message, but
# SilentlyContinue still appends to $Error, so on a machine without mise every
# pwsh launch would leave a spurious "term 'mise' is not recognized" entry at the
# top of $Error for the user to trip over while debugging something else.
if ($null -ne (Get-Command mise -ErrorAction Ignore)) {
    (& mise activate pwsh) -join "`n" | Out-String | Invoke-Expression
}

# ---------------------------------------------------------------------------
# metapac
# ---------------------------------------------------------------------------
# Every shell in this repo wraps metapac so the per-host key cannot drift between
# entry points (fish, bash, zsh and nushell all do it); this is the pwsh one. It
# delegates to windows/metapac.ps1, which is also what carries the refusal to run
# `clean` here — winget has no explicit-vs-dependency distinction, so `clean`
# would offer to uninstall the Visual C++ runtime.
function metapac {
    $wrapper = Join-Path $PSScriptRoot 'metapac.ps1'
    if (Test-Path -LiteralPath $wrapper) {
        & $wrapper @args
    }
    else {
        & metapac.exe --hostname windows @args
    }
}

# ---------------------------------------------------------------------------
# secrets
# ---------------------------------------------------------------------------
# Read the login-time cache, never fetch. This is the same hard constraint the
# POSIX shells follow: a network call in shell startup hangs every new terminal
# when the gateway is unreachable, so the fetch lives in a login-time job
# (dotfiles-secrets.ps1 -Cache) and the shell only ever reads the file it wrote.
#
# Parsed line by line, NOT dot-sourced: the file is plain KEY=VALUE by design
# (the POSIX side needs systemd's environment.d to read the same shape), and
# executing a credentials file as code is a hazard with no upside.
function Import-DotfilesSecrets {
    [CmdletBinding()]
    param([switch]$Quiet)

    $cache = Join-Path $env:TEMP 'dotfiles\secrets.env'
    if (-not (Test-Path -LiteralPath $cache)) {
        if (-not $Quiet) { Write-Verbose "no secrets cache at $cache" }
        return
    }
    foreach ($line in Get-Content -LiteralPath $cache) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        $name = $t.Substring(0, $i)
        # Same validation as the POSIX readers: anything that is not a plain
        # variable name is skipped, so a stray line cannot become an assignment.
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { continue }
        Set-Item -Path "Env:$name" -Value $t.Substring($i + 1)
    }
}

Import-DotfilesSecrets -Quiet

# Re-read after rotating a key, the counterpart of the shells' `secrets-load`.
function secrets-load { Import-DotfilesSecrets }

# Refresh the cache then reload it — the counterpart of `secrets-refresh`. There
# is no systemctl here, so it calls the cache writer directly, exactly as the
# macOS path does.
function secrets-refresh {
    $writer = Join-Path $PSScriptRoot 'dotfiles-secrets.ps1'
    if (Test-Path -LiteralPath $writer) {
        & $writer -Cache
        Import-DotfilesSecrets
    }
    else {
        Write-Error "not found: $writer"
    }
}
