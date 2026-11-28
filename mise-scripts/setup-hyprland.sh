#!/usr/bin/env bash
# Per-machine setup for the hyprland package (mise run setup:hyprland).
#
# Today that is one job: install and start hypr-log-cap.timer, which caps
# Hyprland's runtime log. hyprland.log lives in the $XDG_RUNTIME_DIR tmpfs and
# Hyprland never rotates it; on 2026-11-27 a DRM error loop grew it to 13 GB and
# filled /run/user/$UID. See hyprland/.config/hypr/scripts/hypr-log-cap.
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
# $HOME/.config, not $XDG_CONFIG_HOME: stow targets ~ (stow -t ~), and the
# unit runs %h/.config/hypr/scripts/hypr-log-cap. A link anywhere else would be
# one the unit never reads.
config=$HOME/.config
units=$config/systemd/user
timer=hypr-log-cap.timer

say() { printf '==> %s\n' "$*"; }
die() {
  printf 'setup-hyprland: %s\n' "$*" >&2
  exit 1
}

[[ $(uname -s) == Linux ]] || die "Linux only (Hyprland)"

# 1. Tools the script needs (util-linux, gzip, coreutils). Report only.
for bin in fallocate gzip numfmt; do
  command -v "$bin" > /dev/null 2>&1 || die "$bin not installed"
done

# 2. Link the package files, the way stow would, where nothing exists yet.
#    Paths are relative to $config — the same base as the .wants link below.
link() {
  local rel=$1 src dst up
  src=$pkg/.config/$rel
  dst=$config/$rel
  [[ -e $src ]] || die "missing from the package: $src"
  # Any ancestor that is a symlink means a folded stow dir, possibly into
  # another checkout. A file under it is the repo's own file: moving or
  # deleting it deletes it OUT OF THE REPO (the 2026-08-12 failure in
  # CLAUDE.md). Unfold instead, and never advise a move.
  up=$(dirname "$dst")
  while [[ $up == "$HOME"/* ]]; do
    if [[ -L $up ]]; then
      die "FOLDED: $up is a directory link (-> $(readlink "$up")). Repair with:
  stow -R --no-folding -t ~ hyprland     (from the checkout it points into)
Do not move or delete anything under $up — that deletes it from the repo."
    fi
    up=$(dirname "$up")
  done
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
link hypr/scripts/hypr-log-cap
link systemd/user/hypr-log-cap.service
link systemd/user/$timer

# 3. Enable: hand-made .wants link (see header), then start the timer.
mkdir -p "$units/timers.target.wants"
ln -sfn "../$timer" "$units/timers.target.wants/$timer"
systemctl --user daemon-reload
systemctl --user start "$timer"

say "$timer: $(systemctl --user is-active "$timer"), next run:"
systemctl --user list-timers "$timer" --no-pager | sed -n 2p
