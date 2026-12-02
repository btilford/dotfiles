<#
.SYNOPSIS
    Link this repo's packages into their Windows locations. The stow stand-in.

.DESCRIPTION
    GNU stow is not used on Windows for two reasons. MSYS2's stow copies rather
    than links by default, and more importantly a Windows app looks for its
    config where Windows puts config -- %APPDATA% -- not in ~/.config. stow has
    one target directory per run and no way to rewrite a path per package, so
    the per-package target map below is the part that cannot be delegated to it.

    What this reproduces from the Linux side, deliberately:

      --no-folding   Only FILES are ever linked. Every parent directory is
                     created as a real directory, so an untracked local file
                     (local.env, a tool's own state) can sit beside a linked one
                     and survives -Delete. A directory symlink would make the
                     whole subtree the repo's, and deleting a file "inside" it
                     would delete it out of the working tree -- the FOLDED
                     hazard that cost 20 tracked files on 2026-08-12. Read the
                     "--no-folding does not protect a package that was already
                     folded" section of CLAUDE.md before changing this.

      .stow-local-ignore   Honoured per package, with stow's matching rule.
      .stow-frozen         Honoured: a frozen path whose target already exists
                           is left alone, never clobbered.

    It is NOT a general stow clone: no tree folding, no --adopt, no dotfiles
    translation. It links the files this repo owns to where Windows reads them,
    reports anything it will not touch, and changes nothing else.

.PARAMETER Package
    Packages to link, in the given order. Defaults to $DefaultPackages below,
    which ends with git for the reason documented there.

.PARAMETER Delete
    Remove links instead of creating them. Only symlinks that point into THIS
    repo are removed; a real file or a link pointing elsewhere is reported and
    left alone.

.PARAMETER Force
    When a real (non-link) file occupies a target, move it aside to
    <name>.pre-dotfiles and link over it. Without this, such a target is
    reported as a conflict and skipped.

.PARAMETER TargetRoot
    Where $HOME-rooted paths go. Defaults to $env:USERPROFILE. This exists as a
    test seam -- the same "env first, fixed path as fallback" rule the rest of
    the repo follows -- so the linker can be exercised against a scratch
    directory instead of the live profile:

        pwsh -File windows\dotfiles-link.ps1 -TargetRoot C:\temp\t -AppDataRoot C:\temp\t\AppData

.PARAMETER AppDataRoot
    Where %APPDATA%-rooted paths go. Defaults to $env:APPDATA. Same purpose.

.EXAMPLE
    pwsh -File windows\dotfiles-link.ps1 -WhatIf
    Print every action without touching the filesystem. Do this first.

.EXAMPLE
    pwsh -File windows\dotfiles-link.ps1 -Package wezterm,metapac

.NOTES
    Symlinks need either elevation or Developer Mode. Developer Mode is the
    supported path here and the script checks for it, because requiring an admin
    shell for a dotfiles link would mean running this repo's code as admin.
#>

#Requires -Version 7.0

[CmdletBinding(SupportsShouldProcess)]
param(
    [string[]]$Package,
    [switch]$Delete,
    [switch]$Force,
    [string]$TargetRoot = $env:USERPROFILE,
    [string]$AppDataRoot = $env:APPDATA
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

# Opt-in, not "every package". A Linux package is linked because $HOME is the
# target for all of them; here a package earns a line only when a Windows
# program actually reads what it contains.
#
# git is LAST on purpose. Its hooks and credential helpers are POSIX shell
# (git/.local/bin/*, the templateDir hooks), and on Windows they run under Git
# for Windows' bundled sh, which nothing here has verified yet. Linking it also
# replaces the temporary %USERPROFILE%\.gitconfig include stub that currently
# carries the GCM setup -- so if git's link goes wrong, it goes wrong after
# everything else already succeeded, and %USERPROFILE%\.gitconfig.local (which
# holds the PAT-mode credential block and is never tracked) is untouched either
# way.
#
# NOT in this list, and why:
#   mise     there is no mise stow package in this repo. The global config at
#            ~/.config/mise/config.toml is machine-local and untracked (mise
#            rewrites it on every `mise use -g`), so there is nothing to link.
#            The plan note that called for linking it was written from the
#            Linux side; Windows needs mise ACTIVATED in $PROFILE instead,
#            which is a separate step.
#   bash/fish/zsh/tmux/nvim/...
#            WSL already stows these from the Linux clone. Linking them into the
#            Windows profile too would give two owners for one tool's config.
$DefaultPackages = @('wezterm', 'metapac', 'git')

# Per-package path rewriting: <prefix in the package> -> <root>\<prefix on Windows>.
#
# 'Home' means $TargetRoot, 'AppData' means $AppDataRoot. A package with no entry
# maps straight to $TargetRoot, which is what the Linux side does with $HOME.
#
# metapac is the one that needs it: it reads its config from the OS-native
# directory and ignores XDG_CONFIG_HOME, so on Windows that is
# %APPDATA%\metapac. The same mismatch on macOS is bridged per machine with a
# symlink from ~/.config/metapac (see CLAUDE.md); here the linker can simply put
# the files in the right place to begin with.
$TargetMap = @{
    metapac = @(
        @{ From = '.config/metapac/'; Root = 'AppData'; To = 'metapac/' }
    )
}

# stow's built-in ignore list, trimmed to what this repo actually carries. Used
# only for a package with no .stow-local-ignore of its own -- exactly like stow,
# where a package-local file REPLACES this list rather than adding to it. That
# replacement rule is why several packages here repeat 'README.*'.
$DefaultIgnore = @(
    '\.stow-local-ignore',
    '\.gitignore',
    'README.*',
    'CLAUDE\.md',
    '\.DS_Store',
    '.*~'
)

function Get-IgnorePattern {
    param([string]$PackagePath)

    $file = Join-Path $PackagePath '.stow-local-ignore'
    if (-not (Test-Path -LiteralPath $file)) {
        return $DefaultIgnore
    }
    $lines = Get-Content -LiteralPath $file |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -ne '' -and -not $_.StartsWith('#') }
    # .stow-local-ignore itself is never installed, whatever the file says.
    return @($lines) + @('\.stow-local-ignore')
}

function Test-Ignored {
    param([string]$RelativePath, [string[]]$Pattern)

    # stow's rule, and it is not the obvious one: a pattern containing a slash is
    # matched against the path relative to the package, a pattern without one
    # against the BASENAME alone -- and the match is anchored at both ends. So
    # 'README.*' ignores README.md anywhere in the package, while
    # '^\.config/aerc/accounts\.conf$' pins exactly one file. Getting the anchor
    # wrong would make 'fish_variables' also ignore 'fish_variables.bak', and
    # getting the basename rule wrong would make it ignore nothing at all.
    $leaf = Split-Path $RelativePath -Leaf
    foreach ($p in $Pattern) {
        $subject = if ($p.Contains('/')) { $RelativePath } else { $leaf }
        if ($subject -match "^(?:$p)$") {
            return $true
        }
    }
    return $false
}

function Get-FrozenPath {
    param([string]$Root)

    $file = Join-Path $Root '.stow-frozen'
    if (-not (Test-Path -LiteralPath $file)) {
        return @()
    }
    Get-Content -LiteralPath $file |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -ne '' -and -not $_.StartsWith('#') }
}

function Resolve-Target {
    param([string]$PackageName, [string]$RelativePath)

    if ($TargetMap.ContainsKey($PackageName)) {
        foreach ($rule in $TargetMap[$PackageName]) {
            if ($RelativePath.StartsWith($rule.From)) {
                $rest = $RelativePath.Substring($rule.From.Length)
                $root = if ($rule.Root -eq 'AppData') { $AppDataRoot } else { $TargetRoot }
                return Join-Path $root ((($rule.To + $rest)) -replace '/', '\')
            }
        }
    }
    return Join-Path $TargetRoot ($RelativePath -replace '/', '\')
}

function Get-LinkTarget {
    param([string]$Path)

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    if ($item.LinkType -ne 'SymbolicLink') { return $null }
    # Target is a string[] on some versions and a string on others.
    $t = $item.Target
    if ($t -is [array]) { return $t[0] }
    return $t
}

function Test-DeveloperMode {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
    $value = (Get-ItemProperty -Path $key -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue)
    return ($null -ne $value -and $value.AllowDevelopmentWithoutDevLicense -eq 1)
}

$script:Counts = @{ linked = 0; ok = 0; skipped = 0; conflict = 0; removed = 0; frozen = 0 }

function Write-Action {
    param([string]$Kind, [string]$Message)

    $color = switch ($Kind) {
        'link' { 'Green' }
        'ok' { 'DarkGray' }
        'skip' { 'Yellow' }
        'conflict' { 'Red' }
        'remove' { 'Green' }
        default { 'Gray' }
    }
    Write-Host ("  {0,-9} {1}" -f $Kind, $Message) -ForegroundColor $color
}

if (-not (Test-DeveloperMode)) {
    Write-Warning @'
Developer Mode is off, so creating a symlink needs an elevated shell.
Turn it on: Settings > System > For developers > Developer Mode.
Checked via HKLM\...\AppModelUnlock\AllowDevelopmentWithoutDevLicense.
Continuing: -WhatIf still works, and an elevated shell would too.
'@
}

$packages = if ($Package) { $Package } else { $DefaultPackages }
$frozen = Get-FrozenPath -Root $RepoRoot

Write-Host "repo:   $RepoRoot"
Write-Host "target: $TargetRoot"
Write-Host "appdata: $AppDataRoot"

foreach ($name in $packages) {
    $packagePath = Join-Path $RepoRoot $name
    if (-not (Test-Path -LiteralPath $packagePath -PathType Container)) {
        Write-Warning "no such package: $name"
        continue
    }

    Write-Host ""
    Write-Host "[$name]" -ForegroundColor Cyan

    $patterns = Get-IgnorePattern -PackagePath $packagePath
    $files = Get-ChildItem -LiteralPath $packagePath -Recurse -File -Force

    if (-not $files) {
        Write-Warning "$name contains no files"
        continue
    }

    foreach ($file in $files) {
        $rel = $file.FullName.Substring($packagePath.Length + 1) -replace '\\', '/'

        if (Test-Ignored -RelativePath $rel -Pattern $patterns) {
            continue
        }

        $target = Resolve-Target -PackageName $name -RelativePath $rel
        $existingLink = Get-LinkTarget -Path $target
        $exists = Test-Path -LiteralPath $target

        if ($Delete) {
            if (-not $exists) { continue }
            if ($null -eq $existingLink) {
                Write-Action 'skip' "$target is a real file, not ours"
                $script:Counts.skipped++
                continue
            }
            if (-not $existingLink.StartsWith($RepoRoot, [StringComparison]::OrdinalIgnoreCase)) {
                Write-Action 'skip' "$target links outside this repo"
                $script:Counts.skipped++
                continue
            }
            if ($PSCmdlet.ShouldProcess($target, 'remove symlink')) {
                Remove-Item -LiteralPath $target -Force
            }
            Write-Action 'remove' $target
            $script:Counts.removed++
            continue
        }

        # A frozen file is one the OWNING PROGRAM rewrites in place; the repo only
        # supplies a starting point. If something already sits at the target, that
        # copy is the live one and this must not touch it -- the Linux side gets the
        # same protection from skip-worktree, which has no Windows equivalent here.
        if ($frozen -contains "$name/$rel" -and $exists -and $null -eq $existingLink) {
            Write-Action 'skip' "$target frozen, local copy kept"
            $script:Counts.frozen++
            continue
        }

        if ($null -ne $existingLink) {
            if ($existingLink -eq $file.FullName) {
                Write-Action 'ok' $target
                $script:Counts.ok++
                continue
            }
            Write-Action 'conflict' "$target links to $existingLink"
            $script:Counts.conflict++
            continue
        }

        if ($exists) {
            if (-not $Force) {
                Write-Action 'conflict' "$target exists (real file) -- re-run with -Force to move it aside"
                $script:Counts.conflict++
                continue
            }
            $aside = "$target.pre-dotfiles"
            if ($PSCmdlet.ShouldProcess($target, "move aside to $aside")) {
                Move-Item -LiteralPath $target -Destination $aside -Force
            }
            Write-Action 'skip' "moved aside: $aside"
        }

        $parent = Split-Path $target -Parent
        if (-not (Test-Path -LiteralPath $parent)) {
            # Real directory, never a link. See --no-folding in the header.
            if ($PSCmdlet.ShouldProcess($parent, 'create directory')) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
        }

        if ($PSCmdlet.ShouldProcess($target, "link -> $($file.FullName)")) {
            New-Item -ItemType SymbolicLink -Path $target -Value $file.FullName -Force | Out-Null
        }
        Write-Action 'link' "$target -> $($file.FullName)"
        $script:Counts.linked++
    }
}

Write-Host ""
Write-Host ("summary: {0} linked, {1} already ok, {2} removed, {3} frozen, {4} skipped, {5} conflicts" -f `
        $script:Counts.linked, $script:Counts.ok, $script:Counts.removed, `
        $script:Counts.frozen, $script:Counts.skipped, $script:Counts.conflict)

# A conflict is the one outcome a caller must be able to act on, so it is the
# only thing that changes the exit code. Nothing here is fatal: the run links
# everything it can and reports the rest, which is what makes a second run after
# fixing one conflict safe and idempotent.
if ($script:Counts.conflict -gt 0) { exit 1 }
exit 0
