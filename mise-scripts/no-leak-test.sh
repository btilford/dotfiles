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
leak_home="/home/""someone/x"
leak_sess="https://claude.ai/code/""session_abc"
leak_forge="https://gitlab.""selfhosted.org/x"
at=@
leak_mail="mailbox${at}corp-mail.org"

export HOME=$work/home
mkdir -p "$HOME/.local/bin" "$HOME/.config/dotfiles"
for f in privacy-scope private-text-check git-private-commit-msg git-spice-text-gate; do
  ln -s "$bin/$f" "$HOME/.local/bin/$f"
done
printf '%s\n' "# fixture" "$w_scrub" > "$work/scrub.patterns"
printf '%s\n' "SOME_HOST=$w_env" > "$work/local.env"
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
printf 'fix: clean subject\n' > "$work/clean"
(cd "$work/r/gh" && git-private-commit-msg "$work/clean" > /dev/null 2>&1)
expect "hook: clean message passes" 0 $?

if git hook --help > /dev/null 2>&1 && [ "$(git hook run --help 2>&1 | head -c0)" = "" ]; then
  git config --global include.path "$repo/git/.config/git/privacy.gitconfig"
  if (cd "$work/r/gh" && git hook list commit-msg 2> /dev/null | grep -q private-commit-msg); then
    cd "$work/r/gh" && echo x > f && git add f
    git commit -q -m "$(printf 'x\n\n%s' "$w_scrub")" > /dev/null 2>&1
    expect "git commit: config hook blocks a leak in a public repo" 1 $?
    git commit -q -m "ok message" > /dev/null 2>&1
    expect "git commit: clean message commits" 0 $?
    cd "$work" || exit 1
  else
    bad "git config hook not registered by privacy.gitconfig"
  fi
fi

noecho() {
  if grep -qF -e "$w_scrub" -e "$w_env" -e "$leak_home" "$work/out"; then bad "$1: output echoes matched text"; else ok; fi
}

# --- git-spice-text-gate ----------------------------------------------------
echo "git-spice-text-gate"
cd "$work/r/gh" || exit 1
git commit -q --allow-empty -m "base" --no-verify
git checkout -q -b feat
git commit -q --allow-empty -m "$(printf 'x\n\n%s' "$w_scrub")" --no-verify
git update-ref refs/remotes/origin/master master
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master 2> /dev/null
gst() { git-spice-text-gate "$@" > "$work/out" 2>&1; }
gst branch submit --no-prompt --fill
expect "spice: leak in a commit that --fill uses" 1 $?
noecho "spice"
gst branch submit --title "$w_scrub"
expect "spice: leak in --title" 1 $?
gst log short
expect "spice: non-submit passes" 0 $?
PRIVATE_GATE=0 gst branch submit --fill
expect "spice: PRIVATE_GATE=0 skips" 0 $?
cd "$work/r/priv" || exit 1
git commit -q --allow-empty -m "$(printf 'x\n\n%s' "$w_scrub")" --no-verify
gst branch submit --fill
expect "spice: private repo allows" 0 $?
cd "$work" || exit 1

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
