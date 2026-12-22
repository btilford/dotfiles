#!/usr/bin/env bash
# Key-only inbound SSH on macOS, Linux and WSL (mise run setup:sshd).
#
# Installs sshd/etc/ssh/sshd_config.d/00-dotfiles-hardening.conf into /etc with
# sudo (stow only targets $HOME), validates it with `sshd -t`, confirms the
# EFFECTIVE values with `sshd -T`, then reloads sshd where that is needed.
#
#   mise run setup:sshd                          # harden; leave sshd on/off as it is
#   mise run setup:sshd -- --enable              # also turn sshd on (and at boot)
#   mise run setup:sshd -- --dry-run             # show the plan and rendered file, no sudo
#   mise run setup:sshd -- --allow-users "a b"   # AllowUsers list (default: you)
#   mise run setup:sshd -- --force               # skip the lockout guard
#
# The lockout guard refuses to disable passwords while your own
# ~/.ssh/authorized_keys has no key in it. Authorize the machines that will
# connect FIRST (`ssh-copy-id` from each, while passwords still work).
#
# Written for bash 3.2: macOS /usr/bin/env bash is 3.2 until brew's bash is on
# PATH, and this runs during bootstrap.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
src=$repo/sshd/etc/ssh/sshd_config.d/00-dotfiles-hardening.conf
dest=/etc/ssh/sshd_config.d/00-dotfiles-hardening.conf
main=/etc/ssh/sshd_config

enable=0 dry=0 force=0
allow_users=$(id -un)

usage() {
  echo "usage: $0 [--enable] [--dry-run] [--force] [--allow-users \"u1 u2\"]" >&2
  exit 2
}
while [ $# -gt 0 ]; do
  case $1 in
    --enable) enable=1 ;;
    --dry-run) dry=1 ;;
    --force) force=1 ;;
    --allow-users)
      [ $# -ge 2 ] || usage
      allow_users=$2
      shift
      ;;
    *) usage ;;
  esac
  shift
done
# Rendered into a root-owned sshd config, so only sshd pattern characters
# (user, user@host, * ? wildcards) — no newline can smuggle in a directive.
case $allow_users in
  *[!A-Za-z0-9._@*?\ -]* | '' | ' ')
    echo "--allow-users: space-separated user names / user@host patterns only" >&2
    exit 2
    ;;
esac

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}
run() { # echo in dry-run, execute otherwise
  if ((dry)); then printf '    would run: %s\n' "$*"; else "$@"; fi
}
mode_of() { stat -f %Lp "$1" 2> /dev/null || stat -c %a "$1"; }

# --- 1. Platform -------------------------------------------------------------
case $(uname -s) in
  Darwin) platform=macos ;;
  Linux)
    if grep -qi microsoft /proc/sys/kernel/osrelease 2> /dev/null; then
      platform=wsl
    else
      platform=linux
    fi
    ;;
  *) die "unsupported OS: $(uname -s)" ;;
esac
say "platform: $platform"

# The name other machines can reach. macOS `hostname` is often a DHCP-assigned
# junk name (Mac.localdomain); the Bonjour name is what resolves on the LAN.
if [ "$platform" = macos ] && lhn=$(scutil --get LocalHostName 2> /dev/null); then
  reach=$lhn.local
else
  reach=$(hostname)
fi

# --- 2. sshd present? Installing is metapac's job, so only report. -----------
# /usr/sbin is often off a user's PATH on Linux, so check it explicitly.
#
# macOS is pinned to Apple's binary and never looks at PATH: Remote Login
# (com.openssh.sshd) always runs /usr/sbin/sshd against /etc/ssh/sshd_config.
# metapac also installs Homebrew's openssh for its 10.x client, which puts
# /opt/homebrew/sbin/sshd first on PATH — and that build reads
# /opt/homebrew/etc/ssh/sshd_config, so a PATH lookup would have `-t`/`-T`
# validate a config the running daemon never reads.
if [ "$platform" = macos ]; then
  sshd_bin=/usr/sbin/sshd
else
  sshd_bin=$(command -v sshd 2> /dev/null || true)
fi
if [ -z "$sshd_bin" ] && [ -x /usr/sbin/sshd ]; then sshd_bin=/usr/sbin/sshd; fi
if [ -z "$sshd_bin" ]; then
  case $platform in
    linux) hint="Arch: openssh (metapac desktop-arch) — mise run metapac -- sync, or sudo pacman -S openssh" ;;
    wsl) hint="Ubuntu: openssh-server (metapac wsl-ubuntu) — mise run metapac -- sync, or sudo apt install openssh-server" ;;
    *) hint="macOS ships /usr/sbin/sshd; this should not happen" ;;
  esac
  die "sshd not found. $hint"
fi

# --- 3. The main config must Include the drop-in dir, or our file is inert. ---
# Not edited here: sshd_config belongs to the OS package and is replaced on
# upgrade. Every supported target ships the Include already.
grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' "$main" ||
  die "$main has no 'Include /etc/ssh/sshd_config.d/*.conf' line. Add it at the TOP of the file (first value wins), then re-run."

# --- 4. Lockout guard ----------------------------------------------------------
me=$(id -un)
case " $allow_users " in *" $me "*) in_list=1 ;; *) in_list=0 ;; esac
if ((in_list)); then
  ak=$HOME/.ssh/authorized_keys
  nkeys=0
  [ -r "$ak" ] && nkeys=$(grep -cE '^[^#[:space:]]' "$ak" || true)
  if [ "$nkeys" -eq 0 ]; then
    msg="no key in $ak — passwords off would lock every machine out.
  Authorize each connecting machine first, from that machine:
      ssh-copy-id $me@$reach
  or append its ~/.ssh/id_ed25519.pub to $ak here. --force to skip."
    if ((force)); then warn "$msg"; elif ((dry)); then warn "$msg"; else die "$msg"; fi
  else
    say "$ak: $nkeys key(s)"
    # StrictModes: sshd silently ignores keys when these are group/world writable.
    case $(mode_of "$HOME/.ssh") in 700 | 750 | 755) ;; *) warn "$HOME/.ssh is mode $(mode_of "$HOME/.ssh"); fix with: chmod 700 ~/.ssh" ;; esac
    case $(mode_of "$ak") in 600 | 640 | 644) ;; *) warn "$ak is mode $(mode_of "$ak"); fix with: chmod 600 $ak" ;; esac
    [ ! -L "$ak" ] || warn "$ak is a symlink; sshd's StrictModes checks the link target's directory too"
  fi
else
  warn "you ($me) are not in --allow-users; you will not be able to log in to this machine yourself"
fi

# --- 5. Render and install ------------------------------------------------------
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
sed "s/@ALLOW_USERS@/$allow_users/" "$src" > "$tmp"

if ((dry)); then
  say "would install $dest:"
  sed 's/^/    /' "$tmp"
elif [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
  say "$dest already current"
else
  say "installing $dest"
  backup=
  if [ -f "$dest" ]; then
    backup=$(mktemp)
    cp -p "$dest" "$backup"
  fi
  sudo install -d -m 755 /etc/ssh/sshd_config.d
  sudo install -m 644 -o root -g 0 "$tmp" "$dest"
  if ! sudo "$sshd_bin" -t; then
    if [ -n "$backup" ]; then sudo install -m 644 -o root -g 0 "$backup" "$dest"; else sudo rm -f "$dest"; fi
    die "sshd -t rejected the config; previous state restored"
  fi
  [ -z "$backup" ] || rm -f "$backup"
fi

# --- 6. Verify what sshd will actually do, not what the file says ---------------
# -T needs root (host keys) and -C supplies a connection context so Match blocks
# resolve; any earlier drop-in or main-file line overriding ours shows up here.
first_user=${allow_users%% *}
if ((dry)); then
  say "would verify with: sudo $sshd_bin -T -C user=$first_user,host=localhost,addr=127.0.0.1"
else
  eff=$(sudo "$sshd_bin" -T -C "user=$first_user,host=localhost,addr=127.0.0.1")
  bad=
  for kv in "passwordauthentication no" "kbdinteractiveauthentication no" \
    "permitrootlogin no" "authenticationmethods publickey"; do
    printf '%s\n' "$eff" | grep -qix "$kv" || bad="$bad
    want '$kv', got '$(printf '%s\n' "$eff" | grep -i "^${kv%% *} " || echo unset)'"
  done
  [ -z "$bad" ] || die "an earlier config source overrides $dest:$bad
  Look for a drop-in sorting before 00- in /etc/ssh/sshd_config.d/, or a line above the Include in $main."
  say "effective config: key-only, no root, AllowUsers $allow_users"
fi

# --- 7. Apply / enable -----------------------------------------------------------
case $platform in
  macos)
    # launchd runs sshd inetd-style (ssh.plist: inetdCompatibility Wait=false),
    # one process per connection, so every NEW connection reads the new config.
    # Nothing to reload, and existing sessions are untouched.
    remote_login_on() { launchctl print-disabled system 2> /dev/null | grep -q '"com.openssh.sshd" => enabled'; }
    if remote_login_on; then
      say "Remote Login is on; new connections use the new config"
    elif ((enable)); then
      say "turning on Remote Login"
      # systemsetup needs Full Disk Access for the terminal on current macOS;
      # launchctl does the same thing without it. Its exit status is not
      # trusted — re-check the launchd state instead.
      run sudo systemsetup -setremotelogin on 2> /dev/null || true
      if ! ((dry)) && ! remote_login_on; then
        run sudo launchctl enable system/com.openssh.sshd
        run sudo launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist || true
      fi
    else
      say "Remote Login is OFF — re-run with --enable, or System Settings > General > Sharing > Remote Login"
    fi
    ;;
  linux | wsl)
    if [ -d /run/systemd/system ]; then
      # Debian/Ubuntu call it ssh (sshd is an alias, and 22.10+ socket-activates
      # it via ssh.socket); Arch calls it sshd.
      if systemctl list-unit-files ssh.service 2> /dev/null | grep -q '^ssh\.service'; then
        unit=ssh
      else
        unit=sshd
      fi
      if ((enable)); then
        if systemctl list-unit-files "$unit.socket" 2> /dev/null | grep -q "^$unit\.socket"; then
          run sudo systemctl enable --now "$unit.socket"
        else
          run sudo systemctl enable --now "$unit.service"
        fi
      fi
      # Reloads only if running; a stopped/socket-idle sshd reads config on start.
      run sudo systemctl try-reload-or-restart "$unit.service"
      systemctl is-active --quiet "$unit.service" "$unit.socket" 2> /dev/null ||
        say "sshd is not running — re-run with --enable to start it and enable it at boot"
    else
      # WSL without systemd (no [boot] systemd=true in /etc/wsl.conf).
      if ((enable)); then run sudo service ssh start; fi
      run sudo service ssh reload 2> /dev/null || true
      warn "no systemd: sshd will not start with the distro. Set [boot] systemd=true in /etc/wsl.conf, then 'wsl --shutdown' from Windows"
    fi
    ;;
esac

if [ "$platform" = wsl ]; then
  cat >&2 << 'EOF'
note: WSL's default NAT network is not reachable from other machines. Either
  - set networkingMode=mirrored under [wsl2] in %UserProfile%\.wslconfig
    (and allow inbound 22 in the Hyper-V firewall); this collides with the
    Windows "OpenSSH Server" feature if that is also listening on 22, or
  - netsh interface portproxy from the Windows host to the WSL address.
EOF
fi

say "test from another machine:"
echo "    ssh $first_user@$reach true                              # key: works"
echo "    ssh -o PubkeyAuthentication=no $first_user@$reach      # password: Permission denied (publickey)"
