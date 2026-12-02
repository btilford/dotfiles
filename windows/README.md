# windows

The Windows half of this repo. **Not a stow package** — `stow` only targets
`$HOME`, and the whole point here is that a Windows app does *not* read
`~/.config`. Like `greeter/`, this directory is listed in `stow-status.sh`'s
`not_packages`, so `mise run status` will never report it as unstowed.

Current contents: the linker. The rest of the Windows side (a `windows` metapac
key, mise activation in `$PROFILE`, a PowerShell `dotfiles-secrets`) is not
written yet.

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

### Known gaps

- `-Delete` does not remove directories it created, only links.
- No `--adopt` equivalent: a real file is either reported or moved aside, never
  pulled into the repo.
- Nothing re-runs this automatically. `dotfiles-sync` is bash over ssh and
  covers the WSL side only; a Windows pass is still to come.
