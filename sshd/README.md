# sshd — key-only inbound SSH

**Not a stow package.** stow only targets `$HOME`, so
`etc/ssh/sshd_config.d/00-dotfiles-hardening.conf` is copied into `/etc` by
`mise run setup:sshd` (`mise-scripts/setup-sshd.sh`). Re-run the task after
editing it. Same shape as `greeter/`.

One file, three platforms: macOS, Linux (Arch) and WSL (Ubuntu).

## Use

```sh
# 1. From EACH machine that will connect, while passwords still work:
ssh-copy-id <you>@<this-host>

# 2. On this machine:
mise run setup:sshd -- --dry-run    # plan + rendered file, no sudo
mise run setup:sshd                 # install; sshd left on/off as found
mise run setup:sshd -- --enable     # also turn sshd on, and on at boot
```

`--allow-users "a b"` sets `AllowUsers` (default: whoever runs the task — the
template holds a placeholder so no username is committed). `--force` skips the
lockout guard.

## What the task guarantees

- **Lockout guard.** It refuses to switch passwords off while your
  `~/.ssh/authorized_keys` has no key in it, and warns about the modes that make
  sshd's `StrictModes` ignore a key without saying so.
- **`sshd -t` before keeping it.** A rejected config is rolled back to the
  previous file, or removed if there was none.
- **`sshd -T` after.** sshd keeps the *first* value it reads for a keyword, so
  the file is named `00-` to sort ahead of Apple's `100-macos.conf` and Ubuntu's
  `50-cloud-init.conf` (which can set `PasswordAuthentication yes`). The ordering
  is not trusted: the task reads back the effective values and fails if anything
  earlier overrides them.
- **It never edits `/etc/ssh/sshd_config`.** That belongs to the OS package and
  is replaced on upgrade. If it lacks the `Include /etc/ssh/sshd_config.d/*`
  line, the task stops and says so.
- **It never installs packages.** `openssh` (Arch) and `openssh-server`
  (WSL Ubuntu) are declared in metapac; the task reports which one is missing.

## Per platform

| | Service | Applying a change | `--enable` |
| --- | --- | --- | --- |
| macOS | launchd `com.openssh.sshd` | nothing — launchd runs sshd per connection (`Wait=false`), so the next connection reads the new file and live sessions are untouched | `systemsetup -setremotelogin on`, falling back to `launchctl enable` + `bootstrap` when the terminal lacks Full Disk Access |
| Arch | `sshd.service` | `try-reload-or-restart` (no-op when stopped) | `enable --now` |
| Ubuntu / WSL + systemd | `ssh.service`, socket-activated via `ssh.socket` on 22.10+ | `try-reload-or-restart` | `enable --now ssh.socket` |
| WSL without systemd | `service ssh` | `service ssh reload` | `service ssh start` — does **not** survive a distro restart |

**macOS has a second gate.** System Settings → General → Sharing → Remote Login →
"Allow access for" is enforced through the `com.apple.access_ssh` group,
independently of `AllowUsers`. Both must admit a user.

**On macOS, `Port` in this file has no effect.** launchd owns the listening
socket (`ssh.plist` → `SockServiceName ssh`), so sshd never binds. Don't add a
`Port` line expecting it to move.

### WSL is not reachable by default

WSL 2's default NAT network gives the distro an address other machines cannot
route to, so a correctly configured sshd still accepts nothing from the LAN. The
task prints this, and both fixes are on the Windows side:

- `networkingMode=mirrored` under `[wsl2]` in `%UserProfile%\.wslconfig`, plus an
  inbound rule for 22 in the Hyper-V firewall. This **collides with the Windows
  "OpenSSH Server" optional feature** if that is also listening on 22.
- or `netsh interface portproxy` from the Windows host to the WSL address, which
  changes on every WSL restart.

Without `[boot] systemd=true` in `/etc/wsl.conf`, sshd does not start with the
distro at all.

## Undo

```sh
sudo rm /etc/ssh/sshd_config.d/00-dotfiles-hardening.conf
# Linux: sudo systemctl try-reload-or-restart sshd   (ssh on Ubuntu)
# macOS: nothing — the next connection reads the config without it
```
