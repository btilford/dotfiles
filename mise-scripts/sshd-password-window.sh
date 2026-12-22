#!/usr/bin/env bash
# Open password login on this machine's sshd for a few minutes, so another
# machine can `ssh-copy-id` its key here, then close it again
# (mise run sshd:password-window).
#
#   mise run sshd:password-window               # open; close on new key, Enter, Ctrl+C or timeout
#   mise run sshd:password-window -- -m 5       # timeout in minutes (default 10)
#   mise run sshd:password-window -- off        # close now (cleanup after a crash)
#   mise run sshd:password-window -- status     # is a window open?
#
# The key-only drop-in from setup:sshd (00-dotfiles-hardening.conf) sets
# PasswordAuthentication no and AuthenticationMethods publickey. sshd keeps the
# FIRST value it reads per keyword, so this file is named to sort ahead of it
# ("00-0" < "00-d") and overrides both. AllowUsers, MaxAuthTries and
# PermitRootLogin no still come from the hardening file where it is installed.
#
# The window closes on every path:
#   - a new key appears in ~/.ssh/authorized_keys (ssh-copy-id finished),
#   - Enter, Ctrl+C or any exit of this script (trap),
#   - a root-owned backstop timer, so a killed terminal cannot leave it open:
#     a transient systemd timer on Linux, a `sudo -b` sleep elsewhere. The
#     backstop removes the file only if it still holds this run's token, so a
#     late backstop never closes a newer window.
#
# Written for bash 3.2 (macOS /usr/bin/env bash), like setup-sshd.sh.
set -euo pipefail

dest=/etc/ssh/sshd_config.d/00-0-dotfiles-password-window.conf
main=/etc/ssh/sshd_config
timer=dotfiles-sshd-password-window
minutes=10
cmd=open

usage() {
  echo "usage: $0 [open] [-m MINUTES] | off | status" >&2
  exit 2
}
while [ $# -gt 0 ]; do
  case $1 in
    open | off | status) cmd=$1 ;;
    -m | --minutes)
      [ $# -ge 2 ] || usage
      minutes=$2
      shift
      ;;
    *) usage ;;
  esac
  shift
done
case $minutes in '' | *[!0-9]* | 0) usage ;; esac

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# --- Platform, sshd binary and reload command (same rules as setup-sshd.sh) ---
case $(uname -s) in
  Darwin) platform=macos ;;
  Linux) platform=linux ;;
  *) die "unsupported OS: $(uname -s)" ;;
esac
if [ "$platform" = macos ]; then
  # Remote Login always runs Apple's sshd; Homebrew's reads another config.
  sshd_bin=/usr/sbin/sshd
  reach=$(scutil --get LocalHostName 2> /dev/null || hostname).local
else
  sshd_bin=$(command -v sshd 2> /dev/null || echo /usr/sbin/sshd)
  reach=$(hostname)
fi
[ -x "$sshd_bin" ] || die "sshd not found at $sshd_bin"

systemd=0
[ "$platform" = linux ] && [ -d /run/systemd/system ] && systemd=1
if ((systemd)); then
  # Debian/Ubuntu call it ssh, Arch sshd.
  if systemctl list-unit-files ssh.service 2> /dev/null | grep -q '^ssh\.service'; then
    unit=ssh
  else
    unit=sshd
  fi
  reload="systemctl try-reload-or-restart $unit.service"
elif [ "$platform" = linux ]; then
  reload="service ssh reload"
else
  # launchd starts one sshd per connection, so new connections read the new
  # config with no reload.
  reload=true
fi

is_open() { [ -f "$dest" ]; }

stop_backstop() {
  if ((systemd)); then
    sudo systemctl stop "$timer.timer" "$timer.service" 2> /dev/null || true
    sudo systemctl reset-failed "$timer.timer" "$timer.service" 2> /dev/null || true
  fi
  # A `sudo -b` sleep cannot be found again cheaply; its token check makes it
  # harmless once the file is gone or replaced.
}

close_window() {
  stop_backstop
  if is_open; then
    sudo rm -f "$dest"
    sudo sh -c "$reload" || warn "reload failed; run: sudo $reload"
    say "password login CLOSED"
  fi
  if sudo "$sshd_bin" -T -C "user=$(id -un),host=localhost,addr=127.0.0.1" 2> /dev/null |
    grep -qix 'passwordauthentication yes'; then
    warn "sshd still allows passwords after closing: another config source sets it"
  fi
}

case $cmd in
  status)
    if is_open; then
      say "password login is OPEN ($dest)"
      ((systemd)) && systemctl list-timers "$timer.timer" --no-pager 2> /dev/null | sed -n 2p
    else
      say "password login is closed (no $dest)"
    fi
    exit 0
    ;;
  off)
    is_open || say "no window open"
    close_window
    exit 0
    ;;
esac

# --- open ----------------------------------------------------------------------
grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' "$main" ||
  die "$main does not Include /etc/ssh/sshd_config.d/*.conf; a drop-in cannot take effect"
is_open && die "a window is already open ($dest). Close it first: $0 off"

if ((systemd)); then
  systemctl is-active --quiet "$unit.service" "$unit.socket" 2> /dev/null ||
    warn "$unit is not running; nothing will accept the connection"
fi

ak=$HOME/.ssh/authorized_keys
count_keys() {
  if [ -r "$ak" ]; then grep -cE '^[^#[:space:]]' "$ak" || true; else echo 0; fi
}
before=$(count_keys)

token=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
tmp=$(mktemp)
cat > "$tmp" << EOF
# Temporary: mise-scripts/sshd-password-window.sh in ~/dotfiles.
# Removed automatically; remove by hand with: sudo rm $dest
# token $token
PasswordAuthentication yes
AuthenticationMethods any
EOF

sudo -v || die "sudo is needed"
sudo install -d -m 755 /etc/ssh/sshd_config.d
sudo install -m 644 -o root -g 0 "$tmp" "$dest"
rm -f "$tmp"
trap 'close_window' EXIT
trap 'exit 130' INT TERM HUP

if ! sudo "$sshd_bin" -t; then
  die "sshd -t rejected the config"
fi

# Backstop, before the reload: once passwords are on, something must turn them off.
backstop="grep -q 'token $token' '$dest' 2> /dev/null && rm -f '$dest' && $reload"
if ((systemd)); then
  stop_backstop
  sudo systemd-run --quiet --unit="$timer" --on-active="${minutes}min" \
    /bin/sh -c "$backstop" || die "could not start the backstop timer"
else
  sudo -b sh -c "sleep $((minutes * 60)); $backstop" > /dev/null 2>&1 ||
    die "could not start the backstop"
fi

sudo sh -c "$reload" || die "reload failed"

me=$(id -un)
eff=$(sudo "$sshd_bin" -T -C "user=$me,host=localhost,addr=127.0.0.1")
printf '%s\n' "$eff" | grep -qix 'passwordauthentication yes' ||
  die "an earlier config source still sets PasswordAuthentication no; a drop-in sorting before $(basename "$dest")?"

say "password login OPEN for $minutes min. From the other machine run:"
echo "    ssh-copy-id $me@$reach"
say "closes when a new key arrives, on Enter, or on Ctrl+C"

deadline=$(($(date +%s) + minutes * 60))
while :; do
  if [ -t 0 ]; then
    if read -r -t 2 _; then
      say "closing on request"
      break
    fi
  else
    sleep 2
  fi
  now_keys=$(count_keys)
  if [ "$now_keys" -gt "$before" ]; then
    say "new key in $ak ($before -> $now_keys):"
    tail -n $((now_keys - before)) "$ak" | awk '{print "    " $1 " ... " $NF}'
    break
  fi
  if [ "$(date +%s)" -ge "$deadline" ]; then
    say "timed out"
    break
  fi
done
# The EXIT trap closes the window.
