# kanata — macOS keyboard remapping

The macOS counterpart of [`kmonad/`](../kmonad/README.md). kanata reads a
dialect of kmonad's `.kbd` syntax, so each file here is a port of a kmonad one:

| File | Device (IOKit product name) | Port of |
|---|---|---|
| `macbook.kbd` | `Apple Internal Keyboard / Trackpad` | `kmonad/.config/kmonad/linux-shared.kbd` |
| `au05.kbd` | `AU05` (Ulanzi Vibe Key, see [`docs/vibe-key.md`](../docs/vibe-key.md)) | `kmonad/.config/kmonad/au05.kbd` |

Why kanata and not kmonad on the Mac: kmonad has no Homebrew formula (a GHC
source build), and both need the same pqrs driver anyway. kanata is a bottled
formula with nearly the same syntax.

## Not a stow package

kanata must run as **root**: the Karabiner virtual HID daemon exposes its IPC
socket under `/Library/Application Support/org.pqrs/tmp/rootonly/`. A root
daemon should not read config that any user process can rewrite, so
`mise run setup:kanata` **copies** these files into `/etc/kanata` (root-owned),
the `greeter/` pattern. `stow-status.sh` lists `kanata` under `not_packages`.

**Edit here, then re-run `mise run setup:kanata`.** It validates each file with
`kanata --check` before replacing anything, then restarts the daemons.

Writing to `/etc` is still not the main risk with a root daemon. The Homebrew
build is compiled without `cmd` (`kanata --check` prints "compiled to never
allow cmd"), so a config cannot run commands as root.

## What the task installs

| Piece | Where |
|---|---|
| Karabiner-DriverKit-VirtualHIDDevice **6.2.0** (pinned, sha256-checked) | `.pkg` from the pqrs GitHub release |
| driver daemon | `/Library/LaunchDaemons/org.pqrs.Karabiner-VirtualHIDDevice-Daemon.plist` |
| one kanata per device | `/Library/LaunchDaemons/dev.kanata.{macbook,au05}.plist`, logs `/var/log/kanata-*.log` |

One process per device because the AU05 and the built-in keyboard send the same
keys (Esc, Space, arrows, Left Option), and one config could not tell them
apart. Each file names its device with `macos-dev-names-include`.

The plists are generated, not tracked. They run a root-owned copy of the
binary, `/usr/local/libexec/kanata/kanata` (root:wheel 755), never the Homebrew
Cellar binary. The Cellar is user-writable, so a daemon that ran it would let
any process running as you replace the file and get root at the next start. The
task copies the binary again only when brew's copy has different bytes.

### The driver is version-locked to kanata

Each kanata release speaks one driver IPC version (1.12 → 6.2.0, 1.13 → 8.0.0),
and pqrs changes the protocol between minor versions. So:

- **Karabiner-Elements cannot be installed alongside.** It bundles its own newer
  driver (16.3 ships 8.5.0). The task refuses to run while it is present;
  `brew uninstall --cask karabiner-elements` removes it and its driver.
- **`brew pin kanata`** is applied by the task, so `brew upgrade` cannot move
  kanata past the driver. To upgrade, add the new pair to `driver_for()` in
  `mise-scripts/setup-kanata.sh`, `brew unpin kanata`, upgrade, re-run.
- **Never `sudo brew services start kanata`.** The formula ships a service, but
  it runs one instance on one config and knows nothing about the driver.

## Per machine, once

```console
brew uninstall --cask karabiner-elements   # if present; reboot after
mise run setup:kanata                      # installs driver, stops to ask for approval
# System Settings > General > Login Items & Extensions > Driver Extensions: enable it
mise run setup:kanata                      # again: configs + daemons
# Privacy & Security > Input Monitoring AND > Accessibility: add the path it prints
#   (macOS 27.3+: Accessibility is "System & App Protection Override")
mise run setup:kanata                      # restart with the permissions in place
```

kanata needs **both** permissions. 1.12 checks Input Monitoring first and then
Accessibility, so they fail one at a time. Grant them to the root-owned copy,
not the brew binary. The `+` file picker hides `/usr`, so run
`open -R /usr/local/libexec/kanata/kanata` and drag the binary into each list
instead.

On **macOS 27.3** the Accessibility list moved to Privacy & Security > **System
& App Protection Override**, which now spells out what that grant always
allowed. Add kanata with **Override System Protections**. The per-app **Choose
Apps** option does not fit a keyboard remapper, which has to type into every
app. Hex (the Vibe Key's dictation app) needs the same full grant: 3.9 treats a
per-app grant as not granted and never finishes onboarding.

Both grants name the binary at `/usr/local/libexec/kanata/kanata`. A kanata
upgrade replaces that file, so **redo both after every kanata upgrade.** On a
machine set up before this copy existed, the old grants name the Cellar path:
remove those entries and add the new path.

## Escape hatches

- **Hold Left Ctrl + Space + Esc** on the built-in keyboard. This is kanata's
  emergency exit. It exits 0, and the plist's `KeepAlive` only restarts a
  *failed* exit, so kanata stays stopped until the next boot or task run.
- **fn + Esc** switches the built-in keyboard to `passthru`, a stock layout
  with kanata still running. Press fn + Esc again to switch back.
- `sudo launchctl bootout system/dev.kanata.macbook` (or `.au05`).

## AU05 does nothing?

Check that the Vibe Key is awake before blaming kanata. Asleep, its USB dongle
stays enumerated (`hidutil list` still shows `AU05`), so kanata keeps the grab
and Hex keeps the microphone, but no keys arrive and the mic records silence.
Press a button to wake it. Turning the knob in `cat -v` should print arrow
escapes.

## macOS-specific choices in `macbook.kbd`

- **Thumb row.** This Mac swaps Option and Command in System Settings, and
  AeroSpace treats `alt` as SUPER on the key beside space. That setting
  belongs to the built-in keyboard device, and kanata types through the
  Karabiner virtual keyboard instead, so **the swap no longer applies once
  kanata runs**. `macbook.kbd` redoes it itself: Command sends Option, Option
  sends Cmd. Shift stays on the Shift keys. linux-shared's thumb Shifts are
  not ported.
- **Home row.** Same keycodes as linux-shared: Cmd on a / ;, Option
  (= SUPER) on d / k. The swap is on the thumb row only.
- **Top row.** Grabbing the keyboard bypasses Apple's fn translation, so kanata
  sees F1–F12. The base layer maps the printed media functions back
  (brightness, Mission Control, Spotlight, Dictation, Do Not Disturb, media,
  volume). Hold fn for real F-keys. fn is still emitted, so Globe works.
