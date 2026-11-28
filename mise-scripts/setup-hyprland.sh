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

# 1. Tools the script needs (util-linux, gzip, coreutils). Report only.
for bin in fallocate gzip numfmt; do
  command -v "$bin" > /dev/null 2>&1 || die "$bin not installed"
done

# 2. Link the package files, the way stow would, where nothing exists yet.
#    Paths are relative to $config — the same base as the .wants link below.
link() {
  local rel=$1 src dst
  src=$pkg/.config/$rel
  dst=$config/$rel
  [[ -e $src ]] || die "missing from the package: $src"
  if [[ $(readlink -f "$dst") == "$(readlink -f "$src")" ]]; then
    [[ -L $dst ]] && return 0
    # Resolves to the repo file but is not itself a link: a parent directory is
    # a folded stow link. Moving or deleting $dst would delete the file OUT OF
    # THE REPO (the 2026-08-12 failure in CLAUDE.md). Unfold instead.
    die "FOLDED: $dst is the repo file through a directory link. Repair with:
  stow -R --no-folding -t ~ hyprland     (from $repo)
Do not move or delete $dst — that deletes it from the repo."
  fi
  if [[ -e $dst || -L $dst ]]; then
    die "$dst exists and is not a link to $src — move it aside, then re-run"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$(realpath --relative-to="$(dirname "$dst")" "$src")" "$dst"
  say "linked $dst"
}
link hypr/scripts/hypr-logrotate
link systemd/user/hypr-logrotate.service
link systemd/user/$timer

# 3. Enable: hand-made .wants link (see header), then start the timer.
mkdir -p "$units/timers.target.wants"
ln -sfn "../$timer" "$units/timers.target.wants/$timer"
systemctl --user daemon-reload
systemctl --user start "$timer"

say "$timer: $(systemctl --user is-active "$timer"), next run:"
systemctl --user list-timers "$timer" --no-pager | sed -n 2p
