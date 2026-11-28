# llama-swap — multi-model LLM serving layer

Stow package. `stow --no-folding llama-swap` from `~/dotfiles`.

| Path | Installs to |
|------|-------------|
| `.config/llama-swap/config.yaml` | `~/.config/llama-swap/config.yaml` |
| `.config/systemd/user/llama-swap.service` | `~/.config/systemd/user/llama-swap.service` |

## Why it replaced Lemonade

Lemonade serves exactly one LLM at a time (`max_models.llm = 1`), so the
completion model and the assistant model evict each other on every alternating
request — which makes inline completion unusable. llama-swap keeps a **group** of
models resident together and swaps only the ones it must.

## Why every model command is a `podman run`

Building llama.cpp for gfx1151 (Strix Halo) is fiddly enough that the
`kyuz0/amd-strix-halo-toolboxes` images exist specifically to get it right, and
they are rebuilt against llama.cpp master. A container shares the host kernel, so
the kernel-level concerns (amdgpu, ROCm's kernel driver, GTT sizing via
`amdgpu.gttsize`, amdxdna) stay host-side and already are in place here —
everything the toolbox provides is userspace.

**Use a live tag.** `rocm-7.2.1` looks reasonable and is abandoned: re-pulling it
yielded llama.cpp b8940 while upstream was at b10235, and Qwen3.6-35B-MTP failed
to load with `missing tensor 'blk.40.ssm_conv1d.weight'` purely because of that
age. The maintained tags (`rocm-7.14`, `rocm-6.4.4`, `therock-nightly`,
`vulkan-radv`, `vulkan-amdvlk`) rebuild several times a day.

The commands are written out per model rather than shared through a macro. That
repetition is deliberate — macro support varies between llama-swap releases, and a
config that fails to parse takes **every** model down at once.

## Enabling the unit

Never `systemctl --user enable` a stowed unit — `disable`/`reenable` deletes the
symlink, i.e. the file. Link `.wants` by hand:

```sh
ln -s ~/.config/systemd/user/llama-swap.service \
      ~/.config/systemd/user/default.target.wants/llama-swap.service
systemctl --user daemon-reload
```

If it cannot see files under `$HOME`, check `systemctl --user cat llama-swap` for
`ProtectHome=` before debugging permissions — that sandboxing returns EACCES
regardless of ownership, and it has bitten this setup before.

## Laya router (`vdb route`) on the serving box

vault-db's prompt router asks a `/v1/systemone` server which model tier (1-3) a
prompt needs. Laya is that server. It runs on the same box as llama-swap, and
other machines reach it through the LiteLLM gateway, not directly.

### On the serving box

```sh
uv tool install "laya[serve]" --torch-backend cpu   # ~1 GB; the default CUDA torch wheel is ~5 GB and unused on AMD
vdb route service --write --yes                     # generates vdb-route-serve.service (loopback only)
systemctl --user daemon-reload && systemctl --user enable --now vdb-route-serve.service
vdb route setup --yes --laya chain                  # writes router.servers.laya + a systemone chain entry
```

`vdb route service` refuses to emit a non-loopback bind, because laya-serve has
**no auth**. To let the gateway proxy it, add a drop-in rather than editing the
generated unit (a regenerate would overwrite the edit):

```ini
# ~/.config/systemd/user/vdb-route-serve.service.d/lan.conf
[Service]
Environment=LAYA_HOST=0.0.0.0
ExecStart=
ExecStart=%h/.local/bin/vdb route serve --host 0.0.0.0 --allow-public --laya-bin %h/.local/bin/laya-serve
```

Then open `:8000` in the host firewall **to the gateway host only**, never the
subnet. The gateway's pass-through route is what adds authentication.

### On any other machine

No local install. Point the router at the gateway's pass-through route in that
machine's override file (`~/.config/vdb/vaults/<context>.yaml`, never synced):

```yaml
router:
  servers:
    laya:
      url: https://<litellm-gateway>/laya/v1/systemone   # $LITELLM_GATEWAY + /laya/v1/systemone
      key_env: LITELLM_KEY_VDB_ROUTE                     # NAME of the env var, never the key
  chain:
  - backend: systemone
    server: laya
    model: english
    timeout: 5
```

`key_env` names a LiteLLM virtual key that `dotfiles-secrets` puts in the session
environment. The key itself is never written to a file. Check it with
`vdb route status` (the chain entry should show `up`), then
`vdb route decide --no-log "fix a typo"`.

Zero-shot Laya rates nearly every prompt tier 2. Leave `router.mode: train` on so
attended decisions get labelled, and judge it with `vdb route stats` / `vdb route eval`.
