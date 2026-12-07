#!/usr/bin/env sh
# Keep the vendored copies of the private-content gate in step with the canonical one.
#
#   mise-scripts/sync-private-gate.sh --check [REPO...]   # report stale copies, change nothing
#   mise-scripts/sync-private-gate.sh [REPO...]           # copy script + pin into each REPO
#
# Why this exists: each repo's `--check-pin` only proves its copy was not hand-edited.
# It cannot know the canonical script has since changed, and an edit to script AND pin
# together also passes. Staleness is only visible from here, where the canonical lives.
#
# REPO is a checkout (or worktree) root. With none given, repos come from the
# whitespace-separated list in $PRIVATE_GATE_REPOS, else one path per line in
# ~/.config/dotfiles/private-gate.repos (untracked: checkout paths are machine-local).
#
# Copies only. Committing, pushing and CI stay with you — a changed gate deserves a
# reviewed commit in each repo. A repo with no scripts/no-local-values.sh is skipped
# and reported, never created. Exit 1 from --check means at least one copy is stale.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
src="$here/no-local-values.sh"
pin="$here/no-local-values.sha256"
list_file="${PRIVATE_GATE_REPOS_FILE:-$HOME/.config/dotfiles/private-gate.repos}"

check=0
[ "${1:-}" = "--check" ] && {
  check=1
  shift
}

if [ "$#" -gt 0 ]; then
  repos=$(printf '%s\n' "$@")
elif [ -n "${PRIVATE_GATE_REPOS:-}" ]; then
  repos=$(printf '%s\n' "$PRIVATE_GATE_REPOS")
elif [ -r "$list_file" ]; then
  repos=$(grep -vE '^[[:space:]]*(#|$)' "$list_file")
else
  echo "no repos: pass paths, set PRIVATE_GATE_REPOS, or create $list_file" >&2
  exit 2
fi

# The canonical pin must itself match the canonical script, or we would spread a lie.
"$src" --check-pin || {
  echo "canonical pin is stale — refresh no-local-values.sha256 first" >&2
  exit 2
}

stale=0
while IFS= read -r repo; do
  repo=$(printf '%s' "$repo" | sed "s|^~|$HOME|")
  dest="$repo/scripts/no-local-values.sh"
  if [ ! -f "$dest" ]; then
    echo "  skip   $repo (no scripts/no-local-values.sh)"
    continue
  fi
  if cmp -s "$src" "$dest" && cmp -s "$pin" "$repo/scripts/no-local-values.sha256"; then
    echo "  ok     $repo"
  elif [ "$check" -eq 1 ]; then
    echo "  STALE  $repo"
    stale=1
  else
    cp "$src" "$dest" && cp "$pin" "$repo/scripts/no-local-values.sha256" && echo "  synced $repo (uncommitted)"
  fi
done << LIST
$repos
LIST

[ "$stale" -eq 0 ]
