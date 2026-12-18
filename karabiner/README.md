# karabiner — Ulanzi AU05 Vibe Key gestures (macOS)

> **Superseded (2026-12-17) by [`kanata/`](../kanata/README.md).** Karabiner-Elements
> is no longer declared in metapac. It bundles a different VirtualHIDDevice driver
> version than kanata, so the two cannot share a machine. This package is kept only
> until kanata is verified on hardware.

Overview, device findings and the Linux side: [`docs/vibe-key.md`](../docs/vibe-key.md).

The macOS counterpart of `kmonad/.config/kmonad/au05.kbd`. Same gestures, done by
Karabiner-Elements (already in `metapac/.../macos.toml`, so both Macs have it).
No Ulanzi software needed: the AU05 sends plain keys from its on-device table and
Karabiner rewrites them, scoped to the AU05 only (`vendor_id` 65521 /
`product_id` 221, USB `fff1:00dd`).

| Control | Tap | Double-tap | Hold |
|---|---|---|---|
| Voice | Enter | Shift+Tab | F13 → Hex push-to-talk |
| Select | Space | Tab | Cmd |
| Negative | Esc | q | Ctrl + nav: voice tap/double = Ctrl+L/H, knob = Ctrl+J/K (tmux panes) |
| Knob press | j | k | — |
| Knob turn | Down / Up | | |

Differences from Linux: hold Select is a plain Cmd (no nav layer). Super+h/j/k/l
moves Hyprland windows on Linux, but Cmd+H hides the app and Cmd+L focuses the
address bar on macOS, so remapping under Cmd does more harm than good.

## Files

- `gen-au05.py` — the source. Regenerate after any edit:
  `python3 karabiner/gen-au05.py > karabiner/.config/karabiner/assets/complex_modifications/au05.json`
- `.config/karabiner/assets/complex_modifications/au05.json` — generated, stowed.

`~/.config/karabiner/karabiner.json` is **not** in this package. Karabiner
rewrites it from its own UI, so it is excluded-tier (see the repo CLAUDE.md,
"Files the repo does not own"). Only the importable asset is repo-owned.

## Setup, per Mac

```console
cd ~/dotfiles && stow --no-folding karabiner
```

1. Karabiner-Elements → Settings → Complex Modifications → Add predefined rule →
   "Ulanzi AU05 Vibe Key gestures" → Enable.
2. Devices → turn on "Modify events" for the AU05 (it is a keyboard; Karabiner
   only rewrites devices it is told to).
3. Hex → set the dictation shortcut to **F13**, hold mode.

Work Mac: Karabiner needs its DriverKit system extension approved. If device
management blocks it, fall back to Hex's own shortcut on the raw key (Left
Option) — push-to-talk still works, the gestures do not.

## Known edges (untested on hardware)

- Single taps fire after the 200 ms double-tap window. Pressing any other key
  inside that window cancels the pending tap (Karabiner's delayed-action rule),
  so a fast Esc-then-type can lose the Esc.
- Per-trigger microphone (AU05 mic for the Vibe Key, another mic for keyboard
  shortcuts) is Linux-only for now: it needs the `hex` CLI on macOS, unverified.
