#!/usr/bin/env bash
# Add Superlogical's Rex pacman repository and install rex (mise run setup:rex).
#
# Arch only. metapac declares `rex` in desktop-arch.toml, but the package lives
# in the vendor repository, so on a machine without it metapac rejects `rex` as
# invalid and aborts the whole sync. Run this once per Arch machine, BEFORE
# `mise run metapac -- sync`. It needs sudo, so run it from a real terminal:
# `!` in an agent session has no TTY for the password prompt.
#
# Idempotent. The steps are the ones upstream install.sh performs
# (https://pkgs.superlogical.com/rex/install.sh), minus everything that is not
# Arch, plus one check it lacks: the signing key is trusted only if its
# fingerprint matches the one pinned here. rex depends on rex-keyring, which
# keeps the keys current after this first import.
#
#   mise run setup:rex                        # stable channel
#   REX_CHANNEL=preview mise run setup:rex    # or snapshot (every build)
#
# A channel change rewrites /etc/pacman.d/rex.conf; the next -Syu follows it.
# The package's systemd units are not enabled; `rex server install` does that.
set -euo pipefail

fpr=E28636AC71905C6DDE40C1EDFAA6B80F641307A7
channel=${REX_CHANNEL:-stable}
base=https://pkgs.superlogical.com/rex

die() {
  echo "setup:rex: $*" >&2
  exit 1
}

case $channel in
  stable | preview | snapshot) ;;
  *) die "REX_CHANNEL must be stable, preview or snapshot, not '$channel'" ;;
esac
command -v pacman > /dev/null 2>&1 || die "no pacman: this task is for Arch and derivatives"
if pacman -Q rex-bin > /dev/null 2>&1; then
  die "AUR rex-bin conflicts with rex; remove it first: sudo pacman -R rex-bin"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/rex.asc" "$base/keys/rex.asc"
# A throwaway home keeps gpg from creating ~/.gnupg just to read a key file.
mkdir -m 700 "$tmp/gnupg"
gpg --homedir "$tmp/gnupg" --show-keys --with-colons "$tmp/rex.asc" 2> /dev/null |
  grep -q "^fpr:::::::::$fpr:" ||
  die "rex.asc fingerprint is not $fpr; refusing to trust it"

sudo pacman-key --init
sudo pacman-key --add "$tmp/rex.asc"
sudo pacman-key --lsign-key "$fpr"

# SigLevel checks the signature on rex.db too, not only on each package.
# '$arch' is literal: pacman expands it.
# shellcheck disable=SC2016
conf=$(printf '[rex]\nSigLevel = Required DatabaseRequired\nServer = %s/arch/%s/$arch\n' "$base" "$channel")
if [[ "$(cat /etc/pacman.d/rex.conf 2> /dev/null)" != "$conf" ]]; then
  printf '%s\n' "$conf" | sudo install -m 0644 /dev/stdin /etc/pacman.d/rex.conf
  # A channel switch must drop the cached database. pacman keeps a cached
  # rex.db when the new channel's copy is older, but still replaces rex.db.sig,
  # so the pair stops matching and every sync fails with "signature ... is
  # invalid". Seen going from snapshot to stable.
  sudo rm -f /var/lib/pacman/sync/rex.db /var/lib/pacman/sync/rex.db.sig
fi
grep -qxF 'Include = /etc/pacman.d/rex.conf' /etc/pacman.conf ||
  echo 'Include = /etc/pacman.d/rex.conf' | sudo tee -a /etc/pacman.conf > /dev/null

# -Syu, not -S: Arch does not support partial upgrades. Name only rex, so
# rex-keyring is recorded as a dependency and metapac never sees it.
sudo pacman -Syu --needed rex
echo "setup:rex: installed $(pacman -Q rex). Next: rex server install"
