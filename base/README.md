# base — cross-toolkit appearance and a couple of stray dotfiles

Stow package. `stow --no-folding base` from `~/dotfiles`.

| Path | Installs to | Purpose |
|------|-------------|---------|
| `.Xresources` | `~/.Xresources` | `Xcursor.theme: Bibata-Modern-Ice` — the XWayland cursor |
| `.config/qt6ct/qt6ct.conf` | `~/.config/qt6ct/qt6ct.conf` | Qt 6 style, palette, icon theme, fonts |
| `.yarnrc.yml` | `~/.yarnrc.yml` | yarn supply-chain gate |

## Why the same theme is declared four times

There is no single place to set "the theme" for a Wayland session that also runs
XWayland clients. Each toolkit generation reads its own file and ignores the
others:

- **GTK 2** reads `~/.gtkrc-2.0` only — **not tracked**, see below.
- **GTK 3/4** read `~/.config/gtk-3.0/settings.ini` — **not in this package**;
  under Hyprland those are set through `gsettings`/portal by the `hyprland`
  package.
- **Qt 6** reads qt6ct when `QT_QPA_PLATFORMTHEME=qt6ct` is exported (the
  `hyprland` package's `environments.lua` does that).
- **XWayland/legacy X clients** get theirs from `xsettingsd` (**not tracked**),
  and cursors from `.Xresources`.

Change the theme and you change it in all four, or one class of app goes light
while everything else is dark.

## `.gtkrc-2.0` and `xsettingsd.conf` are machine-owned

Both used to be tracked here as frozen seeds. They are now excluded (listed in
`.stow-local-ignore` and `.gitignore`) for two reasons:

- KDE's kded `gtkconfig` module rewrites them at every Plasma login, by
  replacing the file rather than writing through the stow symlink. The link broke on every save and the
  package showed as PARTIAL.
- The values are per display. `Gdk/UnscaledDPI` (DPI × 1024, the protocol's
  unit) and the cursor size differ between machines.

Nothing fails when either file is absent: GTK 2 apps fall back to the default
theme until something writes the file. Set the theme per machine: Plasma's
System Settings writes both files. The last tracked copy is in git history (Breeze-Dark, breeze_cursors,
Noto Sans 10) if you want a starting point.

## `.yarnrc.yml` is a supply-chain gate, not a preference

```yaml
npmMinimalAgeGate: 10080   # 7 days, in minutes
npmPreapprovedPackages: []
```

yarn refuses to install any npm release younger than a week, which is the window
in which a compromised-maintainer publish is normally caught and yanked. To take
a fresh release deliberately, add that one package to `npmPreapprovedPackages` —
do not lower the gate.

Note this is user-global: it applies to every yarn project on the machine.
