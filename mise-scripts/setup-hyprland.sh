#!/usr/bin/env bash
# Per-machine setup for the hyprland package (mise run setup:hyprland).
#
# Today that is one job: install and start hypr-logrotate.timer, which caps
# Hyprland's runtime log. hyprland.log lives in the $XDG_RUNTIME_DIR tmpfs and
# Hyprland never rotates it; on 2026-11-27 a DRM error loop grew it to 13 GB and
# filled /run/user/$UID. See hyprland/.config/hypr/scripts/hypr-logrotate.
#
# Idempotent — re-run freely. It never touches a running Hyprland or its log.
#
# Two things it deliberately does NOT do:
#   - `stow -R hyprland`: that aborts on lua/colors.lua, which wallust rewrites
#     as a real file. The three files this needs are linked one by one instead,
#     in the same relative form stow writes, and only where nothing is there.
#   - `systemctl --user enable`: the timer's .wants link is made by hand,
#     because `disable`/`reenable` on a stowed unit deletes the stow symlink
#     itself (systemd reads any symlink in a unit dir as an enablement link).
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
pkg=$repo/hyprland
config=${XDG_CONFIG_HOME:-$HOME/.config}
units=$config/systemd/user
timer=hypr-logrotate.timer

say() { printf '==> %s\n' "$*"; }
die() {
  printf 'setup-hyprland: %s\n' "$*" >&2
  exit 1
}

[[ $(uname -s) == Linux ]] || die "Linux only (Hyprland)"

# 1. logrotate. Installing needs the user's own pacman/paru, so only report.
command -v logrotate > /dev/null 2>&1 ||
  die "logrotate not installed — declared in metapac desktop-arch: mise run metapac -- sync"

# 2. Link the package files, the way stow would, where nothing exists yet.
link() {
  local rel=$1 src dst
  src=$pkg/$rel
  dst=$HOME/$rel
  [[ -e $src ]] || die "missing from the package: $src"
  if [[ -L $dst && $(readlink -f "$dst") == "$(readlink -f "$src")" ]]; then
    return 0
  fi
  if [[ -e $dst || -L $dst ]]; then
    die "$dst exists and is not a link to $src — move it aside, then re-run"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$(realpath --relative-to="$(dirname "$dst")" "$src")" "$dst"
  say "linked $dst"
}
link .config/hypr/scripts/hypr-logrotate
link .config/systemd/user/hypr-logrotate.service
link .config/systemd/user/$timer

# 3. Enable: hand-made .wants link (see header), then start the timer.
mkdir -p "$units/timers.target.wants"
ln -sfn "../$timer" "$units/timers.target.wants/$timer"
systemctl --user daemon-reload
systemctl --user start "$timer"

say "$timer: $(systemctl --user is-active "$timer"), next run:"
systemctl --user list-timers "$timer" --no-pager | sed -n 2p
