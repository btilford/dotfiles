# tde

Shared config for tde, the terminal development
environment. Its shell hooks are in the `zsh` and `fish` packages, its Rex keys in
`rex/.config/rex/tde.lua`.

```sh
stow --no-folding -t ~ tde
tde config check
```

## Layers

tde reads `~/.config/tde/config.yaml`, then `~/.config/tde/config.d/*.yaml` in name
order. A later file wins key by key; `tickets.sources` merges by each source's
`name`.

| File | Owner | Holds |
| --- | --- | --- |
| `config.yaml` | tde (`tde setup`, `tde config init`) | the documented defaults; not stowed, since tde writes it |
| `config.d/10-dotfiles.yaml` | this package | settings every machine shares |
| `config.d/90-local.yaml` | the machine, no repo | what only that machine has: a work ticket source, its `id_patterns` |

`90-local.yaml` lives only on the machine that needs it. A source there is tried
nowhere else, and its URL or project never reaches a repo. Keep credentials out of
it: run the source through the secrets wrapper (`command: secrets-run`, the real
script in `args`) or let the script read them itself.

`--no-folding` matters here: it keeps `config.d/` a real directory, so a local
file put there stays on the machine instead of landing in this repo.

`tde config show` names the file each value came from.

## Agent hooks

tde knows a pane runs an agent, and whether it waits on you, only from that agent's
status hooks. They live in each agent's own config and are written by the tde on this
machine, so they are generated, not stowed. Once per machine, and after installing an
agent:

```sh
mise run setup:agents             # tde setup <agent> for each agent installed here
mise run setup:agents -- --status # what is installed, changing nothing
```
