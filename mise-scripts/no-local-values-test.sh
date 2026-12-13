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
x=proxm
x="${x}ox"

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

# 5. round-3 review: attribution is per value, noreply only at known senders, no
# ordinary-looking DNS names exempt
at=@
bob="bob${at}corp-mail${d}org"
expect "attribution maintainer line with a real address" fail "maintainer: $bob"
expect "attribution copyright line with a real address" fail "Copyright 2020 x; contact $bob"
expect "attribution line with a reserved address" pass "Author: x <x${at}example${d}com>"
expect "noreply at an arbitrary domain" fail "mail noreply${at}corp-mail${d}org"
expect "noreply at a known sender" pass "mail noreply${at}github${d}com"
expect "dns ordinary service name, internal suffix" fail "call api${d}internal now"
expect "dns ordinary node name, lan suffix" fail "ssh node${d}lan"
expect "dns ordinary config name, corp suffix" fail "see config${d}corp"
expect "dns mdns host in a url" fail "curl http://box${d}local/x"
expect "dns mdns host with a port" fail "ha box${d}local:8123"
expect "dns mdns host after an at-sign" fail "ssh me${at}box${d}local"
expect "dns attribute .local is not a host" pass "if args${d}local: run()"
expect "dns config file .gitconfig.local" pass "include ~/.gitconfig${d}local"
# RFC-reserved names are exempt in email
expect "email .invalid" pass "t${at}t${d}invalid"
expect "email .test" pass "t${at}t${d}test"
expect "email .example tld" pass "t${at}t${d}example"
expect "email .localhost" pass "t${at}t${d}localhost"
expect "email example.net" pass "t${at}example${d}net"
expect "email reserved then real" fail "t${at}t${d}invalid $bob"
# loopback is not private, by value
expect "loopback 127.0.0.2" pass "bind 127${d}0${d}0${d}2"
# the Textual/Rich SVG class names carry a content hash, not a phone number
expect "textual svg class terminal-digits" pass "class terminal-${ph2}5559012-r1"
# a version-ish tail exempts that token, never the whole line
expect "versionish tail then a real quad" fail "tool-1${d}2${d}3${d}4 and 8${d}8${d}8${d}8"
# IPv6 after a colon, and scope-operator lookalikes
v6a=fd00
expect "ipv6 after a colon" fail "addr:${v6a}::1"
expect "rust path is not ipv6" pass "use std::fmt::Debug;"
expect "rust use-group is not ipv6" pass "use serde::de::{self, Deserialize};"
# a commit message keeps its own # lines; only git's editor template is dropped
printf 'subject\n\n# note %s-3\n' "$x" > msg.txt
sh scripts/no-local-values.sh --message msg.txt > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: --message must scan # lines" >&2
} || pass=$((pass + 1))
printf 'subject\n\n# Please enter the commit message for your changes.\n# on %s-3\n' "$x" > msg.txt
sh scripts/no-local-values.sh --message msg.txt > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: --message must drop the editor template" >&2
}
rm -f msg.txt
# run from a subdirectory
mkdir -p sub
printf '%s\n' "ssh ${x}-12" > fixture.txt
git add -A > /dev/null 2>&1
(cd sub && sh ../scripts/no-local-values.sh --all > /dev/null 2>&1) && {
  fail=$((fail + 1))
  echo "FAIL: gate must work from a subdirectory" >&2
} || pass=$((pass + 1))
printf '%s\n' ok > fixture.txt
# a committed .gitattributes `binary` must not hide a text file
printf '%s\n' "fixture.txt binary" > .gitattributes
printf '%s\n' "ssh ${x}-12" > fixture.txt
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: .gitattributes binary must not hide content" >&2
} || pass=$((pass + 1))
rm -f .gitattributes
printf '%s\n' ok > fixture.txt
# the exclude list is exact and anchored at the start of the record
mkdir -p docs sub2/docs
printf '%s\n' "ssh ${x}-12" > docs/a.pdf
printf '%s\n' "docs/a.pdf: ssh ${x}-12" > notes.md
printf '%s\n' "docs/a.pdf" > .no-local-values.exclude
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: a line mentioning an excluded path must still be scanned" >&2
} || pass=$((pass + 1))
rm -f notes.md
printf '%s\n' "ssh ${x}-12" > sub2/docs/a.pdf
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: a same-named file in another directory is not excluded" >&2
} || pass=$((pass + 1))
rm -f sub2/docs/a.pdf
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: the exact excluded path is skipped" >&2
}
rm -rf docs sub2 .no-local-values.exclude
git add -A > /dev/null 2>&1

# 6. digests of private identity tokens: made-up token, never printed
tokn=zzqplork
tokn="${tokn}vex"
if command -v sha256sum > /dev/null 2>&1; then dg=$(printf '%s\n' "$tokn" | sha256sum | cut -d' ' -f1); else dg=$(printf '%s\n' "$tokn" | shasum -a 256 | cut -d' ' -f1); fi
printf '%s  private forge\n' "$dg" > .no-local-values.digests
printf '%s\n' "clone git.${tokn}.example" > fixture.txt
git add -A > /dev/null 2>&1
out=$(sh scripts/no-local-values.sh --all 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then pass=$((pass + 1)); else
  fail=$((fail + 1))
  echo "FAIL: a digest-listed token must fail" >&2
fi
case "$out" in *"$tokn"*)
  fail=$((fail + 1))
  echo "FAIL: the token must never be printed" >&2
  ;;
*) pass=$((pass + 1)) ;; esac
printf '%s\n' "a harmless sentence about nothing" > fixture.txt
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: digests file must not flag clean text" >&2
}
printf '%s\n' "clone git.${tokn}.example gate-allow" > fixture.txt
git add -A > /dev/null 2>&1
sh scripts/no-local-values.sh --all > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: gate-allow must not exempt a digest" >&2
} || pass=$((pass + 1))
rm -f .no-local-values.digests
printf '%s\n' ok > fixture.txt
git add -A > /dev/null 2>&1

# 7. --range: every message, the title and the description; output carries no content
git add -A > /dev/null 2>&1
git commit -q -m "base commit" > /dev/null 2>&1
base=$(git rev-parse HEAD)
git commit -q --allow-empty -m "fine" > /dev/null 2>&1
git commit -q --allow-empty -m "fix ${x}-3 routing" > /dev/null 2>&1
bad=$(git rev-parse HEAD)
git commit -q --allow-empty -m "also fine" > /dev/null 2>&1
out=$(sh scripts/no-local-values.sh --range "$base" HEAD 2>&1)
rc=$?
[ "$rc" -ne 0 ] && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: --range must fail on a bad middle commit" >&2
}
case "$out" in *"$bad"*) pass=$((pass + 1)) ;; *)
  fail=$((fail + 1))
  echo "FAIL: --range must name the commit" >&2
  ;;
esac
case "$out" in *"${x}-3"*)
  fail=$((fail + 1))
  echo "FAIL: --range must not print the content" >&2
  ;;
*) pass=$((pass + 1)) ;; esac
sh scripts/no-local-values.sh --range "$bad" HEAD > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: --range over clean commits passes" >&2
}
GATE_TITLE="deploy ${x}-3" sh scripts/no-local-values.sh --range "$bad" HEAD > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: --range must gate the title" >&2
} || pass=$((pass + 1))
GATE_BODY="see ${x}-3" sh scripts/no-local-values.sh --range "$bad" HEAD > /dev/null 2>&1 && {
  fail=$((fail + 1))
  echo "FAIL: --range must gate the description" >&2
} || pass=$((pass + 1))
# an unresolvable base falls back to HEAD alone
sh scripts/no-local-values.sh --range 0000000000000000000000000000000000000000 HEAD > /dev/null 2>&1 && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: --range with an unresolvable base checks HEAD only" >&2
}

# 8. staged mode runs the same records as --all (path-aware SVG exemption, the user's
# diff settings do not matter)
mkdir "$work/st" && cd "$work/st" || exit 1
mkdir scripts && cp "$work/scripts/no-local-values.sh" scripts/
git init -q . && git config user.email t@a.hole && git config user.name nil
git config diff.noprefix true
git config diff.mnemonicPrefix true
staged() {
  label="$1"
  want="$2"
  file="$3"
  printf '%s\n' "$4" > "$file"
  git add "$file" > /dev/null 2>&1
  sh scripts/no-local-values.sh > /dev/null 2>&1
  rc=$?
  git rm -q --cached "$file" > /dev/null 2>&1
  rm -f "$file"
  got=pass
  [ "$rc" -ne 0 ] && got=fail
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    echo "FAIL: staged $label (wanted $want, got $got)" >&2
  fi
}
staged "svg path data exempt" pass a.svg "M ${ph2} 555 1234 L 0 0"
staged "phone in a text file" fail a.txt "call ${ph2}-867-5309"
staged "hostname under noprefix diff" fail b.txt "ssh ${x}-12"
staged "svg prose line still scanned" fail c.svg "<text>call ${ph2}-867-5309</text>"
cd "$work" || exit 1

# 9. --check-pin without a hash tool reports the missing tool, not drift
nohash=$(mktemp -d)
for t in sh git grep sed tr cut cat dirname basename mktemp cmp sort split paste find xargs head rm; do
  p=$(command -v "$t" 2> /dev/null) && ln -s "$p" "$nohash/$t"
done
printf x > scripts/no-local-values.sha256
out=$(PATH="$nohash" sh scripts/no-local-values.sh --check-pin 2>&1)
rc=$?
case "$out" in *"neither sha256sum nor shasum"*) [ "$rc" -eq 2 ] && pass=$((pass + 1)) || {
  fail=$((fail + 1))
  echo "FAIL: missing hash tool exits 2" >&2
} ;; *)
  fail=$((fail + 1))
  echo "FAIL: missing hash tool must be reported" >&2
  ;;
esac
rm -rf "$nohash"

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
