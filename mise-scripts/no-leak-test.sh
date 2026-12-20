#!/usr/bin/env bash
# Tests for the outbound-text gate: private-text-check, privacy-scope,
# git-private-commit-msg and git-spice-text-gate.
#
#   mise-scripts/no-leak-test.sh
#
# Everything runs in a temp HOME with its own local.env and scrub.patterns, via
# DOTFILES_LOCAL_ENV / DOTFILES_SCRUB_PATTERNS. Leak strings are assembled at run
# time, so this file passes the gate it tests and holds no private value.
# shellcheck disable=SC2015  # `cmd && ok || bad` is the assertion idiom: ok and bad never fail
set -u

repo=$(cd "$(dirname "$0")/.." && pwd)
bin=$repo/git/.local/bin
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0
fail=0

ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  echo "  ✗ $1" >&2
}
expect() { # name, want-rc, got-rc
  if [ "$2" = "$3" ]; then ok; else bad "$1 (want rc=$2, got rc=$3)"; fi
}

# --- fixtures, built at run time -------------------------------------------
w_scrub="zq9""leak""word"
w_env="oddhost""name8472"
leak_home="/home/""zqwerty/x"
leak_sess="https://claude.ai/code/""session_abc"
w_host="forge-""host9.selfhosted.test"
leak_forge="https://$w_host/x"
at=@
leak_mail="mailbox${at}corp-mail.org"

export HOME=$work/home
mkdir -p "$HOME/.local/bin" "$HOME/.config/dotfiles"
for f in privacy-lib privacy-scope private-text-check git-private-commit-msg git-spice-text-gate; do
  ln -s "$bin/$f" "$HOME/.local/bin/$f"
done
printf '%s\n' "# fixture" "$w_scrub" > "$work/scrub.patterns"
printf '%s\n' "SOME_HOST=$w_env" "DOTFILES_GITLAB_HOST=$w_host" > "$work/local.env"
export DOTFILES_SCRUB_PATTERNS=$work/scrub.patterns
export DOTFILES_LOCAL_ENV=$work/local.env
export DOTFILES_REPO=$repo
export GIT_CONFIG_GLOBAL=$work/gitconfig
export GIT_CONFIG_NOSYSTEM=1
git config --global user.name t
git config --global user.email t${at}users.noreply.example.invalid
git config --global init.defaultBranch master
mkdir -p "$work/real"
export PATH=$HOME/.local/bin:$work/real:$PATH
cd "$work" || exit 1

# --- private-text-check -----------------------------------------------------
echo "private-text-check"
chk() { printf '%s\n' "$1" | private-text-check - 2> "$work/err" > /dev/null; }
for pair in "scrub:$w_scrub in text" "env:the host $w_env here" "home:at $leak_home" \
  "session:see $leak_sess" "forge:see $leak_forge" "email:from $leak_mail"; do
  name=${pair%%:*}
  text=${pair#*:}
  chk "$text"
  expect "hit: $name" 1 $?
  # The report must not echo any fixture string.
  if grep -qF -e "$w_scrub" -e "$w_env" -e "$leak_home" -e "$leak_sess" -e "$leak_forge" -e "$leak_mail" "$work/err"; then
    bad "report for $name echoes the matched text"
  else ok; fi
done
chk "### Heading
Fixes the thing.
Co-Authored-By: Claude <noreply@anthropic.com>
Signed-off-by: bot <support@github.com>
Contact nil@a.hole. See merge request ns/repo!12"
expect "clean: noreply, nil@a.hole, support@github.com, MR ref, trailer" 0 $?
chk "mentions https://gitlab.com/foo/bar and https://github.com/x/y"
expect "clean: gitlab.com URL" 0 $?
chk "$(printf '# %s\n' "$w_scrub")"
expect "hit: leak on a line starting with #" 1 $?
chk "see https://docs.gitlab.com/ee/api/ and ~/.claude/hooks/git-spice-redact"
expect "clean: docs.gitlab.com URL and a ~/.claude/ path" 0 $?
chk "$(printf 'fix\n\nClaude-Session: abc123')"
expect "hit: Claude-Session trailer" 1 $?
# The verdict is the gate's exit status, not its text.
mkdir -p "$work/fakegate/mise-scripts"
for rc in 0 1 2; do
  printf '#!/bin/sh\necho "  something unrecognisable" >&2\nexit %s\n' "$rc" > "$work/fakegate/mise-scripts/no-local-values.sh"
  chmod +x "$work/fakegate/mise-scripts/no-local-values.sh"
  echo hello | DOTFILES_REPO=$work/fakegate private-text-check - > /dev/null 2>&1
  got=$?
  case $rc in 0) want=0 ;; 1) want=1 ;; 2) want=3 ;; esac
  expect "checker verdict follows the gate exit status ($rc)" "$want" $got
done
echo hello | DOTFILES_REPO=/nonexistent private-text-check - > /dev/null 2>&1
expect "checker: missing gate is rc 3" 3 $?

# --- privacy-scope ----------------------------------------------------------
echo "privacy-scope"
mkrepo() { # name remote-url
  mkdir -p "$work/r/$1" && git -C "$work/r/$1" init -q
  [ -z "${2:-}" ] || git -C "$work/r/$1" remote add origin "$2"
}
mkrepo gh https://github.com/o/r.git
mkrepo gl "ssh://forge.invalid:2222/managed/public/x.git"
mkrepo priv "ssh://forge.invalid:2222/team/x.git"
mkrepo none
mkrepo forced "ssh://forge.invalid/team/y.git"
git -C "$work/r/forced" config privacy.gate always
mkrepo never https://github.com/o/r.git
git -C "$work/r/never" config privacy.gate never
scope() { (cd "$work/r/$1" && privacy-scope > /dev/null); }
scope gh
expect "scope: github remote is public" 0 $?
scope gl
expect "scope: managed/public remote is public" 0 $?
scope priv
expect "scope: other GitLab group is private" 1 $?
scope none
expect "scope: no remote is private" 1 $?
scope forced
expect "scope: override always" 0 $?
scope never
expect "scope: override never" 1 $?
(cd "$work" && privacy-scope > /dev/null)
expect "scope: not a repo is private" 1 $?

# --- commit-msg hook, end to end through git's config hook ------------------
echo "git-private-commit-msg"
msgfile=$work/msg
printf 'fix: thing\n\n%s\n' "$w_scrub" > "$msgfile"
hook() { (cd "$work/r/$1" && git-private-commit-msg "$msgfile" > /dev/null 2>&1); }
hook gh
expect "hook: public repo rejects a leak" 1 $?
hook priv
expect "hook: private repo allows" 0 $?
hook none
expect "hook: no-remote repo skipped" 0 $?
hook forced
expect "hook: always override rejects" 1 $?
hook never
expect "hook: never override allows" 0 $?
(cd "$work/r/gh" && PRIVATE_GATE=0 git-private-commit-msg "$msgfile" > /dev/null 2>&1)
expect "hook: PRIVATE_GATE=0 skips" 0 $?
mkrepo hk https://github.com/o/r.git
printf '%s\n' 'check = "mise-scripts/no-local-values.sh --message {{commit_msg_file}}"' > "$work/r/hk/hk.pkl"
hook hk
expect "hook: stands down when hk.pkl already runs the message gate" 0 $?
mkrepo hk2 https://github.com/o/r.git
printf '%s\n' 'linters = {}' > "$work/r/hk2/hk.pkl"
hook hk2
expect "hook: hk.pkl without the message step keeps the gate" 1 $?
printf 'fix: clean subject\n' > "$work/clean"
(cd "$work/r/gh" && git-private-commit-msg "$work/clean" > /dev/null 2>&1)
expect "hook: clean message passes" 0 $?

gv=$(git --version | awk '{print $3}')
if printf '2.54\n%s\n' "$gv" | sort -V -C; then
  git config --global include.path "$repo/git/.config/git/privacy.gitconfig"
  if (cd "$work/r/gh" && git hook list commit-msg 2> /dev/null | grep -q private-commit-msg); then
    cd "$work/r/gh" && echo x > f && git add f
    git commit -q -m "$(printf 'x\n\n%s' "$w_scrub")" > /dev/null 2>&1
    expect "git commit: config hook blocks a leak in a public repo" 1 $?
    git commit -q -m "ok message" > /dev/null 2>&1
    expect "git commit: clean message commits" 0 $?
    # Fail-open: the registered command must not break every commit when the
    # script is missing (dotfiles pulled before `stow git`).
    mv "$HOME/.local/bin/git-private-commit-msg" "$work/hook.away"
    echo y > f && git add f
    git commit -q -m "$(printf 'x\n\n%s' "$w_scrub")" > /dev/null 2>&1
    expect "git commit: missing hook script does not break commits" 0 $?
    mv "$work/hook.away" "$HOME/.local/bin/git-private-commit-msg"
    cd "$work" || exit 1
  else
    bad "git $gv supports config hooks but privacy.gitconfig did not register one"
  fi
else
  echo "  SKIP: git $gv has no config-based hooks (needs 2.54); end-to-end commit tests not run"
fi

noecho() {
  if grep -qF -e "$w_scrub" -e "$w_env" -e "$leak_home" "$work/out"; then bad "$1: output echoes matched text"; else ok; fi
}

# --- git-spice-text-gate ----------------------------------------------------
echo "git-spice-text-gate"
# A fake git-spice: `log short --json` prints a stack graph with $SPICE_CURRENT as
# the current branch; anything else records that the real command ran.
cat > "$work/real/git-spice" << FAKE
#!/bin/sh
if [ "\$1 \$2 \$3" = "log short --json" ]; then
  python3 - << 'PY'
import json, os
cur = os.environ.get("SPICE_CURRENT", "")
g = {"master": (None, ["clean", "leaky"]), "clean": ("master", ["up1"]),
     "leaky": ("master", []), "up1": ("clean", ["up2"]), "up2": ("up1", [])}
for n, (d, ups) in g.items():
    o = {"name": n}
    if d: o["down"] = {"name": d}
    if ups: o["ups"] = [{"name": u} for u in ups]
    if n == cur: o["current"] = True
    print(json.dumps(o))
PY
else
  echo "REAL \$*" >> "$work/calls"
fi
FAKE
chmod +x "$work/real/git-spice"
cd "$work/r/gh" || exit 1
git commit -q --allow-empty -m "base" --no-verify
mkbranch() { # name parent message
  git checkout -q "$2" && git checkout -q -b "$1" && git commit -q --allow-empty -m "$3" --no-verify
}
mkbranch clean master "clean one"
mkbranch up1 clean "clean two"
mkbranch up2 up1 "$(printf 'x\n\n%s' "$w_scrub")"
mkbranch leaky master "$(printf 'x\n\n%s' "$w_scrub")"
git update-ref refs/remotes/origin/master master
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master 2> /dev/null
gst() { SPICE_CURRENT=$1 git-spice-text-gate "${@:2}" > "$work/out" 2>&1; }
gst clean branch submit --no-prompt --fill
expect "spice: a leak on an unrelated branch does not block a clean one" 0 $?
gst leaky branch submit --no-prompt --fill
expect "spice: leak in the branch's own commits blocks" 1 $?
noecho "spice"
gst up1 bs --fill
expect "spice: branch submit checks only its own range (leak above it)" 0 $?
gst clean upstack submit
expect "spice: upstack submit covers the branches above" 1 $?
gst up1 downstack submit
expect "spice: downstack submit ignores the branches above" 0 $?
gst clean stack submit
expect "spice: stack submit covers the whole stack" 1 $?
gst clean ss
expect "spice: shorthand ss is a submit" 1 $?
gst clean branch submit --title "$w_scrub"
expect "spice: leak in --title" 1 $?
gst clean branch submit --body="$w_scrub"
expect "spice: leak in --body=" 1 $?
gst leaky log short
expect "spice: non-submit passes" 0 $?
gst leaky branch create foo
expect "spice: other branch command passes" 0 $?
SPICE_CURRENT=leaky PRIVATE_GATE=0 git-spice-text-gate branch submit --fill > /dev/null 2>&1
expect "spice: PRIVATE_GATE=0 skips" 0 $?
# The gate being unavailable warns and allows; it must not be silent.
SPICE_CURRENT=clean DOTFILES_REPO=/nonexistent git-spice-text-gate branch submit --title x > "$work/out" 2>&1
expect "spice: unavailable gate allows" 0 $?
grep -q 'NOT checked' "$work/out" && ok || bad "spice: unavailable gate is silent"
cd "$work/r/priv" || exit 1
git commit -q --allow-empty -m "$(printf 'x\n\n%s' "$w_scrub")" --no-verify
gst leaky branch submit --fill
expect "spice: private repo allows" 0 $?

# The documented one-liner for git-spice-redact: blocks before git-spice runs.
cat > "$work/redact" << 'REDACT'
#!/usr/bin/env bash
set -o pipefail
command -v git-spice-text-gate > /dev/null 2>&1 && { git-spice-text-gate "$@" || exit 1; }
git-spice "$@"
REDACT
chmod +x "$work/redact"
: > "$work/calls"
(cd "$work/r/gh" && SPICE_CURRENT=leaky "$work/redact" branch submit --fill > /dev/null 2>&1)
expect "redact one-liner: refuses a leak" 1 $?
grep -q REAL "$work/calls" && bad "redact one-liner ran git-spice after a refusal" || ok
(cd "$work/r/gh" && SPICE_CURRENT=clean "$work/redact" branch submit --fill > /dev/null 2>&1)
expect "redact one-liner: passes a clean submit through" 0 $?
grep -q 'REAL branch submit' "$work/calls" && ok || bad "redact one-liner did not run git-spice"
cd "$work" || exit 1

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
