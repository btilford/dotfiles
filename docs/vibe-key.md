# Ulanzi AU05 "Vibe Key"

A 3-key + knob dictation pad with a built-in mic. Used here as push-to-talk for
[Hex](https://github.com/kitlangton/Hex) plus terminal and tmux navigation in
agent CLIs (Claude Code, opencode, pi). No Ulanzi software runs on any machine:
Linux uses kmonad, macOS uses Karabiner-Elements.

![AU05 keymap](../kmonad/.config/kmonad/drawings/au05.svg)

Printable card (Linux and Mac on one page):
[`au05-keymap.pdf`](../kmonad/.config/kmonad/drawings/au05-keymap.pdf).

## Gestures

Hold = 180 ms. A single tap waits 200 ms for a possible second tap.

| Control | Tap | Double-tap | Hold · Linux | Hold · Mac |
|---|---|---|---|---|
| Voice | Enter | Shift+Tab | dictate (Hex, AU05 mic) | F13 → Hex |
| Select | Space | Tab | Super + nav | Cmd |
| Negative | Esc | q | Ctrl + nav | Ctrl + nav |
| Knob press | j | k | — | — |
| Knob turn | Down (cw) / Up (ccw) | | | |

**Nav layer.** While Negative (Ctrl) or, on Linux, Select (Super) is held, the
voice key and knob send vim directions: voice tap / double = L / H, knob press /
double = J / K. Ctrl moves between tmux panes (vim-tmux-navigator); Super moves
Hyprland window focus. On macOS, Select is a plain Cmd with no nav layer, because
Cmd+H hides the app and Cmd+L focuses the address bar.

**Dictation flow.** Hold voice, talk, release; the text pastes. Tap voice to send.

## What the device actually does

Findings from 2026-12-01, read with `halokey keys` and raw evdev captures:

- **2.4 GHz dongle only, no Bluetooth.** USB `fff1:00dd`. The dongle is a
  composite device: USB Audio Class mic, HID keyboard/mouse/consumer, and a
  vendor HID channel.
- **One plain key per control is stored on the device.** Factory table:

  | Slot | Control | Entry | Arrives as |
  |---|---|---|---|
  | 0 | voice | system page `0x04` | **Left Alt**, held for as long as the key is |
  | 1 | select | `0x58` | keypad Enter |
  | 2 | negative | `0x29` | Esc |
  | 3 | knob press | `0x2c` | Space |
  | 4 / 5 | knob cw / ccw | `0x51` / `0x52` | Down / Up |

- **Ulanzi Studio's tap / double-tap / hold mappings never reach the device.**
  Studio switches the dongle into a vendor event mode and runs the gestures on the
  computer, so they exist only while Studio runs. Every other machine sees the
  table above. This repo leaves the table at factory defaults and does the
  gestures in kmonad / Karabiner instead.
- The table can be rewritten (persistently) with the halokey CLI; see "Changing
  the device table" below. Not needed for this setup.
- The dongle can drop off the bus and re-enumerate on its own (seen on one USB
  port, every 4–7 s; stable on another). The Linux unit waits for it to return.
- Its **USB serial changes between plug-ins**, so `/dev/input/by-id` paths that
  include it go stale. Match by vendor/product or by a glob instead.

## Linux (Hyprland)

| Piece | File |
|---|---|
| Gestures | [`kmonad/.config/kmonad/au05.kbd`](../kmonad/.config/kmonad/au05.kbd) |
| Service | [`kmonad/.config/systemd/user/kmonad-au05.service`](../kmonad/.config/systemd/user/kmonad-au05.service) — finds the device by glob, waits for it after a disconnect |
| Dictation binds | `hyprland/.config/hypr/lua/keybindings.lua` — F13 (`XF86Tools`) on the `kmonad-au05` device only |
| Per-trigger mic | [`commands/.local/bin/hex-ptt`](../commands/.local/bin/hex-ptt) — Vibe Key → AU05 mic, keyboard chords → Razer |

```console
cd ~/dotfiles && stow --no-folding kmonad commands
systemctl --user daemon-reload
systemctl --user enable --now kmonad-au05.service
```

Escape hatch: `systemctl --user stop kmonad-au05` gives back the raw keys.

F13 reaches Hyprland as the keysym **`XF86Tools`** under the default XKB keymap;
a bind on `F13` never matches.

Hex keeps one microphone setting. `hex-ptt start <mic>` switches it just before
recording, only when the device is listed in `hex devices` (Hex accepts any
string and would silently record from nothing) and never mid-recording.

Keyboard dictation, for reference: hold `Super+Shift+T` (release `T` first), or
`Super+Space` then hold `T` / `G` toggle / `C` cancel / `V` paste last.

## macOS

| Piece | File |
|---|---|
| Gestures | [`kanata/au05.kbd`](../kanata/au05.kbd) — a port of the Linux `au05.kbd` |
| Daemon, driver | `mise run setup:kanata` ([`mise-scripts/setup-kanata.sh`](../mise-scripts/setup-kanata.sh)) |

Setup, the driver version lock and escape hatches:
[`kanata/README.md`](../kanata/README.md). Short version: run
`mise run setup:kanata` (it walks you through driver approval and Input
Monitoring), then set Hex's shortcut to **F13** in hold mode.

The same kanata setup remaps the MacBook's built-in keyboard (`kanata/macbook.kbd`)
in a second process. The two devices send overlapping keys, so each process
grabs exactly one of them.

Before 2026-12-17 the Mac side was a Karabiner-Elements rule (`karabiner/`).
Elements and kanata cannot coexist, because Elements bundles a different
driver version, and one remapper covering both devices won.

Without kanata (e.g. a work Mac that blocks the driver extension), set Hex's
shortcut to Left Option: push-to-talk works, the other gestures do not.

## Changing the device table

Only needed to change what the AU05 sends with no remapper running (e.g. on
Android). Uses [halokey](https://github.com/jiangzhuo/halokey)'s CLI, built from
source; the vendor channel is root-only without its udev rule.

```console
cargo build --release --locked -p halokey-cli      # in a halokey checkout
sudo target/release/halokey keys                   # read the six slots
sudo target/release/halokey set-key 0 kb 0x68      # e.g. voice -> F13
sudo target/release/halokey set-key 0 sys 0x04     # restore voice
```

Changing the table changes what kmonad and Karabiner receive: update `defsrc` in
`au05.kbd` and the `from` keys in `gen-au05.py` to match.

## Regenerating the drawings

```console
cd kmonad/.config/kmonad/drawings
keymap -c ../tools/draw-config.yaml draw au05.yaml > au05.svg
chromium --headless=new --no-pdf-header-footer --print-to-pdf=au05-keymap.pdf au05-keymap.html
```

`au05.yaml` and `au05.info.json` are hand-written: `kmonad-draw.py` only knows the
105-key layout.
