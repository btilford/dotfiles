#!/bin/sh
# launcher-ask.sh: answer a question from the launcher's Ask tab through this host's
# OpenAI-compatible gateway, streaming the answer as JSON lines.
#
#   launcher-ask.sh --check      {"ok":true,"model":"role/assistant"} or {"ok":false,"error":"…"}
#   launcher-ask.sh QUESTION     {"t":"chunk"} … then {"done":true}, or {"error":"…"}
#
# The gates are the ones every AI consumer here uses (see "Local inference" in the repo
# CLAUDE.md), in order of authority:
#
#   DOTFILES_AI=off    nothing is sent, whatever else is set
#   AI_GATEWAY         this host's endpoint; falls back to LITELLM_GATEWAY. Unset = off.
#   DOTFILES_PROFILE   "personal" permits a remote gateway; anything else, loopback only
#
# Loopback means the literals 127.0.0.1, localhost and ::1, never a name that resolves there.
# A loopback gateway takes no key. A remote one takes LAUNCHER_API_KEY, from the environment
# or through dotfiles-secrets (environment, then the session cache, then the network).
# LAUNCHER_ASK_MODEL picks the model; empty means role/assistant.
#
# The qs daemon's environment carries none of these, so both local.env and the session's
# secrets cache are read here, as values only: nothing in them is evaluated. --check makes
# no network call, so the launcher can run it on every open.
set -u

for e in "${XDG_RUNTIME_DIR:-/nonexistent}/dotfiles/secrets.env" "${DOTFILES_LOCAL_ENV:-$HOME/.config/dotfiles/local.env}"; do
  [ -r "$e" ] || continue
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in "" | "#"*) continue ;; *=*) ;; *) continue ;; esac
    k=${l%%=*}
    case "$k" in "" | [0-9]* | *[!A-Za-z0-9_]*) continue ;; esac
    # the environment wins over the files, as it does for every other reader of local.env
    eval "[ -n \"\${$k:-}\" ]" && continue
    export "$k=${l#*=}"
  done < "$e"
done

fail() {
  jq -nc --arg e "$1" '{ok: false, error: $e}'
  exit 0
}

[ "${DOTFILES_AI:-}" = off ] && fail "AI is off on this machine (DOTFILES_AI=off)."
gw=${AI_GATEWAY:-${LITELLM_GATEWAY:-}}
[ -n "$gw" ] || fail "No AI gateway on this machine. Set AI_GATEWAY in ~/.config/dotfiles/local.env."
gw=${gw%/}
# scheme and userinfo off, then the host: a bracketed IPv6 literal, or up to the port or path
hostport=$(printf '%s' "$gw" | sed -E 's#^[A-Za-z][A-Za-z0-9+.-]*://##; s#^[^@/]*@##')
case "$hostport" in
  \[*) host=$(printf '%s' "$hostport" | sed -E 's#^\[([^]]*)\].*#\1#') ;;
  *) host=${hostport%%[:/]*} ;;
esac
loopback=0
case "$host" in 127.0.0.1 | localhost | ::1) loopback=1 ;; esac
if [ "$loopback" = 0 ] && [ "${DOTFILES_PROFILE:-}" != personal ]; then
  fail "This machine's profile allows a loopback gateway only, and AI_GATEWAY is remote."
fi
model=${LAUNCHER_ASK_MODEL:-role/assistant}

if [ "${1:-}" = --check ]; then
  jq -nc --arg m "$model" '{ok: true, model: $m}'
  exit 0
fi
[ $# -gt 0 ] && [ -n "$1" ] || fail "Nothing to ask."

key=""
if [ "$loopback" = 0 ]; then
  key=${LAUNCHER_API_KEY:-}
  if [ -z "$key" ]; then
    ds=$(command -v dotfiles-secrets 2> /dev/null) || ds="$HOME/.local/bin/dotfiles-secrets"
    [ -x "$ds" ] && key=$("$ds" --get LAUNCHER_API_KEY 2> /dev/null < /dev/null)
  fi
  [ -n "$key" ] || fail "No LAUNCHER_API_KEY for the gateway. Store one in Infisical, then run secrets-refresh."
fi

system="You answer quick questions typed into a Linux desktop launcher (Hyprland, fish shell). Answer briefly and directly. Use Markdown, and put commands in code blocks."
body=$(jq -nc --arg m "$model" --arg s "$system" --arg q "$1" \
  '{model: $m, stream: true, messages: [{role: "system", content: $s}, {role: "user", content: $q}]}')

# curl's body arrives either as SSE (`data: {…}` lines, then `data: [DONE]`) or, for an HTTP
# error, as one plain JSON object. Both reach jq line by line; anything that is not JSON is
# dropped. The key travels in a header read from stdin, so it never shows in `ps`.
{
  if [ -n "$key" ]; then printf 'Authorization: Bearer %s\n' "$key"; fi |
    curl -sS -N --fail-with-body --connect-timeout 5 -m 180 \
      -H @- -H 'Content-Type: application/json' -d "$body" "$gw/v1/chat/completions" 2> /dev/null ||
    printf '\n{"error":{"message":"The gateway request failed (curl exit %s)."}}\n' "$?"
} | sed --unbuffered 's/^data: //' | jq -R --unbuffered -c '
    fromjson? // empty
    | if type != "object" then empty
      elif .error then {error: (.error.message // (.error | tostring))}
      else (.choices[0].delta.content // .choices[0].message.content // empty) | select(length > 0) | {t: .}
      end'
echo '{"done":true}'
