<#
.SYNOPSIS
    Run metapac with this repo's Windows host key. The pwsh twin of the shells'
    metapac wrapper.

.DESCRIPTION
    metapac selects its per-host tables by HOSTNAME and has no OS detection, so
    this repo keys them by generic OS name instead — `arch`, `macos`,
    `wsl-ubuntu`, `windows`. Real machine hostnames must never reach the tables:
    the repo is published, and a hostname is infrastructure disclosure.

    On Linux and macOS `commands/.local/bin/metapac-hostname-key` computes the
    key from `uname` + `lspci` + DOTFILES_PROFILE, and both the mise task and
    every shell's wrapper call it so the key cannot drift between them. That
    script is POSIX sh and reads /proc, so it does not run here. Windows needs no
    detection anyway — there is exactly one key, `windows`, so it is a constant.

    Config path needs no flag: metapac reads the OS-native config directory,
    which on Windows is %APPDATA%\metapac — exactly where dotfiles-link.ps1 maps
    the metapac package. (That same OS-native lookup is what makes macOS need a
    symlink from ~/.config/metapac; see CLAUDE.md.)

.PARAMETER Rest
    Forwarded verbatim to metapac, e.g. `sync`, `unmanaged`, `backends`. NOT
    named `Args`: `$Args` is a PowerShell automatic variable, and shadowing it
    inside an advanced function is a trap with no upside.

.EXAMPLE
    pwsh -File windows\metapac.ps1 unmanaged

.EXAMPLE
    pwsh -File windows\metapac.ps1 sync

.NOTES
    NEVER run `clean` through this. winget has no explicit-vs-dependency
    distinction, so `winget list` returns runtimes and redistributables that this
    repo deliberately does not declare — `clean` would offer to uninstall the
    Visual C++ runtime. groups/windows.toml carries the full reasoning.
#>

#Requires -Version 7.0

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# `clean` is refused here rather than merely warned about, and the check comes
# BEFORE the PATH check on purpose: a guard that only fires once the tool is
# installed is a guard you cannot test on the machine you are setting up.
if ($Rest -contains 'clean') {
    Write-Error @'
Refusing to run `metapac clean` on Windows.

winget has no explicit-vs-dependency distinction, so `winget list` returns
runtimes and redistributables (VCRedist, VCLibs, UI.Xaml, .NET) that this repo
deliberately does not declare. `clean` would offer to uninstall them.

If you really mean it, read `metapac unmanaged` first and then call the binary
directly: metapac --hostname windows clean
'@
    exit 1
}

if (-not (Get-Command metapac -ErrorAction SilentlyContinue)) {
    Write-Error @'
metapac is not on PATH.

There is no winget package for it, so install it with cargo (the same answer as
macOS, where brew has no formula either):

    cargo install metapac

cargo itself comes from rustup; `winget install Rustlang.Rustup` if it is absent.
'@
    exit 127
}

& metapac --hostname windows @Rest
exit $LASTEXITCODE
