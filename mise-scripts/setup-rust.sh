#!/usr/bin/env bash
# Make rustup's cargo usable and give it a default toolchain. Idempotent, any OS.
#
#   mise run setup:rust
#
# Ownership: rustup owns every Rust toolchain on every host — the OS package
# manager installs rustup (brew `rustup` on macOS, `rustup` on Arch, by hand on
# WSL), rustup installs toolchains into ~/.rustup, and a repo pins its own with
# rust-toolchain.toml. mise does NOT manage Rust: its `rust` tool is a wrapper
# around this same rustup and these same ~/.rustup / ~/.cargo dirs, and it
# exports RUSTUP_TOOLCHAIN, which silently overrides both the default set here
# and a repo's rust-toolchain.toml. So never `mise use rust` globally.
#
# What it does:
#   1. macOS: brew's rustup is KEG-ONLY — its proxies (cargo, rustc, rustup, …)
#      live in $(brew --prefix)/opt/rustup/bin, which nothing puts on PATH. The
#      shells and `mise run metapac` add only ~/.cargo/bin, so link each proxy
#      there. They are rustup's multi-call binary, dispatching on argv[0], so a
#      same-named symlink behaves identically. A real file already there (a
#      rustup-init install) is left alone.
#   2. Any OS: with no default toolchain every proxy fails with "no default is
#      configured", so install and select `stable`.
#
# Run it once per machine BEFORE the first `mise run metapac -- sync`: metapac
# runs Brew before Cargo, so a fresh sync installs rustup and then dies in the
# cargo backend — which is also what installs metapac itself on macOS.

set -euo pipefail

die() {
  echo "setup:rust: $*" >&2
  exit 1
}

cargo_bin="${CARGO_HOME:-$HOME/.cargo}/bin"

if [[ "$(uname -s)" == Darwin ]]; then
  command -v brew > /dev/null 2>&1 || die "Homebrew not found; install it first"
  keg="$(brew --prefix)/opt/rustup/bin"
  [[ -d "$keg" ]] || die "brew rustup not installed: brew install rustup"
  mkdir -p "$cargo_bin"
  for proxy in "$keg"/*; do
    dest="$cargo_bin/$(basename "$proxy")"
    if [[ -e "$dest" && ! -L "$dest" ]]; then
      echo "setup:rust: skipping $dest: a real file, not a link (rustup-init install?)" >&2
      continue
    fi
    ln -sfn "$proxy" "$dest"
  done
  echo "setup:rust: linked brew rustup proxies into $cargo_bin"
fi

PATH="$cargo_bin:$PATH"
command -v rustup > /dev/null 2>&1 ||
  die "rustup not found (Arch: pacman -S rustup; WSL: https://rustup.rs)"

if rustup default > /dev/null 2>&1; then
  echo "setup:rust: default toolchain: $(rustup default)"
else
  rustup default stable
fi

if command -v mise > /dev/null 2>&1 && mise ls --global rust 2> /dev/null | grep -q .; then
  echo "setup:rust: WARNING: mise manages a global rust; it overrides rustup's default" \
    "via RUSTUP_TOOLCHAIN. Remove it: mise unuse -g rust" >&2
fi
