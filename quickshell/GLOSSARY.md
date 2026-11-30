# Quickshell shell

The desktop shell (bar, launcher, overlays) that quickshell runs on top of Hyprland. These terms
name what the user sees and acts on in it, so that a key, a tab and a setting mean one thing.

## Launcher

**Launcher**:
The search-and-act overlay: one query field over a list of rows, organized in tabs.
_Avoid_: rofi, picker (the Window picker is a separate overlay)

**Tab**:
One kind of thing the launcher searches, such as apps, windows, files, clipboard or threads.
_Avoid_: mode (in user-facing text)

**Prefix**:
A character typed at the start of the query that switches to a tab, such as `@` for windows.
_Avoid_: chord, sigil

**Row**:
One result in the launcher list, with a primary action on Enter.
_Avoid_: item, entry

**Run row**:
A row that runs a shell command: one from history, a binary on PATH, or the typed text.
_Avoid_: command row

**Shell history**:
Every command run in any shell, on any synced machine, as atuin records it.
_Avoid_: atuin history, command history

**History scope**:
Which part of the shell history the run tab shows: all hosts, this host, or this folder.
_Avoid_: filter mode, filter

**Selection history**:
The launcher's own record of what was picked from it, which ranks rows.
_Avoid_: launcher history (ambiguous with shell history)

## Coding agents

**Thread**:
One captured conversation with one coding agent, as atuin records it.
_Avoid_: session, agent session (the vault uses that for dispatched-agent ledger notes), chat

**Harness**:
The coding-agent program a thread was held in, such as claude-code, opencode, pi or hermes.
_Avoid_: agent, client, tool

**Resume**:
To continue a thread in its own harness, from where it stopped.
_Avoid_: reopen, restore

**Fork**:
To start a new thread from a copy of an existing thread's history, leaving the original as it is.
_Avoid_: clone, branch

## Terminals

**Terminal target**:
Where a launcher action that needs a terminal opens it: ghostty, tmux or rex.
_Avoid_: terminal, emulator

**Ghostty target**:
A new Ghostty window. The fallback when the chosen terminal target cannot be used.

**Tmux target**:
A new window in a tmux session, shown through a Ghostty window attached to that session.

**Rex target**:
A new block on the local Rex server. Usable only while a Rex client is attached, since this
machine runs the Rex server only; it becomes usable without change once a Linux client exists.

## Ask

**Ask**:
A question to a language model from the launcher, sent on Enter, whose answer shows in place of the rows.
_Avoid_: AI, chat, atuin AI (a different, terminal-only feature)
