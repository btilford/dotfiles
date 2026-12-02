# laya: router decision server (launchd on macOS)

Stow package. Run `stow --no-folding laya` from `~/dotfiles`.

| Path | Installs to |
|------|-------------|
| `Library/LaunchAgents/com.dotfiles.laya.plist` | `~/Library/LaunchAgents/` (macOS) |

The agent runs `vdb route serve`, which starts `laya-serve` for the vault-db router. The router uses Laya as a
shadow entry: it scores and logs each prompt but never decides the tier.

It follows the rules of the `ollama` package:

- It binds `127.0.0.1:8000` only. `laya-serve` defaults to `0.0.0.0` and has no authentication.
- `HF_HUB_OFFLINE=1` stops calls to the Hugging Face Hub at run time. The weights load from the local cache.
- Environment values live in the plist. Logs go to `~/.local/state/laya/server.log`.

## Install

Laya is a uv tool, not a Homebrew package. The first run downloads the weights, so run it once without the
offline flag:

```sh
uv tool install "laya[serve]"
HF_HOME="$HOME/.cache/huggingface" LAYA_HOST=127.0.0.1 laya-serve   # stop it after /health reports "ok"
stow -R --no-folding -t ~ laya
launchctl bootstrap gui/$UID ~/Library/LaunchAgents/com.dotfiles.laya.plist
```

The plist resets `HF_HOME` to `~/.cache/huggingface`, because `local.env` points it at the Linux model store
(`/srv/models/hf`). That path does not exist on macOS.

## Check

```sh
curl -s http://127.0.0.1:8000/health
vdb route status
launchctl print gui/$UID/com.dotfiles.laya
```
