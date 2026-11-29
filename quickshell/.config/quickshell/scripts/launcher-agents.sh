#!/bin/sh
# launcher-agents.sh: print one JSON line for each agent conversation that is OPEN right now,
# so the launcher's threads tab can jump to it instead of resuming a second copy.
#
#   {"session":"<harness session id>","where":"tmux","pane":"%72"}
#   {"session":"<harness session id>","where":"rex","rex_session":"session:…","block":"block:…"}
#
# "session" is the harness's own session id, the same value as atuin's thread `session_id`.
#
# tmux: from tde's snapshot, which maps a conversation to the pane it runs in (tde's agent
#   status hooks). Only panes on this host.
# rex: from each block's Program Resume Protocol records (`program_resume_records`). Claude
#   Code reports through Rex's hook, pi reports for itself; the session id is the argument
#   after --resume / --session, or after `resume` (codex). This needs no Rex client, so it
#   works on a machine that runs the Rex server only.
#
# Either source missing, or failing, prints nothing for it. Never starts a server.
set -u

# The qs daemon's PATH comes from the session, which carries neither ~/.cargo/bin (where
# `cargo install` puts tde) nor the mise shims, so a bare `tde` is never found from there.
tde=$(command -v tde 2> /dev/null) || tde="$HOME/.cargo/bin/tde"
[ -x "$tde" ] || tde="$HOME/.local/share/mise/shims/tde"

if [ -x "$tde" ]; then
  "$tde" snapshot --json 2> /dev/null | jq -c --arg h "$(uname -n)" '
    .items[]?
    | select(.kind == "conversation" and (.pane // "") != "" and (.session // "") != "")
    | (.pane | capture("^pane:(?<host>[^:]+):tmux/(?<pane>.+)$")?) as $p
    | select($p != null and $p.host == $h)
    | {session, where: "tmux", pane: $p.pane}' 2> /dev/null
fi

if command -v rex > /dev/null 2>&1; then
  r() { rex --autostart=false --timeout 2s "$@" 2> /dev/null; }
  for s in $(r ls --json | jq -r '.sessions[]?.session_id // empty'); do
    for b in $(r block ls -s "$s" --json | jq -r '.blocks[]?.block_id // empty'); do
      r block call -s "$s" -b "$b" program_resume_records | jq -c --arg s "$s" --arg b "$b" '
        .records[]? | select(.chosen != false) | .command as $c
        | ([range(0; ($c | length) - 1) | select($c[.] == "--resume" or $c[.] == "--session" or $c[.] == "resume")] | first) as $i
        | select($i != null)
        | {session: $c[$i + 1], where: "rex", rex_session: $s, block: $b}' 2> /dev/null
    done
  done
fi
exit 0
