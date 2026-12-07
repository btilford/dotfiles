#!/usr/bin/env sh
# Tests for no-local-values.sh's generic (shape-based) checks.
#
#   mise-scripts/no-local-values-test.sh     # also: mise run test:private-gate
#
# Fixtures are BUILT AT RUN TIME from fragments, so this file never contains a
# string the gate would flag and needs no exemption of its own. Each case writes
# one line into a scratch git repo that carries a copy of the gate, then asserts
# --all passes or fails. Runs with no local.env / scrub.patterns so only the
# generic half is under test.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
gate="$here/no-local-values.sh"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT INT TERM

mkdir -p "$work/scripts"
cp "$gate" "$work/scripts/no-local-values.sh"
cd "$work" || exit 1
git init -q . && git config user.email t@a.hole && git config user.name nil
export DOTFILES_LOCAL_ENV=/dev/null DOTFILES_SCRUB_PATTERNS=/dev/null

pass=0
fail=0

# expect LABEL fail|pass LINE
expect() {
  label="$1"
  want="$2"
  printf '%s\n' "$3" > fixture.txt
  git add -A > /dev/null 2>&1
  sh scripts/no-local-values.sh --all > /dev/null 2>&1
  rc=$?
  got=pass
  [ "$rc" -ne 0 ] && got=fail
  if [ "$got" = "$want" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $label (wanted $want, got $got)" >&2
  fi
}

d=. # dot, kept out of the literals below
x=pm
x="${x}x"

# 1. infrastructure hostnames
expect "hostname role+number" fail "ssh ${x}-12 now"
n=NA
n="${n}S"
expect "hostname uppercase" fail "host ${n}2 is up"
expect "hostname dashed prefix" fail "mount home-${n}-3/share"
expect "hostname product name, no digits" pass "Proxmox VE and UDM Pro are products"
expect "hostname inside a word" pass "the dynasty1 file"

# 2. internal DNS suffixes
expect "dns .lan" fail "curl http://box${d}lan/status"
expect "dns .internal multi-label" fail "db${d}eu${d}internal is down"
expect "dns .home.arpa" fail "ping printer${d}home${d}arpa"
expect "dns .localdomain" fail "host box${d}localdomain"
expect "dns file name foo.internal.rs" pass "see src/foo${d}internal${d}rs"
expect "dns rust path crate::internal" pass "use crate::internal::thing;"
expect "dns prose docs.internal" pass "the docs${d}internal section"
expect "dns self.internal" pass "return self${d}internal"
expect "dns docker host" pass "extra_hosts: host${d}docker${d}internal:host-gateway"
expect "dns exempt token does not hide a real one" fail "self${d}internal and box${d}lan"

# 3. MAC addresses
m="a4:5e:60:c1:9d:0"
m="${m}7"
expect "mac colon" fail "hw $m"
expect "mac dash upper" fail "hw A4-5E-60-C1-9D-0${m#*9d:0}"
z=00:00:00:00:00
expect "mac zero example" pass "hw $z:00"
expect "mac documentation value" pass "hw aa:bb:cc:dd:ee:ff"
expect "mac sequential example" pass "hw 01:23:45:67:89:AB"
expect "mac broadcast" pass "hw ff:ff:ff:ff:ff:ff"
expect "mac exempt does not hide a real one" fail "aa:bb:cc:dd:ee:ff then $m"
expect "timestamp is not a mac" pass "at 17:16:57"

# 3b. per-line opt-out marker works for pattern checks too (email)
at=@
expect "email flagged" fail "mail bob${at}corp-mail${d}org"
expect "email with gate-allow marker" pass "mail bob${at}corp-mail${d}org // gate-allow"

# 3c. GitHub bot sign-offs: exactly these two addresses are exempt
expect "github support address" pass "Signed-off-by: dependabot[bot] <support${at}github${d}com>"
expect "github noreply address" pass "Co-authored-by: x[bot] <noreply${at}github${d}com>"
expect "other github address still flagged" fail "mail admin${at}github${d}com"
expect "lookalike github domain flagged" fail "mail support${at}github${d}com.evil${d}org"

# 3d. review fixes: an exempt value must not hide a real one, whole-line exemptions
# must not blanket-skip the token checks, and prose/method shapes stay quiet
expect "mac exempt then real, single space" fail "aa:bb:cc:dd:ee:ff $m"
expect "dns exempt then real, single space" fail "self${d}internal box${d}lan"
expect "hostname two values one comma apart" fail "ok ${x}-1,${x}-2"
expect "dns method call foo.internal()" pass "let v = foo${d}internal();"
expect "dns method call corp()" pass "x = cfg_item${d}corp()"
expect "dns example host exempt" pass "host db${d}example${d}internal"
expect "hostname version string ESXi8" pass "needs ESXi8 or newer"
expect "hostname version string pve9" pass "tested on pve9"
expect "hostname placeholder word does not exempt" fail "the example ${x}-12 is real"
expect "hostname in html tag not exempt" fail "<b>${x}-12</b>"
expect "bot address then real address" fail "<support${at}github${d}com>, bob${at}corp-mail${d}org"
expect "real address then bot address" fail "bob${at}corp-mail${d}org <support${at}github${d}com>"
expect "two bot addresses one comma apart" pass "<support${at}github${d}com>,<noreply${at}github${d}com>"
mkdir -p examples
printf '%s\n' "host = ${x}-12" > examples/cfg.toml
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: hostname under examples/ must still be flagged"
} || pass=$((pass + 1))
rm -rf examples
printf '%s\n' "ok" > fixture.txt

# 3e. round-2 review fixes
at=@
# every exempt address is exempt per ADDRESS, never per line
u=users
expect "noreply users address then real" fail "123+me${at}${u}${d}noreply${d}github${d}com, bob${at}corp-mail${d}org"
expect "noreply bare address then real" fail "<noreply${at}anthropic${d}com>, bob${at}corp-mail${d}org"
expect "noreply addresses alone pass" pass "Co-Authored-By: C <noreply${at}anthropic${d}com> and 123+me${at}${u}${d}noreply${d}github${d}com"
expect "email followed by html tag" fail "<p>bob${at}corp-mail${d}org<br>"
expect "email example domain exempt" pass "mail jane${at}example${d}com"
expect "email example domain then real" fail "jane${at}example${d}com bob${at}corp-mail${d}org"
mkdir -p examples
printf '%s\n' "mail bob${at}corp-mail${d}org" > examples/mail.txt
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: email under examples/ must be flagged"
} || pass=$((pass + 1))
rm -rf examples
printf '%s\n' ok > fixture.txt
# MAC followed by a separator, or two MACs joined by a dash
expect "mac trailing colon" fail "link $m: up"
expect "mac exempt dash real" fail "aa:bb:cc:dd:ee:ff-$m"
expect "mac in uuid not flagged" pass "id 550e8400-e29b-41d4-a716-446655440000"
expect "iso timestamp not a mac" pass "at 2026-12-07-17-16-57"
# phone / home path: per value, not per line
ph2=212
expect "phone fiction number exempt" pass "call ${ph2}-555-0143"
expect "phone fiction then real" fail "call ${ph2}-555-0143 or ${ph2}-867-5309"
expect "phone with the word example is still flagged" fail "example: call ${ph2}-867-5309"
h=/home
expect "home path capitalised" fail "cd ${h}/Bob/src"
hu=/Users
expect "home path macos capitalised" fail "see ${hu}/Ben/x"
expect "home path wsl" fail "cp /mnt/c${hu}/Ben/x ."
expect "home path no trailing slash" fail "HOME=${h}/bob"
us=Users
expect "home path windows" fail "C:\\${us}\\bob\\x"
expect "home path placeholder exempt" pass "cd ${h}/user/src and ${hu}/you/x"
expect "home path placeholder then real" fail "${h}/user/a and ${h}/bob/b"
expect "home path word example is still flagged" fail "example ${h}/bob/b"
expect "route /api/Users/list is not a home" pass "GET /api/Users/list"
expect "placeholder user names exempt" pass "cd ${h}/u/x ${h}/myuser/x /Users/YOURNAME/x"
expect "email example.invalid exempt" pass "Signature::now(t, t${at}example${d}invalid)"
# per-platform keep-alive: single-digit hosts stay, version prose is exempt
expect "hostname single digit flagged" fail "mount ${n}1"
tn=true
tn="${tn}nas"
expect "hostname single digit, long role word, flagged" fail "ssh ${tn}1"
expect "hostname esxi8 prose" pass "ESXi8 release notes"
# binary files are skipped identically everywhere (git grep -I)
ip4=192
printf 'x\0%s.168.1.5\0 %s-867-5309\0' "$ip4" "$ph2" > blob.bin
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: binary fixture must be skipped"
}
rm -f blob.bin
# a glob-shaped value is a string, not a filename list
touch zz1 zz2
expect "globbing off for tokens" fail "ssh ${x}-1 zz*"
rm -f zz1 zz2

# 4. phone numbers vs SVG path data (the record path decides, so write real files)
mkdir -p art
path=$(printf '%s ' 6 80 18 9 10 4 26 5 15 0 47 5 10 4 47 3)
printf '%s\n' "$path" > art/i.svg
ph=212
printf '%s\n' "aria-label=\"call ${ph}-867-5309\"" > art/j.svg
git add -A > /dev/null 2>&1
rm -f fixture.txt
sh scripts/no-local-values.sh --all > /dev/null 2>&1
rc=$?
rm -rf art
git add -A > /dev/null 2>&1
if [ "$rc" -ne 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: svg prose line must still be scanned" >&2
fi
printf '%s\n' "$path" > i.svg
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1
if [ $? -eq 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: svg path data must be exempt" >&2
fi
rm -f i.svg

# --message mode and the pin
printf 'fix %s-3 routing\n' "$x" > msg.txt
sh scripts/no-local-values.sh --message msg.txt > /dev/null 2>&1
if [ $? -ne 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: --message hostname" >&2
fi

if command -v sha256sum > /dev/null 2>&1; then
  sha256sum "$work/scripts/no-local-values.sh" | cut -d' ' -f1 > scripts/no-local-values.sha256
else
  shasum -a 256 "$work/scripts/no-local-values.sh" | cut -d' ' -f1 > scripts/no-local-values.sha256
fi
sh scripts/no-local-values.sh --check-pin > /dev/null 2>&1
if [ $? -eq 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: --check-pin on a fresh pin" >&2
fi
printf '# drift\n' >> scripts/no-local-values.sh
sh scripts/no-local-values.sh --check-pin > /dev/null 2>&1
if [ $? -ne 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: --check-pin must reject drift" >&2
fi

# The shipped pin matches the shipped script.
"$gate" --check-pin || {
  fail=$((fail + 1))
  echo "FAIL: repo pin is stale — refresh no-local-values.sha256" >&2
}

echo "no-local-values: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
