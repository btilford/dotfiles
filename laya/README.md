# laya: router decision server (systemd on Linux, launchd on macOS)

Stow package. Run `stow --no-folding laya` from `~/dotfiles`.

| Path | Installs to |
|------|-------------|
| `.config/systemd/user/laya.service` | `~/.config/systemd/user/` (Linux) |
| `.local/bin/laya-router-serve` | `~/.local/bin/` (Linux, started by the unit) |
| `Library/LaunchAgents/com.dotfiles.laya.plist` | `~/Library/LaunchAgents/` (macOS) |

Each platform reports this package as PARTIAL in `mise run status`, because the other platform's files are not
linked. That is correct.

## Which machines run it

The package is stowed everywhere, but the service is started only where it is useful:

| Machine | Laya | Why |
|---------|------|-----|
| serving box | local unit, LAN bind (drop-in below) | LiteLLM proxies it for every other machine |
| work laptop | local unit, loopback | the AI gate allows loopback only, so the gateway route is not permitted |
| personal laptop | not started, use the gateway route | it is a shadow entry, and it costs about 2 GB of RAM |

For the gateway route, see `llama-swap/README.md` ("On any other machine").

The agent runs `vdb route serve`, which starts `laya-serve` for the vault-db router. The router uses Laya as a
shadow entry: it scores and logs each prompt but never decides the tier.

It follows the rules of the `ollama` package:

- It binds `127.0.0.1:8000` only. `laya-serve` defaults to `0.0.0.0` and has no authentication.
- `HF_HUB_OFFLINE=1` stops calls to the Hugging Face Hub at run time. The weights load from the local cache.
- Environment values live in the plist. Logs go to `~/.local/state/laya/server.log`.

## Install on Linux

Laya is a uv tool, not a distro package. The first run downloads the weights, so run it once without the
offline flag:

```sh
uv tool install "laya[serve]" --torch-backend cpu   # ~1 GB; the default CUDA torch wheel is ~5 GB
LAYA_HOST=127.0.0.1 laya-serve                      # stop it after /health reports "ok"
stow -R --no-folding -t ~ laya
ln -s ~/.config/systemd/user/laya.service ~/.config/systemd/user/default.target.wants/laya.service
systemctl --user daemon-reload && systemctl --user start laya.service
```

Do not use `systemctl enable` or `disable`. On a stowed unit, `disable` deletes the stow symlink (see
`ollama/README.md`).

Do not use `vdb route service --write` either. It writes `vdb-route-serve.service`, a second unit for the same
port. This package replaces it.

`laya-router-serve` uses the model store from `local.env` (`HF_HUB_CACHE`) when that directory exists. If it
does not exist, the script uses `~/.cache/huggingface`. Thus the first run above must use the same cache. If
`vdb` or `laya-serve` is not installed, the script exits 69 and the unit does not restart.

The unit runs in a sandbox: the file system is read-only except `~/.cache` and `~/.local/state`. It has no
`ProtectHome`, because the venv and the default cache are in `$HOME`.

### LAN bind (serving box only)

The unit binds `127.0.0.1`. `LAYA_HOST` alone cannot change that, because `local.env` reaches every user unit.
A LAN bind needs both values, in an untracked drop-in:

```ini
# ~/.config/systemd/user/laya.service.d/lan.conf
[Service]
Environment=LAYA_HOST=0.0.0.0
Environment=LAYA_ALLOW_PUBLIC=1
```

Then open `:8000` in the host firewall to the gateway host only. The gateway's pass-through route adds the
authentication.

## Install on macOS

The first run downloads the weights, so run it once without the offline flag:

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
systemctl --user status laya.service          # Linux
launchctl print gui/$UID/com.dotfiles.laya    # macOS
```
