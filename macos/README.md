# macos — macOS-only bootstrap and window management

Stow package. macOS only. `stow --no-folding macos` from `~/dotfiles`.

| Path | Installs to |
|------|-------------|
| `.aerospace.toml` | `~/.aerospace.toml` |
| `Library/KeyBindings/DefaultKeyBinding.dict` | `~/Library/KeyBindings/DefaultKeyBinding.dict` |
| `Library/LaunchAgents/com.dotfiles.secrets.plist` | `~/Library/LaunchAgents/com.dotfiles.secrets.plist` (login-time secrets cache; load once with `launchctl bootstrap gui/$UID …`) |
| `Library/LaunchAgents/com.dotfiles.clipborg.plist` | `~/Library/LaunchAgents/com.dotfiles.clipborg.plist` (clipborg daemon for the login session; load once with `launchctl bootstrap gui/$UID …`) |
| `init.sh` | *(not stowed — a script you run once)* |

**AeroSpace** is the tiling window manager — the closest macOS gets to the
Hyprland layout on Linux, with workspaces and keyboard-driven focus rather than
Spaces. Read "AeroSpace mirrors the Hyprland keymap" below for the mapping.

## New Mac setup checklist

The once-per-machine macOS steps, in order. Nothing here can be committed: each
step writes System Settings, a permission, or a file outside the repo. The
cross-platform steps (gh-dash, hooks, git-spice, glab, atuin hooks…) are in
"Per-machine bootstrap" in the top-level `CLAUDE.md`; this list covers only what
is specific to macOS. When a new macOS-only step turns up, add it here.

### Before the first `mise run metapac -- sync`

- [ ] `mise run setup:rust`: links brew's keg-only rustup and sets a toolchain.
- [ ] Bridge metapac's config dir (see "Also needed on a Mac" below):
      `ln -s ~/.config/metapac ~/"Library/Application Support/metapac"`.

### Security and secrets

- [ ] Turn on FileVault (System Settings → Privacy & Security → FileVault). The
      secrets cache is on disk on macOS, and is encrypted at rest only with it.
- [ ] GPG signing: point the agent at pinentry-mac (the command is on the
      `pinentry-mac` entry in `metapac/.config/metapac/groups/macos.toml`).
- [ ] 1Password SSH agent: turn it on in 1Password (Settings → Developer), then
      link its socket where the SSH config expects it:
      `mkdir -p ~/.1password && ln -sfn ~/"Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ~/.1password/agent.sock`.
- [ ] Machine identity for `dotfiles-secrets`: install
      `~/.config/dotfiles/infisical-identity` (mode 600) and fill in both values.
      Create the client secret with **Max Number of Uses = 0**:
      `dotfiles-secrets` logs in on every fetch, so a limit of 1 is used up by
      the first call, and the failures after it lock the identity out.
      `dotfiles-secrets --check` should report `machine identity (no keyring)`.
- [ ] Login-time secrets cache: stow this package, then
      `launchctl bootstrap gui/$UID ~/Library/LaunchAgents/com.dotfiles.secrets.plist`.
- [ ] clipborg daemon at login: install the app bundles with clipborg's
      `packaging/macos/bundle.sh --install`, stow this package, then
      `launchctl bootstrap gui/$UID ~/Library/LaunchAgents/com.dotfiles.clipborg.plist`.
      Super+Y (`alt-y` in `.aerospace.toml`) opens the popup.

### Keyboard and System Settings

- [ ] Swap Option and Command on the built-in keyboard (System Settings →
      Keyboard → Keyboard Shortcuts… → Modifier Keys → select the keyboard).
      AeroSpace's `alt` depends on it; read "`alt` stands in for `SUPER`" below.
      Each keyboard is set separately. Don't swap again in a remapper.
- [ ] Mission Control and Spaces: the seven steps under "Native Spaces do not
      exist" below.
- [ ] Turn off the macOS screenshot shortcuts (⌘⇧3/4/5, Keyboard Shortcuts →
      Screenshots) if another tool takes them over.
- [ ] Turn off Spotlight's ⌘Space (Keyboard Shortcuts → Spotlight) if Raycast
      takes it.

### Apps: first launch

A cask only copies the app into `/Applications`. Nothing runs until the first
launch, and `start-at-login` takes effect only after it.

- [ ] AeroSpace: `open -a AeroSpace`, then grant Accessibility (System Settings
      → Privacy & Security → Accessibility). Check with
      `aerospace reload-config`; it must print nothing. A config error at launch
      leaves the app running with no server, so every `aerospace` command fails
      with "Can't connect to AeroSpace server".
- [ ] Raycast: first launch and onboarding. Bind the launcher (Hyprland's
      `SUPER + r`) and clipboard history (`SUPER + y`) inside Raycast.
- [ ] Verify the AeroSpace window rules' bundle identifiers with
      `aerospace list-apps` (see "Verify the window rules on the machine").

### Shell

- [ ] Shell-tool installers that append to `~/.zshrc`, `~/.bashrc` or
      `~/.bash_profile` write through stow symlinks into this repo. Move each
      addition into the untracked machine-local slot instead:
      `~/.config/{zshrc,bashrc}/99-local`, `~/.config/fish/conf.d/99-local.fish`,
      `~/.config/nushell/local.nu`. Then `git checkout` the rc file.

## Installing AeroSpace and Raycast

Both come from metapac, and both Macs get them. They are declared in
`metapac/.config/metapac/groups/macos.toml`, with Vorssaint. To install:

```sh
mise run metapac -- sync
```

AeroSpace comes from a third-party tap, `nikitabobko/tap`. It is listed in
`repos` in `macos.toml`, and metapac taps and trusts it itself, so there
is no separate step.

Raycast is an ordinary homebrew-cask package. It covers two Hyprland bindings
that have no macOS counterpart: the application launcher on `SUPER + r`, and the
clipboard history on `SUPER + y`. Bind both inside Raycast, not in
`.aerospace.toml`.

**`DefaultKeyBinding.dict`** is a Cocoa text-system keybinding table, applied to
every AppKit text field on the machine. It is the only way to get Emacs/readline
motions into native apps; nothing about it is per-app.

## `init.sh` is a one-shot record, not an installer to run blind

It is a flat list of `brew install` lines from the original machine setup. Read it
before running:

- It has a typo on the first line (`brew isntall --cask ghostty`), which will fail
  and — because the script has no `set -e` — be skipped silently.
- Several formulae in it are stale (`exa` is unmaintained; `eza` replaced it).
- It predates [`metapac`](../metapac), which is now the declarative source of
  truth for packages on both platforms. `macos.toml` there is the list to trust.

Treat `init.sh` as history. Add packages to `metapac/.config/metapac/groups/macos.toml`.

## AeroSpace mirrors the Hyprland keymap

`.aerospace.toml` is written against `hyprland/.config/hypr/lua/`. It is not the
upstream sample. Treat the Hyprland Lua files as the source of truth. If a
binding changes there, change it here too.

The config was written from the AeroSpace documentation, without a Mac. It first
loaded on one on 2026-11-28 (AeroSpace 0.21.3) with no errors or warnings from
`aerospace reload-config`. The bindings themselves are not yet exercised.

### `alt` stands in for `SUPER`, and `alt` is the Command key

Hyprland uses `SUPER`, the key beside the space bar. Read `alt` in
`.aerospace.toml` wherever the Hyprland config says `SUPER`.

**`alt` in this file is the Command key, not the Option key.** This Mac maps
Option to Command and Command to Option in System Settings. That swap happens
below the event tap AeroSpace reads, so AeroSpace sees the remapped modifier:

| The file says | The user presses |
|---|---|
| `alt` | the Command key |
| `cmd` | the Option key |

The keyboard firmware records the same direction. `macos.dtsi` in the
`zmk-config` repository confirms it by test: ZMK sends `LALT` and macOS sees
Command.

Verify the direction before you rely on it. If a test contradicts it, swap `alt`
and `cmd` through the whole file and change nothing else.

Hyprland uses `SUPER + ALT` for the "move a window to a workspace" row. A Mac
keyboard cannot send that pair, so those bindings use `alt-ctrl`.

### Modes replace submaps

The Hyprland keymap is modal. A leader key opens a submap, the next key acts
inside it, and `escape` leaves. AeroSpace binding modes work the same way.

| Hyprland submap | Leader | AeroSpace mode | Leader |
|---|---|---|---|
| `open-cmd` | `SUPER + o` | `open` | `alt-o` |
| `system-cmd` | `SUPER + s` | `system` | `alt-s` |
| `window-cmd` | `SUPER + w` | `window` | `alt-w` |
| `window-swap` | `s` inside `window-cmd` | `swap` | `s` inside `window` |
| `workspace-cmd` | `SUPER + d` | `workspace` | `alt-d` |
| `focus-cmd` | `SUPER + f` | `focus` | `alt-f` |
| `time-cmd` | `SUPER + t` | `time` | `alt-t` |
| `notif-cmd` | `SUPER + n` | *(dropped)* | — |
| `timer-cmd` | `SUPER + m` | *(dropped)* | — |

`notif-cmd` and `timer-cmd` are dropped. Every binding in both calls the
quickshell IPC, `qs ipc call`. quickshell is Wayland software and does not run on
macOS.

The inner keys of each mode are the same letters as the Hyprland submap.

Three surfaces share one mnemonic set: the Hyprland submaps, the keyboard leader
in `macos.dtsi`, and these modes. The letters are `w` for window, `f` for focus,
`d` for desktop, and `s` for system. Do not add a fourth spelling.

### What AeroSpace cannot reproduce

AeroSpace is a tiling window manager, not a compositor. The list below records
each Hyprland behavior that has no equivalent. The config repeats each item in a
comment beside the place it would have gone.

**Layouts.** Hyprland has `dwindle`, `master` and `scrolling`, and
`lua/layout-auto.lua` switches between them on monitor hotplug. AeroSpace has
`tiles` and `accordion` only. The cycle binding becomes `layout tiles accordion`,
on `alt-slash`. Every master-area command is lost: swap with master, roll the
stack, and the master orientation controls.

**Decoration.** AeroSpace has `[gaps]` and nothing else. The gap values match
`lua/windows.lua`. Everything in `lua/decorations.lua` is gone: `rounding = 15`,
border width and colors, blur, glow, shadow, per-window opacity, dimming, and the
screen shader.

**Window rules.** `lua/windowrules.lua` is 236 lines. AeroSpace
`[[on-window-detected]]` can float a window and send it to a workspace, and
nothing else. Size, position, opacity, blur and animation rules are dropped. The
Hyprland float list is not ported: a last rule with `if = 'true'` tiles every
window, dialogs included. Press `alt-w t` to float one window by hand.

**Mouse.** AeroSpace has no mouse bindings. `SUPER` plus drag to move, `SUPER +
SHIFT` plus drag to resize, and `SUPER` plus scroll to change workspace are all
lost.

**Free window movement.** Hyprland nudges a floating window by 10 pixels on
`ALT + h/j/k/l`, and centers one on `c`. AeroSpace places floating windows itself
and offers neither command.

**Window groups.** `SUPER + g` toggles a Hyprland group. AeroSpace has no groups.

**Linux binaries.** These bindings call software that does not exist on macOS:

| Hyprland binding | Reason it is dropped |
|---|---|
| `SUPER + Escape` | `wlogout` power menu. macOS has no scriptable equivalent. |
| `SUPER + slash` | Keymap cheatsheet overlay (quickshell). |
| `SUPER + r`, `SUPER + CTRL + RETURN` | Application launcher. Bind it inside Raycast. |
| `SUPER + y`, `open-cmd` `v` | Clipboard history. Bind it inside Raycast. |
| `SUPER + i`, `SUPER + SHIFT + N`, `SUPER + c` | Notification and clock drawers (quickshell). |
| `open-cmd` `e`, `u`, `i` | Emoji, glyph and icon pickers (rofi launcher). macOS has `ctrl-cmd-space`. |
| `system-cmd` `b` | Restart the status bar (waybar or quickshell). |
| `workspace-cmd` `w`, `t` | Wallpaper and theme choosers (wallust). |
| `XF86` media and brightness keys | macOS drives its own media row. |

These bindings have a macOS counterpart and are kept:

| Hyprland | macOS counterpart |
|---|---|
| `hyprctl reload` | `reload-config` |
| DPMS cycle, `loginctl lock-session` | `pmset displaysleepnow` |
| SpeedCrunch | Calculator |
| Mission Center | Activity Monitor |
| `focus class:...` | `open -a <application>` |
| `wl-copy` in `CopyDateTime.sh` | `pbcopy` |

### The keyboard leader depends on `ctrl-1` to `ctrl-5`

`macos.dtsi` in the `zmk-config` repository builds leader sequences in firmware.
Nine of them reach a desktop by sending `ctrl-1` to `ctrl-5`, `ctrl-left` or
`ctrl-right`:

| Sequence | Sends | Meaning |
|---|---|---|
| `f b` | `ctrl-1` | Focus the browser |
| `f t` | `ctrl-2` | Focus the terminal |
| `f i` | `ctrl-3` | Focus the IDE |
| `f n` | `ctrl-4` | Focus Notion |
| `f o` | `ctrl-5` | Focus Obsidian (workspace 9) |
| `d 1` to `d 5` | `ctrl-1` to `ctrl-5` | Go to a desktop by number (`d 5` goes to 9) |
| `d n` | `ctrl-right` | Next desktop (broken, see below) |
| `d p` | `ctrl-left` | Previous desktop (broken, see below) |

Those sequences were written for native macOS Spaces. AeroSpace wins over native
Spaces, so every `ctrl-N` sequence would stop working the moment AeroSpace takes
over.

`.aerospace.toml` therefore binds `ctrl-1` to `ctrl-5` to the matching AeroSpace
workspaces. **Do not remove those five bindings.** Removing one breaks the
keyboard.

`ctrl-left` and `ctrl-right` are not bound. AeroSpace takes a binding from every
app, and terminals and editors use ctrl+arrow to move by word. Workspace
next and previous are on `alt-ctrl-right` and `alt-ctrl-left` instead, so
`d n` and `d p` do nothing until `macos.dtsi` sends those. That change belongs in
the `zmk-config` repository.

macOS must not eat these shortcuts first. Read "Native Spaces do not exist"
below for the setting to clear.

The workspace order is fixed, and `[[on-window-detected]]` rules keep each
application on its own workspace:

| Workspace | Application |
|---|---|
| 1 | Browser |
| 2 | Terminal |
| 3 | IDE |
| 4 | Notion |
| 9 | Obsidian (`ctrl-5`) |

The `focus` mode uses the same five letters and switches to the same
workspaces, so `alt-f b` and the firmware sequence `f b` do the same thing.

AeroSpace workspaces keep their numbers rather than application names, so that
`alt-1` to `alt-0` still match `SUPER + 1` to `SUPER + 0` on Linux. The table
above is the meaning of each number.

Two firmware sequences still call native macOS window management, and both fight
AeroSpace:

| Sequence | Sends | Problem |
|---|---|---|
| `w f` | `ctrl-cmd-f` | Native fullscreen creates a native Space. |
| `w i` | `cmd-m` | Minimize hides the window from the tiling tree. |

Use `alt-w f` and `alt-w m` instead. Repointing the two firmware sequences is a
job for the `zmk-config` repository, which is a separate repository. Change
nothing in it from this package.

### Native Spaces do not exist

AeroSpace wins every conflict with native macOS Spaces. Treat native Spaces as if
they are not there. The AeroSpace guide states the same intent:

> The intended workflow of using AeroSpace workspaces is to only have one macOS
> Space [...] and don't interact with macOS Spaces anymore.

Do these once per machine. Without them, macOS handles the shortcut before
AeroSpace sees it, and the keyboard leader breaks.

1. Open Mission Control. Delete every desktop except one.
2. Open System Settings > Desktop & Dock > Mission Control.
3. Turn off "Displays have separate Spaces". The AeroSpace guide reports that
   macOS is more stable with it off.
4. Turn off "Automatically rearrange Spaces based on most recent use".
5. Open System Settings > Keyboard > Keyboard Shortcuts > Mission Control.
6. Clear every "Switch to Desktop N" shortcut.
7. Clear "Move left a space" and "Move right a space".

Two AeroSpace commands are deliberately unused for the same reason.
`macos-native-fullscreen` creates a native Space, and `macos-native-minimize`
hides a window from the tiling tree. The `window` mode uses `fullscreen` on `f`
and `fullscreen --no-outer-gaps` on `m` instead.

`automatically-unhide-macos-hidden-apps = true` is set for the same reason. It
keeps `cmd-h` from taking a window out of the tiling tree.

### Direction keys are `hjkl`

`hjkl` means left, down, up and right in every surface here: the `vi` layer in
`kmonad/.config/kmonad/`, the Hyprland focus bindings, and AeroSpace. Focus and
move both use those four letters, in that order. Never make the arrow keys the
primary binding.

### Workspaces

Workspaces 1 to 10 keep their numbers, so `alt-1` to `alt-0` match `SUPER + 1` to
`SUPER + 0`. Workspaces 11 to 13 stay on `alt-f1` to `alt-f3`. On Linux they are
pinned to the XREAL glasses. The glasses are not used with the MacBook, so the
three workspaces are present but unpinned. macOS needs the `fn` key for the
function row unless the keyboard preference is changed.

AeroSpace workspaces are numbered here, so the Hyprland names (`Main`, `CLI1`,
`RefLeft`, and the rest) are lost. Each monitor owns its own workspaces, and
window rules send each application to its workspace:

| Monitor (AeroSpace position) | Workspaces |
| --- | --- |
| main 32-inch (`main`) | 1 Brave (Meet, focused work), 2 Rex and Ghostty, 3 JetBrains IDE, 4 Notion, 5 utilities (System Settings, Activity Monitor, Calculator, Rippling, Mullvad) |
| left portrait (1) | 6 Brave (reference docs), 7 Ladybird |
| right portrait (4) | 8 Brave (work email), 9 Obsidian |
| tablet below the main screen (3) | 10 Slack |

Brave has a role on each monitor: Google Meet and focused work on 1, reference
documentation on 6, and work email on 8. AeroSpace sees every Brave window as one
application, so the rules read the window title: a mail title goes to 8,
Meet goes to 1, and any other window stays on 6 or 8 if it is already there. Otherwise
it goes to 1. The rules apply only when a window opens, so run
`aerospace-arrange` to place windows that are already open.

AeroSpace has one global default layout. `aerospace-ws-layout` holds the
per-workspace table, and `exec-on-workspace-change` applies it on every switch:
workspace 5 is accordion, 6 to 9 (portrait) are vertical tiles, and the rest are
horizontal tiles. A manual `alt-slash` toggle lasts until you leave the workspace.

`[workspace-to-monitor-force-assignment]` uses `main`, `secondary`, and monitor
position numbers (1 is the leftmost), never a monitor name or a panel serial,
because this repository is public. A pattern that matches no monitor pins
nothing, so the laptop screen alone still holds every workspace. With fewer
panels the position numbers shift. If you move a panel, run
`aerospace list-monitors` and change the numbers.

### Verify the window rules on the machine

`[[on-window-detected]]` matches on the application bundle identifier. The nine
identifiers in the file were not verified on a Mac. The IDE has no rule, because
its identifier differs per product. List the real ones with:

```sh
aerospace list-apps
```

## Also needed on a Mac

metapac reads its config from `~/Library/Application Support/metapac/`, not XDG,
and silently loads an **empty default** otherwise — every backend disabled, so
everything reads "clean". Bridge it once per machine:

```sh
ln -s ~/.config/metapac ~/"Library/Application Support/metapac"
```
