#!/usr/bin/env bash
# Install tde's status hooks into each coding agent installed here. Idempotent.
#
#   mise run setup:agents             install (or update) the hooks
#   mise run setup:agents -- --status report what is installed, change nothing
#
# tde knows an agent is running in a pane, and whether it is blocked or done, only
# from that agent's hooks: without them the nav and portal show its pane as a plain
# pane (no agent row, no `]a`, no card, no logo). The hooks live in each agent's own
# config (~/.claude/settings.json, ~/.config/opencode/plugins/, ~/.pi/agent/extensions/,
# ~/.hermes/config.yaml), which tde writes for the tde binary installed on THIS
# machine, so they are generated here rather than stowed: `tde setup <agent>` adds
# only tde's entries and leaves every other hook alone; `--uninstall` removes them.
#
# An agent that is not installed is skipped. Re-running is safe: a current install
# says "already up to date". Run after installing tde or a new agent.

set -euo pipefail

if ! command -v tde > /dev/null 2>&1; then
  echo "setup:agents: tde is not on PATH; install it first" >&2
  exit 1
fi

mode=()
case "${1:-}" in
  "") ;;
  --status) mode=(--status) ;;
  *)
    echo "usage: mise run setup:agents [-- --status]" >&2
    exit 2
    ;;
esac

# Whether `agent` is installed on this machine.
installed() {
  case "$1" in
    hermes) [ -f "$HOME/.hermes/config.yaml" ] ;;
    *) command -v "$1" > /dev/null 2>&1 ;;
  esac
}

status=0
for agent in claude opencode pi hermes; do
  if ! installed "$agent"; then
    echo "$agent: not installed here, skipped"
    continue
  fi
  # --status exits non-zero when the hooks are missing: report, keep going.
  tde setup "$agent" "${mode[@]}" || status=1
done
exit "$status"
