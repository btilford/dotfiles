#!/bin/sh
# launcher-term.sh: open a launcher action that needs a terminal in the TERMINAL TARGET.
#
#   launcher-term.sh [--cwd DIR] [--project] [--class CLASS] [--label TEXT]
#                    [--hold error|always] [--hint TEXT] -- COMMAND [ARGS...]
#
# The target is $QS_LAUNCHER_TERMINAL: ghostty (default), tmux or rex. Every target
# that cannot be used falls back to ghostty, so an action always opens somewhere.
#
#   ghostty  a new Ghostty window
#   tmux     a new window in a tmux session, shown through a Ghostty window attached to
#            it (or the one already attached, which gets focus). --project picks the
#            session named after the git repo of --cwd (a worktree maps to its main
#            repo), else the folder's own name, and makes it if missing. Without
#            --project: the session used most recently.
#   rex      a new Rex session, selected in an attached Rex client. Used only while a
#            client is attached: this machine runs the Rex server only.
#
# --hold error keeps the window open when COMMAND fails, with --hint under the exit
# status, so an error is readable before the window closes. --hold always also holds
# after success (for one-shot commands whose output is the point).
#
# COMMAND and its arguments arrive as "$@" and are never spliced into script text.
set -u

cwd="$HOME"
project=0
class=""
label=""
hold="error"
hint=""
while [ $# -gt 0 ]; do
  case "$1" in
    --cwd)
      cwd="$2"
      shift
      ;;
    --project) project=1 ;;
    --class)
      class="$2"
      shift
      ;;
    --label)
      label="$2"
      shift
      ;;
    --hold)
      hold="$2"
      shift
      ;;
    --hint)
      hint="$2"
      shift
      ;;
    --)
      shift
      break
      ;;
    *)
      echo "launcher-term: unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done
[ $# -gt 0 ] || {
  echo "launcher-term: no command" >&2
  exit 2
}
[ -d "$cwd" ] || cwd="$HOME"
[ -n "$label" ] || label="$(basename -- "$1")"

# Runs COMMAND, then holds the window per --hold. Passed to every target as `sh -c`
# text with COMMAND as its arguments; hold and hint travel in the environment.
# shellcheck disable=SC2016 # expanded later, by the sh -c that runs it
wrapper='"$@"; rc=$?
if [ "$rc" -ne 0 ] || [ "$LAUNCHER_HOLD" = always ]; then
  [ "$rc" -ne 0 ] && printf "\n[exited %s]\n" "$rc"
  [ "$rc" -ne 0 ] && [ -n "$LAUNCHER_HINT" ] && printf "%s\n" "$LAUNCHER_HINT"
  printf "Press Enter to close."
  read -r _
fi
exit "$rc"'
export LAUNCHER_HOLD="$hold" LAUNCHER_HINT="$hint"

ghostty_target() {
  if [ -n "$class" ]; then
    exec ghostty --class="$class" --working-directory="$cwd" -e sh -c "$wrapper" launcher-term "$@"
  fi
  exec ghostty --working-directory="$cwd" -e sh -c "$wrapper" launcher-term "$@"
}

# tmux session names cannot hold "." or ":".
session_name() { printf '%s' "$1" | tr '.:' '__'; }

project_session() {
  common=$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2> /dev/null) || {
    session_name "$(basename -- "$cwd")"
    return
  }
  case "$common" in
    */.git) session_name "$(basename -- "$(dirname -- "$common")")" ;;
    *) session_name "$(basename -- "$common" .git)" ;;
  esac
}

# Focus the Hyprland window that hosts a tmux client: walk up from the client's pid
# to the first ancestor that Hyprland lists as a window.
focus_client_window() {
  pids=$(hyprctl clients -j 2> /dev/null | jq -r '.[].pid' 2> /dev/null) || return 1
  p="$1"
  while [ -n "$p" ] && [ "$p" -gt 1 ]; do
    if printf '%s\n' "$pids" | grep -qx "$p"; then
      hyprctl dispatch "hl.dsp.focus({ window = \"pid:$p\" })" > /dev/null 2>&1
      return 0
    fi
    p=$(ps -o ppid= -p "$p" 2> /dev/null | tr -d ' ')
  done
  return 1
}

tmux_target() {
  command -v tmux > /dev/null 2>&1 || return 1
  if [ "$project" = 1 ]; then
    s=$(project_session)
  else
    s=$(tmux list-sessions -F '#{session_activity} #{session_name}' 2> /dev/null |
      sort -rn | head -n 1 | cut -d' ' -f2-)
    [ -n "$s" ] || s="launcher"
  fi
  if tmux has-session -t "=$s" 2> /dev/null; then
    tmux new-window -t "=$s:" -c "$cwd" -n "$label" -- sh -c "$wrapper" launcher-term "$@" || return 1
  else
    tmux new-session -d -s "$s" -c "$cwd" -n "$label" -- sh -c "$wrapper" launcher-term "$@" || return 1
  fi
  client=$(tmux list-clients -t "=$s" -F '#{client_pid}' 2> /dev/null | head -n 1)
  if [ -n "$client" ] && focus_client_window "$client"; then
    exit 0
  fi
  exec ghostty --working-directory="$cwd" -e tmux attach-session -t "=$s"
}

rex_target() {
  command -v rex > /dev/null 2>&1 || return 1
  client=$(rex client ls --json 2> /dev/null | jq -r '.[0].id // empty' 2> /dev/null)
  [ -n "$client" ] || return 1
  sid=$(rex new "$label" --json 2> /dev/null | jq -r '.session_id // empty' 2> /dev/null)
  [ -n "$sid" ] || return 1
  rex run -s "$sid" -c "$cwd" --shell none -- sh -c "$wrapper" launcher-term "$@" > /dev/null || return 1
  rex -C "$client" "do" session.select session_id="$sid" > /dev/null 2>&1
  exit 0
}

case "${QS_LAUNCHER_TERMINAL:-ghostty}" in
  tmux) tmux_target "$@" ;;
  rex) rex_target "$@" ;;
esac
ghostty_target "$@"
