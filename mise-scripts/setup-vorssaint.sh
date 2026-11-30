#!/usr/bin/env bash
# Apply the tracked Vorssaint settings to com.vorssaint.utils.
# Vorssaint rewrites its plist, so stow cannot own it. This writes each tracked
# key with `defaults write` instead. State keys (migrations, onboarding) are not
# tracked.
#
# Usage: setup-vorssaint.sh [--capture | --check]
#   (none)     quit Vorssaint, write every tracked key, start it again
#   --capture  replace the tracked file with the live values
#   --check    print the tracked keys whose live value differs; exit 1 if any
set -euo pipefail

domain=com.vorssaint.utils
here=$(cd "$(dirname "$0")" && pwd)
tracked="$here/vorssaint.defaults"
# Keys that record app state, not a choice. Capture skips them.
state_re='(Rechecked|Migrated|Initialized|ResetVersion|onboardingStep)$'

die() {
  printf 'setup-vorssaint: %s\n' "$1" >&2
  exit "${2:-1}"
}

[[ $(uname -s) == Darwin ]] || die "macOS only" 78
plist="$HOME/Library/Preferences/$domain.plist"

# Live scalar keys as TSV: key, defaults type, value.
live_tsv() {
  [[ -f $plist ]] || die "no $plist yet: start Vorssaint once first"
  plutil -convert json -o - "$plist" | jq -r --arg re "$state_re" '
    to_entries[]
    | select(.key | test($re) | not)
    | select(.value | type | IN("boolean", "number", "string"))
    | [.key,
       (.value | if type == "boolean" then "bool"
                 elif type == "string" then "string"
                 elif . == floor then "int" else "float" end),
       (.value | tostring)]
    | @tsv' | LC_ALL=C sort
}

case "${1:-}" in
  --capture)
    {
      printf '# Vorssaint settings. Written by: mise run setup:vorssaint -- --capture\n'
      printf '# key<TAB>defaults-type<TAB>value\n'
      live_tsv
    } > "$tracked"
    printf 'captured %s keys into %s\n' "$(grep -vc '^#' "$tracked")" "$tracked"
    ;;
  --check)
    drift=$(diff <(grep -v '^#' "$tracked") <(live_tsv) | grep '^<' || true)
    [[ -z $drift ]] && exit 0
    printf '%s\n' "$drift"
    exit 1
    ;;
  "")
    # A running app can write its cached values back over ours when it quits.
    osascript -e "tell application id \"$domain\" to quit" 2> /dev/null || true
    while pgrep -qx Vorssaint; do sleep 0.2; done
    n=0
    while IFS=$'\t' read -r key type value; do
      [[ -z $key || $key == \#* ]] && continue
      case $type in
        bool) [[ $value == true ]] && value=YES || value=NO ;;
        int | float | string) ;;
        *) die "unknown type '$type' for $key" ;;
      esac
      defaults write "$domain" "$key" "-$type" "$value"
      n=$((n + 1))
    done < "$tracked"
    open -b "$domain"
    printf 'wrote %s keys to %s\n' "$n" "$domain"
    ;;
  *) die "unknown argument: $1" 2 ;;
esac
