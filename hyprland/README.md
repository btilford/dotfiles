# Hyprland Dotfiles

Stow-managed Hyprland configuration for a multi-monitor AMD desktop with Nvidia/Intel laptop support.

## Verified Working Versions

| Package              | Version    |
| -------------------- | ---------- |
| hyprland             | 0.54.3     |
| awww                 | 0.12.0     |
| hypridle             | 0.1.7      |
| hyprlock             | 0.9.4      |
| hyprpaper            | 0.8.3      |
| hyprcursor           | 0.1.13     |
| hyprutils            | 0.12.0     |
| hyprlang             | 0.6.8      |
| aquamarine           | 0.10.0     |
| hyprgraphics         | 0.5.1      |
| waybar               | 0.15.0     |
| rofi                 | 2.0.0      |
| wallust              | 3.5.2      |
| ghostty              | 1.3.1      |
| swaync               | 0.12.6     |
| networkmanager-dmenu | 2.6.3      |
| wlogout              | 1.2.2      |
| nwg-dock-hyprland    | 0.4.8      |

## Stow Packages

| Package    | Contents                                  |
| ---------- | ----------------------------------------- |
| `hyprland` | Hyprland, Waybar, Rofi, wlogout, swaync   |
| `wallust`  | Wallust config + color templates          |

### Installing

```bash
cd ~/dotfiles
stow --no-folding hyprland
stow --no-folding wallust
mise run setup:hyprland   # starts hypr-log-cap.timer — see below
```

## Log Cap (`hypr-log-cap.timer`)

Hyprland writes `$XDG_RUNTIME_DIR/hypr/<instance-signature>/hyprland.log` and
never rotates it. That directory is a RAM-backed tmpfs. On 2026-11-27 the log
grew to 13 GB, filled `/run/user/$UID`, and held 13 GB of RAM. Every program
that writes runtime state then failed with `no space left on device`.

`hypr-log-cap.timer` runs `~/.config/hypr/scripts/hypr-log-cap` every 2
minutes. The script does not use logrotate's `copytruncate`. Hyprland opens
the log without `O_APPEND`, so after a truncate its next write lands at its old
offset. The file becomes sparse, and its apparent size never drops again. A
size check then fires on every run, and each copy reads and compresses every
hole.

The script releases the RAM in place with `fallocate --punch-hole`. It never
truncates the file and never moves the offset of the writer. It does not use
logrotate at all.

One pass does these steps for each log that is over the cap:

1. It copies the range `[offset, st_size)` with one bounded
   `dd iflag=skip_bytes,count_bytes` into `gzip`. Bytes that Hyprland writes
   during the pass stay for the next pass.
2. It writes the new state (`inode size`) through a temporary file and `mv`,
   before the punch.
3. It punches `[0, st_size)`.

| Setting | Value | Reason |
| ------- | ----- | ------ |
| Trigger | 50M allocated bytes (`st_blocks`) | Allocated bytes are the RAM that the file holds. The apparent size has no meaning in a sparse file. |
| Method | copy the new range, then `fallocate --punch-hole` | Each run reads only the bytes written since the previous run, so its cost does not grow with the history of the log. |
| Kept | one `hyprland.log.1.gz` per instance | It holds the text of the last archived range. It is in `$XDG_STATE_HOME/hypr/logs/<signature>/` on disk, never in the tmpfs. |
| Pruned | 7 days | Archive directories of instances that no longer run. |
| State | `$XDG_STATE_HOME/hypr/logs/<signature>/offset` | `inode offset`. The end of the range that the previous run archived. A different inode resets it, so a recreated log is never punched past bytes that were not archived. |
| No state | start at allocated bytes back from the end of the last page | The data of a punched or truncated log sits at its end. The pass skips the holes instead of reading gigabytes of NULs. |
| Interval | every 2 minutes | The incident rate was at least 75 KB/s. At ten times that rate, the log overshoots the cap by less than 100 MB. |

The service has `ConditionPathExistsGlob=%t/hypr/*/hyprland.log`. When
Hyprland does not run, systemd skips the service and logs no failure.

### Install

Run the task from the primary checkout. The links point at the checkout that
runs it.

```bash
cd ~/dotfiles
mise run setup:hyprland
```

The task is idempotent. It does these steps:

1. It makes sure that `fallocate`, `gzip` and `numfmt` are installed.
2. It links the script and the two units one by one. It does not restow the
   package, because `stow -R hyprland` aborts on `lua/colors.lua`. The links
   go under `~/.config`, because stow targets `~` and the unit runs
   `%h/.config/hypr/scripts/hypr-log-cap`. If any parent directory is a
   symlink (a folded stow directory), the task stops and prints the
   `stow -R --no-folding` repair. Do not move the file: that deletes it from
   the repo.
3. It links `timers.target.wants/hypr-log-cap.timer` by hand, then starts
   the timer. Do not use `systemctl --user enable`/`disable` on a stowed
   unit. `disable` deletes the stow symlink.

Check it with `systemctl --user list-timers hypr-log-cap.timer`.

To test the script against a fake runtime dir, override the environment:

```bash
XDG_RUNTIME_DIR=$PWD/fake/run XDG_STATE_HOME=$PWD/fake/state \
  hyprland/.config/hypr/scripts/hypr-log-cap
```

### Root cause of the 2026-11-27 incident

Hyprland's aquamarine backend logged
`atomic drm: failed to create a damage blob` and
`drm: Disabling output DVI-I-1` in a loop. The cap limits the damage. It
does not fix the DRM error, and the monitor config is unchanged.

## Structure

```text
hyprland/.config/hypr/
├── hyprland.conf           # Main entry point — sources all conf/ files
├── hypridle.conf           # Idle/sleep/lock timeouts
├── hyprlock.conf           # Lock screen layout
├── hyprpaper.conf          # Static wallpaper (unused — awww used instead)
├── pyprland.toml           # Pyprland plugin config
├── conf/
│   ├── animations/         # Animation presets (default/disabled/standard)
│   ├── decorations/        # Blur, shadows, opacity
│   ├── environments/       # Env vars (default + nvidia)
│   ├── keybindings/        # All key bindings
│   ├── layouts/            # Dwindle/master layout options
│   ├── monitors/           # Monitor configs (default/laptop/fwd)
│   ├── windowrules/        # Window and layer rules
│   └── workspaces/         # Named persistent workspace definitions
├── scripts/                # Helper shell scripts
├── shaders/                # GLSL screen shaders (blue light filter etc.)
├── themes/                 # Static color palette (fallback)
└── wallust/                # Runtime wallust-generated colors (git-ignored)

wallust/.config/wallust/
├── wallust.toml            # Wallust config + template mappings
└── templates/              # Color templates for each app
    ├── colors-hyprland.conf
    ├── colors-waybar.css
    ├── colors-rofi.rasi
    ├── colors-ghostty.conf
    └── colors-swaync.css
```

## Wallust Color Pipeline

Wallpaper changes every 30 minutes via `WallpaperAutoChange.sh`. Each change triggers `WallustSwww.sh` which runs wallust and regenerates colors for all apps:

```text
awww (wallpaper) → wallust run -s <image>
                        ↓ generates
~/.config/hypr/wallust/wallust-hyprland.conf   → Hyprland borders
~/.config/waybar/wallust/colors-waybar.css     → Waybar (imported in style.css)
~/.config/rofi/wallust/colors-rofi.rasi        → Rofi
~/.config/ghostty/wallust.conf                 → Ghostty palette
~/.config/swaync/wallust/colors-wallust.css    → SwayNC
```

Wallust template variables: `{{color0}}`–`{{color15}}`, `{{foreground}}`, `{{background}}`, `{{cursor}}`.
Filters: `| strip` removes `#` prefix, `| rgb` outputs `R,G,B` decimal.

## Key Bindings

| Binding          | Action                        |
| ---------------- | ----------------------------- |
| `Super+Return`   | Ghostty terminal              |
| `Super+B`        | Brave browser                 |
| `Super+R`        | Rofi launcher                 |
| `Super+Q`        | Kill window                   |
| `Super+F`        | Fullscreen                    |
| `Super+T`        | Toggle float + center         |
| `Super+L` (hjkl) | Move focus                    |
| `Super+Escape`   | wlogout menu                  |
| `Ctrl+Alt+L`     | Lock screen                   |
| `Super+E`        | Yazi file manager             |
| `Ctrl+Alt+V`     | Clipse clipboard manager      |
| `Super+Shift+B`  | Reload Waybar                 |
| `Super+0–9`      | Switch workspace              |
| `Super+F1–F3`    | Switch to XR1–XR3 (glasses)   |
| `Super+Shift+F1–F3` | Move window to XR1–XR3     |

## Waybar

- **Left-click network** → `networkmanager_dmenu` (rofi connection picker)
- **Right-click network** → `nm-connection-editor` (full GUI)
- **Right-click clock** → calendar popup (scroll to navigate months)
- **Left-click clock** → toggle time/date format
- Colors sourced from `wallust/colors-waybar.css` via `@import` in `style.css`

## Monitor Setup

4-monitor desk setup at 1.5x scale:

| Monitor          | Position         | Transform    |
| ---------------- | ---------------- | ------------ |
| Dell U3225QE     | center (primary) | landscape    |
| XPPen UGD MD180U | bottom center    | landscape    |
| Dell S2725QC     | left             | rotated 90°  |
| Dell S2725QC     | right            | rotated 270° |
| XREAL One Pro    | auto-right       | landscape    |

The XREAL One Pro is AR glasses, not a panel on the desk: a 1920x1080 virtual
display over DP alt-mode, driven at 120Hz and **scale 1** rather than 1.5 — a
downscale into 1080p optics costs sharpness where text is already hardest to
read. It is plugged in place of one of the USB-C sinks (the two portraits or the
tablet), so the two do not normally coexist. Placement is `auto-right` rather
than a fixed coordinate — the glasses are the one display that travels, so the
same config has to sit them next to a laptop panel as readily as next to this
desk. It gets three
non-persistent workspaces, XR1–XR3 (11–13), all scrolling with full-width
columns — see `lua/layout-auto.lua`.

### Hotplug garbage

An output added mid-session comes up with stale content in its scanout buffer —
a small static patch of colored noise that nothing repaints away, because Hyprland
only draws regions it believes changed. It is invisible to `grim` (which renders
into a fresh buffer), which is what made it look like a cable or panel fault.
`debug:damage_tracking = 0` does not help; only a modeset replaces the buffer.

`lua/monitors.lua` DPMS-cycles any output added after startup, which fixes it
automatically. `Super+S` then `d` is the manual cure for an output already up.

Alternate configs in `conf/monitors/`: `laptop.conf` (1.0x scale), `fwd.conf` (no dock variant).

## Hardware Notes

### AMD (default)

No special configuration needed. Default `environments/default.conf` applies.

### Nvidia laptops

Source `conf/environments/nvidia.conf` from `hyprland.conf` for the Nvidia-specific env vars.
`hyprlock` uses `renderer = egl` which works correctly on Nvidia, AMD, and Intel.

### `awww` (replaces `swww`)

Arch Linux renamed `swww` → `awww` in March 2026. All scripts updated to use `awww`/`awww-daemon`.
Cache dir: `~/.cache/awww/` (created automatically on startup via `autostart.conf`).

## Known Issues & Notes

- **Wallust background color**: Ghostty uses a fixed `background = #1a1b26` rather than the wallust-generated background to ensure consistent text contrast across all wallpapers. Only the 16-color palette and foreground come from wallust.
- **Rofi transparency**: Base layer uses `rgba({{background | rgb}}, 0.3)` — adjust the alpha in `wallust/templates/colors-rofi.rasi` and re-run `wallust run -s <wallpaper>` to change.
- **pyprland**: Config present in `pyprland.toml` but package not currently installed. Install with `pacman -S pyprland` to enable scratchpad/expose/shift_monitors features.
- **SwayNC layerrules**: `name` must be the first key in any named block in Hyprland 0.54+.
