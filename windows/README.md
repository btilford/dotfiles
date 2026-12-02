# windows

The Windows half of this repo. **Not a stow package** — `stow` only targets
`$HOME`, and the whole point here is that a Windows app does *not* read
`~/.config`. Like `greeter/`, this directory is listed in `stow-status.sh`'s
`not_packages`, so `mise run status` will never report it as unstowed.

| File | What it is |
| --- | --- |
| `dotfiles-link.ps1` | the stow stand-in |
| `metapac.ps1` | metapac with this host's key, and a refusal to run `clean` |
| `profile.ps1` | the tracked content of the pwsh profile (dot-sourced, never linked) |
| `dotfiles-secrets.ps1` | the Windows counterpart of `commands/.local/bin/dotfiles-secrets` |
| `install-secrets-task.ps1` | registers the logon task that fills the secrets cache |

Nothing here is stowed, and nothing here runs itself. Everything is idempotent
and supports `-WhatIf` where it changes anything.

## `dotfiles-link.ps1` — the stow stand-in

```powershell
# always look first
pwsh -File windows\dotfiles-link.ps1 -WhatIf

pwsh -File windows\dotfiles-link.ps1                     # wezterm, metapac, git
pwsh -File windows\dotfiles-link.ps1 -Package wezterm
pwsh -File windows\dotfiles-link.ps1 -Force              # move a real file aside
pwsh -File windows\dotfiles-link.ps1 -Delete             # unlink
```

It runs from the **Windows clone** (`%USERPROFILE%\dotfiles`), not from the WSL
one: a link must point at a path Windows programs can follow, and
`\\wsl.localhost\…` is not that.

### Why not GNU stow

MSYS2's stow copies instead of linking by default. The deciding reason is
different though: stow has **one target directory per run** and no way to
rewrite a path per package, and metapac on Windows reads
`%APPDATA%\metapac` — it ignores `XDG_CONFIG_HOME` entirely. The per-package
target map is the part stow cannot express.

### What it reproduces from the Linux side

| Linux | Here |
| --- | --- |
| `--no-folding` | only **files** are linked; every parent is a real directory |
| `.stow-local-ignore` | honoured per package, with stow's matching rule |
| `.stow-frozen` | honoured: a frozen target that already exists is left alone |
| `stow -D` | `-Delete`, which removes **only** links pointing into this repo |

**`--no-folding` is not a style choice.** A directory symlink would make the
whole subtree the repo's, and deleting a file "inside" it deletes it out of the
working tree — the FOLDED hazard that removed 20 tracked files on 2026-08-12.
Keeping directories real is also what lets an untracked local file sit beside a
linked one; verified here that `-Delete` leaves such a file alone.

**stow's ignore rule is not the obvious one**, and the script implements it
rather than approximating: a pattern containing `/` matches the path relative to
the package, a pattern without one matches the **basename**, and the match is
anchored at both ends. So `README.*` ignores `README.md` anywhere in the
package, while `^\.config/aerc/accounts\.conf$` pins exactly one file. A
package-local ignore file **replaces** the built-in list instead of adding to
it — the same trap documented in the packages themselves.

**Frozen means the owning program writes it and the repo only seeds it.** On
Linux `git update-index --skip-worktree` absorbs the churn; Windows has no
equivalent in play here, so the linker simply refuses to replace a target that
already exists for a frozen path, and says so.

### The target map

| Package | Target | Why |
| --- | --- | --- |
| `wezterm` | `%USERPROFILE%\.config\wezterm\` | WezTerm reads this path on Windows; it replaces the `WEZTERM_CONFIG_FILE` workaround |
| `metapac` | `%APPDATA%\metapac\` | metapac reads the OS-native config dir and ignores XDG |
| `git` | `%USERPROFILE%\` | Git for Windows reads `~/.gitconfig` and `~/.config/git/*` with `HOME=%USERPROFILE%` |

**`git` is deliberately last.** Its hooks and credential helpers are POSIX shell
(`git/.local/bin/*`, the `templateDir` hooks) and run under Git for Windows'
bundled `sh`, which nothing here has verified yet. Linking it also replaces the
temporary `%USERPROFILE%\.gitconfig` include stub. If git goes wrong it goes
wrong after everything else has already succeeded, and
`%USERPROFILE%\.gitconfig.local` — the untracked file holding the GCM PAT-mode
block — is never touched either way.

**There is no `mise` entry, because there is no mise stow package.** mise's
global config is `~/.config/mise/config.toml`, which mise itself rewrites on
every `mise use -g`; it is machine-local and untracked on every host. Windows
needs mise **activated in `$PROFILE`** instead, which is a separate step.

Packages WSL already stows from the Linux clone (bash, fish, zsh, tmux, nvim, …)
are deliberately absent: linking them into the Windows profile as well would
give one tool's config two owners.

### Requirements

- **pwsh 7+** (`#Requires -Version 7.0`). Verified on 7.6.9.
- **Developer Mode on**, so symlinks need no elevation. The script checks
  `HKLM\…\AppModelUnlock\AllowDevelopmentWithoutDevLicense` and warns when it is
  off rather than failing — an elevated shell works too, but running this repo's
  code as admin to link a dotfile is the wrong trade.

### Test seam

`-TargetRoot` and `-AppDataRoot` default to `%USERPROFILE%` and `%APPDATA%` and
exist so the linker can be exercised without touching the live profile — the
same "env first, fixed path as fallback" rule the rest of the repo follows:

```powershell
pwsh -File windows\dotfiles-link.ps1 -TargetRoot C:\temp\t -AppDataRoot C:\temp\t\AppData
```

Verified that way on glacial (2026-12-02): 50 links created, a second run
reports `50 already ok`, `-Delete` removes exactly those 50 and leaves an
untracked neighbour and a `.pre-dotfiles` file in place, a real file in a target
is reported as a conflict and exits 1, `-Force` moves it aside, and a frozen
path with an existing target is kept.

## `metapac.ps1` — packages

```powershell
pwsh -File windows\metapac.ps1 unmanaged
pwsh -File windows\metapac.ps1 sync
```

metapac keys its tables by hostname and has no OS detection, so this repo keys
them by generic OS name — and a real hostname must never reach a published repo.
On Linux and macOS `commands/.local/bin/metapac-hostname-key` computes the key;
that script is POSIX sh and reads `/proc`, so this wrapper supplies the constant
`windows` instead. No `--config-dir` is needed: metapac reads the OS-native
config directory, which on Windows is `%APPDATA%\metapac` — exactly where the
linker maps the metapac package.

**`clean` is refused here, and the refusal comes before the "is metapac
installed" check** so it holds on a machine you are still setting up. The reason
is a property of winget, not of this machine: unlike pacman (`-Qe`) and apt
(`apt-mark showmanual`), **winget has no explicit-vs-dependency distinction**, so
`winget list` returns runtimes and redistributables (VCRedist, VCLibs, UI.Xaml,
.NET) that `groups/windows.toml` deliberately does not declare. `clean` would
offer to uninstall the Visual C++ runtime. Expect `unmanaged` to be noisy here;
that is the designed trade, and the group file carries the full reasoning.

## `profile.ps1` — the pwsh profile, dot-sourced not linked

**`$PROFILE` is inside OneDrive on this machine**
(`C:\Users\<user>\OneDrive\Documents\PowerShell\profile.ps1`), because
Documents is OneDrive-redirected and pwsh derives the path from
`GetFolderPath("MyDocuments")` with no override. The plan's risk list says to
keep linker targets out of OneDrive and it is right: OneDrive does not reliably
preserve a symlink, it would sync a repo file to every machine on the account,
and a sync conflict would rewrite tracked source through the link.

So `$PROFILE` stays a small untracked real file holding one guarded line:

```powershell
if (Test-Path "$HOME\dotfiles\windows\profile.ps1") { . "$HOME\dotfiles\windows\profile.ps1" }
```

The `Test-Path` guard matters: that stub **does** sync to the account's other
machines, where the path will not exist, and without it each of them errors on
every pwsh launch.

What the profile does: activates mise when it is installed, defines the `metapac`
wrapper (as every other shell in this repo does), and reads the secrets cache.
It never fetches — same hard rule as the POSIX shells.

Putting mise's shims on PATH **for GUI apps** is a persistent user-environment
change, which a profile should not make on every launch. One-time, per machine:

```powershell
[Environment]::SetEnvironmentVariable('PATH',
  "$env:LOCALAPPDATA\mise\shims;" + [Environment]::GetEnvironmentVariable('PATH','User'), 'User')
```

## `dotfiles-secrets.ps1` — secrets, and the logon task

Read `commands/.local/bin/dotfiles-secrets` first; the reasoning is identical and
is not repeated. Two things differ on Windows.

**The credential store is DPAPI.** The POSIX side keeps the machine identity in a
mode-0600 file; NTFS has no mode bits, so this stores a `PSCredential` (client id
as user name, client secret as password) via `Export-Clixml`, which encrypts the
secret to this user on this machine — copy the file elsewhere and it is an
unusable blob. Verified: the secret does not appear in the file, it round-trips
in place, and the file ends up with a single owner-only ACL entry and inheritance
disabled. Not SecretManagement/SecretStore: that is two modules to install and a
vault password to unlock, which reintroduces the prompt-at-login problem the
Linux side spent two attempts removing.

```powershell
pwsh -File windows\dotfiles-secrets.ps1 -SetIdentity     # prompts; stores to %LOCALAPPDATA%
pwsh -File windows\dotfiles-secrets.ps1 -Check
pwsh -File windows\dotfiles-secrets.ps1 -Cache
pwsh -File windows\dotfiles-secrets.ps1 -Get NAME [-Fresh]
```

**The exit-code contract is deliberately the same as POSIX**, because that is
what lets a consumer treat the two alike: `0` fetched, `78` nothing configured
here, `69` configured but no infisical binary, `1` the fetch failed. Verified on
this machine: 78 with no configuration, 69 with configuration and no binary.

`install-secrets-task.ps1` registers the logon job — the counterpart of
`dotfiles-secrets.service` and `com.dotfiles.secrets.plist`:

```powershell
pwsh -File windows\install-secrets-task.ps1 -WhatIf
pwsh -File windows\install-secrets-task.ps1
pwsh -File windows\install-secrets-task.ps1 -Remove
```

Its action is a `-Command` wrapper rather than a bare `-File` call for one
reason: **Task Scheduler judges failure by exit code**, so with retries enabled
it would re-run 78 and 69 forever — neither of which can clear by waiting. The
wrapper maps both to 0 and lets a real failure through, exactly as the macOS
plist does. Linux is the only platform that can afford to fail on 69, because
`StartLimitBurst` bounds its retries there.

### Known gaps

- `-Delete` does not remove directories it created, only links.
- No `--adopt` equivalent: a real file is either reported or moved aside, never
  pulled into the repo.
- Nothing re-runs the linker automatically. `dotfiles-sync` is bash over ssh and
  covers the WSL side only; a Windows pass is still to come.
- **`dotfiles-secrets.ps1`'s fetch path is unverified.** infisical is not
  installed on Windows yet (`infisical.infisical` is declared in
  `groups/windows.toml`) and the `glacial-windows` client secret is held by the
  user, so only the no-config (78), no-binary (69), cache-path, DPAPI round-trip
  and timeout-and-kill paths have been exercised. `-SetIdentity` then `-Check` is
  what closes that out.
- The `windows` metapac key enables **only** the winget backend. Adding `mise`
  there is a follow-up: mise belongs on PATH for GUI apps, but nothing has yet
  decided which tools it should own on Windows, and an enabled backend with no
  declarations reports every global tool as unmanaged.
