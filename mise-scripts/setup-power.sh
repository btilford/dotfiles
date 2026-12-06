#!/usr/bin/env bash
# Keep laptops awake on AC power; they still sleep on battery (mise run setup:power).
#
# Linux: copies power/etc/systemd/logind.conf.d into /etc, so closing the lid on AC
#   does nothing. Idle suspend is already battery-only through hypridle.conf.
# macOS: sets the charger (-c) profile with pmset. Battery settings are untouched.
#   macOS still sleeps on lid close without an external display; no pmset setting
#   changes that for AC only.
#
# Needs sudo. Idempotent: re-run after editing anything under power/.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
say() { printf '==> %s\n' "$*"; }

case $(uname -s) in
  Linux)
    dir=/etc/systemd/logind.conf.d
    say "installing $dir/50-ac-stay-awake.conf"
    sudo install -d -m 755 "$dir"
    sudo install -m 644 "$repo/power$dir/50-ac-stay-awake.conf" "$dir/"
    # HUP makes logind re-read its config. A restart would end every session.
    sudo systemctl kill -s HUP systemd-logind
    say "lid on AC: $(systemd-analyze cat-config systemd/logind.conf | grep -E '^HandleLidSwitchExternalPower' | tail -1)"
    ;;
  Darwin)
    say "pmset -c: never sleep on the charger; the display still sleeps"
    sudo pmset -c sleep 0 disksleep 0 displaysleep 15 womp 1
    pmset -g custom | sed -n '/AC Power/,$p'
    ;;
  *)
    echo "setup:power: unsupported OS $(uname -s)" >&2
    exit 2
    ;;
esac
