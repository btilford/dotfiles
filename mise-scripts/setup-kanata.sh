#!/usr/bin/env bash
# kanata on macOS: MacBook built-in keyboard + Ulanzi AU05 (mise run setup:kanata).
#
# kanata/ is not a stow package: kanata runs as root (the Karabiner virtual HID
# daemon's IPC socket is root-only), and a root daemon must not read config a
# user process can rewrite. So, like greeter/, this COPIES into system paths:
#
#   kanata/*.kbd            -> /etc/kanata/                    (root:wheel 644)
#   kanata binary           -> /usr/local/libexec/kanata/      (root:wheel 755)
#   generated plists        -> /Library/LaunchDaemons/         (root:wheel 644)
#     org.pqrs.Karabiner-VirtualHIDDevice-Daemon   the driver's user-space half
#     dev.kanata.macbook                           kanata on macbook.kbd
#     dev.kanata.au05                              kanata on au05.kbd
#
# Idempotent: re-run after editing anything under kanata/. Needs sudo.
#
#   mise run setup:kanata              # normal
#   mise run setup:kanata -- --debug   # kanata logs every key in and out, to
#                                      # /var/log/kanata-*.log; re-run without
#                                      # the flag to turn it off again
#
# The driver is version-locked to kanata: each kanata release is built against
# one Karabiner-DriverKit-VirtualHIDDevice IPC, and pqrs changes the protocol
# between minor versions. Karabiner-Elements bundles its own (newer) copy, so
# the two cannot share a machine — this refuses to run while it is installed.
# `brew pin kanata` keeps an upgrade from silently outrunning the driver; to move
# both, add the new pair to driver_for() and `brew unpin kanata`.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
src=$repo/kanata
etc=/etc/kanata
daemons=/Library/LaunchDaemons
pqrs="/Library/Application Support/org.pqrs/Karabiner-DriverKit-VirtualHIDDevice"
manager=/Applications/.Karabiner-VirtualHIDDevice-Manager.app
vhid_label=org.pqrs.Karabiner-VirtualHIDDevice-Daemon
instances=(macbook au05)
debug=()

for arg in "$@"; do
  case $arg in
    --debug) debug=(--debug) ;;
    *)
      echo "usage: $0 [--debug]" >&2
      exit 2
      ;;
  esac
done

say() { printf '==> %s\n' "$*"; }
die() {
  printf 'setup:kanata: %s\n' "$*" >&2
  exit 1
}

[[ $(uname -s) == Darwin ]] || die "macOS only (Linux uses kmonad, see kmonad/README.md)"

# kanata minor -> "driver-version sha256-of-pkg". Source: kanata's
# docs/setup-macos.md at the matching tag; digest from the pqrs GitHub release.
driver_for() {
  case $1 in
    1.12) echo "6.2.0 9e8c46239f0748161241e42444857901224e5c82f5b58a1731df4c70bf0736a8" ;;
    *) return 1 ;;
  esac
}

# 1. No Karabiner-Elements: its bundled driver is a different IPC version.
if [[ -d /Applications/Karabiner-Elements.app ]]; then
  die "Karabiner-Elements is installed; its bundled driver conflicts with kanata's.
  brew uninstall --cask karabiner-elements     # its uninstaller removes the driver too
  then reboot, and re-run this task"
fi

# 2. kanata, and the driver version it needs. Resolved from brew's own prefix,
# never a PATH lookup: whatever is found here is what root will run.
brew_bin=$(brew --prefix kanata 2> /dev/null)/bin/kanata
[[ -x $brew_bin ]] || die "kanata not installed (metapac macos.toml): brew install kanata"
brew_bin=$(realpath "$brew_bin")
kver=$("$brew_bin" --version | awk '{print $2}')
pair=$(driver_for "${kver%.*}") ||
  die "no known driver for kanata $kver — add it to driver_for() from kanata's docs/setup-macos.md"
read -r drv_ver drv_sha <<< "$pair"
grep -qx kanata <<< "$(brew list --pinned 2> /dev/null)" || {
  say "brew pin kanata (an upgrade must not outrun driver $drv_ver)"
  brew pin kanata
}

# 3. The driver package.
have=$(defaults read "$manager/Contents/Info.plist" CFBundleShortVersionString 2> /dev/null || true)
if [[ $have != "$drv_ver" ]]; then
  say "installing Karabiner-DriverKit-VirtualHIDDevice $drv_ver (have: ${have:-none})"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  pkg=$tmp/Karabiner-DriverKit-VirtualHIDDevice-$drv_ver.pkg
  curl -fsSL -o "$pkg" \
    "https://github.com/pqrs-org/Karabiner-DriverKit-VirtualHIDDevice/releases/download/v$drv_ver/Karabiner-DriverKit-VirtualHIDDevice-$drv_ver.pkg"
  echo "$drv_sha  $pkg" | shasum -a 256 -c - > /dev/null || die "driver pkg checksum mismatch"
  sudo installer -pkg "$pkg" -target /
fi

say "activating the driver extension"
sudo "$manager/Contents/MacOS/Karabiner-VirtualHIDDevice-Manager" forceActivate > /dev/null
state=$(systemextensionsctl list 2> /dev/null | grep 'org.pqrs.Karabiner-DriverKit-VirtualHIDDevice' || true)
case $state in
  *"[activated enabled]"*) ;;
  *)
    die "driver extension not enabled yet (${state##*\[}
  approve it: System Settings > General > Login Items & Extensions > Driver Extensions
  then re-run this task"
    ;;
esac

# 4. Configs: validate before anything is replaced, then copy root-owned.
for i in "${instances[@]}"; do
  "$brew_bin" --check -c "$src/$i.kbd" > /dev/null 2>&1 || {
    "$brew_bin" --check -c "$src/$i.kbd" >&2 || true
    die "$i.kbd does not validate; nothing installed"
  }
done
say "installing $etc"
sudo install -d -o root -g wheel -m 755 "$etc"
for i in "${instances[@]}"; do
  sudo install -o root -g wheel -m 644 "$src/$i.kbd" "$etc/$i.kbd"
done

# 5. The binary root runs. A root daemon must not exec a file that a user
# process can replace, and the Homebrew Cellar is user-writable: anything running
# as this user could swap the binary and get root at the next daemon start. So
# root runs a root-owned COPY. It is replaced only when the bytes differ, so a
# re-run with the same kanata keeps the permission grants below.
bin=/usr/local/libexec/kanata/kanata
if ! sudo cmp -s "$brew_bin" "$bin"; then
  say "installing $bin (kanata $kver)"
  sudo install -d -o root -g wheel -m 755 "${bin%/*}"
  sudo install -o root -g wheel -m 755 "$brew_bin" "$bin"
fi
[[ $("$bin" --version | awk '{print $2}') == "$kver" ]] || die "$bin is not kanata $kver after install"

# 6. LaunchDaemons. Generated, not tracked.
plist() { # label, log, program args...
  local label=$1 log=$2
  shift 2
  printf '<?xml version="1.0" encoding="UTF-8"?>\n'
  printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
  printf '<!-- Generated by dotfiles mise-scripts/setup-kanata.sh; edit there. -->\n'
  printf '<plist version="1.0">\n<dict>\n'
  printf '  <key>Label</key><string>%s</string>\n' "$label"
  printf '  <key>ProgramArguments</key>\n  <array>\n'
  printf '    <string>%s</string>\n' "$@"
  printf '  </array>\n'
  printf '  <key>UserName</key><string>root</string>\n'
  printf '  <key>RunAtLoad</key><true/>\n'
  # kanata: restart on a crash, NOT after a clean exit — the emergency exit
  # (Left Ctrl + Space + Esc) exits 0 and must stay stopped, or it is no escape.
  if [[ $label == dev.kanata.* ]]; then
    printf '  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>\n'
  else
    printf '  <key>KeepAlive</key><true/>\n'
  fi
  printf '  <key>ThrottleInterval</key><integer>10</integer>\n'
  printf '  <key>StandardOutPath</key><string>%s</string>\n' "$log"
  printf '  <key>StandardErrorPath</key><string>%s</string>\n' "$log"
  printf '</dict>\n</plist>\n'
}

load() { # label, plist content on stdin
  local label=$1 dst=$daemons/$1.plist new
  new=$(cat)
  if [[ -f $dst ]] && [[ $(cat "$dst") == "$new" ]] && sudo launchctl print "system/$label" > /dev/null 2>&1; then
    sudo launchctl kickstart -k "system/$label"
    return
  fi
  say "installing $dst"
  printf '%s\n' "$new" | sudo tee "$dst" > /dev/null
  sudo chown root:wheel "$dst"
  sudo chmod 644 "$dst"
  sudo launchctl bootout "system/$label" 2> /dev/null || true
  sudo launchctl bootstrap system "$dst"
}

plist "$vhid_label" /var/log/karabiner-vhid-daemon.log \
  "$pqrs/Applications/Karabiner-VirtualHIDDevice-Daemon.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Daemon" |
  load "$vhid_label"
for i in "${instances[@]}"; do
  plist "dev.kanata.$i" "/var/log/kanata-$i.log" "$bin" --no-wait ${debug[@]+"${debug[@]}"} -c "$etc/$i.kbd" |
    load "dev.kanata.$i"
done

# 7. Report. Input Monitoring AND Accessibility are TCC grants only the user can
# give (kanata 1.12 checks both before it opens a device). They name the binary
# copied above, so they have to be redone whenever a new kanata replaces it.
sleep 3
for i in "${instances[@]}"; do
  printf '%-8s %s\n' "$i" "$(sudo launchctl print "system/dev.kanata.$i" 2> /dev/null | awk '/^\tstate =/{print $3}')"
  sudo tail -n 3 "/var/log/kanata-$i.log" 2> /dev/null | sed 's/^/         /'
done
cat << EOF

If a log names a missing permission, kanata needs BOTH of these, for this path:
  System Settings > Privacy & Security > Input Monitoring
  System Settings > Privacy & Security > Accessibility
    (macOS 27.3+: System & App Protection Override > Override System Protections)
    $bin
  Easiest: open -R '$bin'  and drag it into each list. Then: mise run setup:kanata
Escape hatch: hold Left Ctrl + Space + Esc (built-in keyboard) to stop kanata.
EOF
