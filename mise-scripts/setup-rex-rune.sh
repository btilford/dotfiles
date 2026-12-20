#!/usr/bin/env bash
# Add the Rex Rune pacman repository and install rex-rune-bin
# (mise run setup:rex-rune).
#
# Rex Rune (https://github.com/shuv1337/rex-rune, MIT) is an unofficial native
# Linux client for Rex. It attaches to a Rex server; the Linux `rex` package is
# a server only. It is not from Superlogical, and its package comes from the
# author's own repository, so the signing key is trusted only if its fingerprint
# matches the one pinned here, as in setup-rex.sh.
#
# Arch only. metapac declares `rex-rune-bin` in desktop-arch.toml, and without
# this repository metapac rejects it and aborts the whole sync. Run this once
# per Arch machine, BEFORE `mise run metapac -- sync`, from a real terminal: it
# needs sudo, and `!` in an agent session has no TTY for the password prompt.
#
# Idempotent. The steps are the ones in upstream docs/install.md.
set -euo pipefail

fpr=4BC4B85F4AF37FA0D834B0B52B192F3817340BAB
base=https://pkg.shuv.dev

die() {
  echo "setup:rex-rune: $*" >&2
  exit 1
}

command -v pacman > /dev/null 2>&1 || die "no pacman: this task is for Arch and derivatives"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl --proto '=https' --tlsv1.2 -fsSL -o "$tmp/rex-rune.asc" "$base/rex-linux-archive-key.asc"
# A throwaway home keeps gpg from creating ~/.gnupg just to read a key file.
mkdir -m 700 "$tmp/gnupg"
keys=$(gpg --homedir "$tmp/gnupg" --show-keys --with-colons "$tmp/rex-rune.asc" 2> /dev/null)
grep -q "^fpr:::::::::$fpr:" <<< "$keys" ||
  die "rex-linux-archive-key.asc fingerprint is not $fpr; refusing to trust it"

sudo pacman-key --init
sudo pacman-key --add "$tmp/rex-rune.asc"
sudo pacman-key --lsign-key "$fpr"

# The section name must be rex-linux: it is the name of the database file on the
# server (rex-linux.db), from before the project was renamed.
# '$arch' is literal: pacman expands it.
# shellcheck disable=SC2016
conf=$(printf '[rex-linux]\nSigLevel = Required DatabaseRequired\nServer = %s/arch/$arch\n' "$base")
if [[ "$(cat /etc/pacman.d/rex-rune.conf 2> /dev/null)" != "$conf" ]]; then
  printf '%s\n' "$conf" | sudo install -m 0644 /dev/stdin /etc/pacman.d/rex-rune.conf
fi
grep -qxF 'Include = /etc/pacman.d/rex-rune.conf' /etc/pacman.conf ||
  echo 'Include = /etc/pacman.d/rex-rune.conf' | sudo tee -a /etc/pacman.conf > /dev/null

# -Syu, not -S: Arch does not support partial upgrades.
sudo pacman -Syu --needed rex-rune-bin
echo "setup:rex-rune: installed $(pacman -Q rex-rune-bin)"
