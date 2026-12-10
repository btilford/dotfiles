-- May this host talk to an AI endpoint, and which one? The single answer, shared.
--
-- A WORK MACHINE MUST NOT REACH THE HOMELAB GATEWAY. This is a hard
-- requirement, not a preference: that gateway, its models and its hostnames
-- must not be contacted from, or named on, the work laptop.
--
-- The gate tests the ENDPOINT, not the machine's identity. A profile check
-- answers "whose laptop is this", which is the wrong question — what matters is
-- where the buffer text goes. An endpoint on this host's loopback is safe
-- anywhere; a remote one is not, whatever the profile says. Keying on the
-- profile also made "work" mean "no AI at all", which blocks the supported
-- case: an inference server running on the work machine itself.
--
-- Three variables, in order of authority:
--
--   DOTFILES_AI=off   kill switch. Nothing loads, whatever else is set.
--   AI_GATEWAY        this host's OpenAI-compatible endpoint. Falls back to
--                     LITELLM_GATEWAY so the homelab keeps working unchanged.
--   DOTFILES_PROFILE  "personal" permits a remote gateway. Anything else, or
--                     unset, permits loopback only.
--
-- Absence of a gateway means OFF, never "try somewhere else". That rule is why
-- the inferred gate it replaced was harmful:
--
--   local litellm = vim.env.LITELLM_GATEWAY or "http://localhost:4000"
--
-- With the variable unset it disabled nothing — it loaded every adapter pointed
-- at localhost:4000, so the plugins appeared installed and failed only at the
-- moment of use, looking like a network fault rather than a machine that was
-- never meant to have them. Same rule as the empty ATUIN_* variables in the
-- repo CLAUDE.md.
--
-- IT LIVES IN ITS OWN MODULE because more than one plugin file depends on the
-- answer, and a second copy of the rule is a second chance to get it wrong.
-- plugins/ai.lua owns the adapters; plugins/blink.lua has to drop the minuet
-- completion source when the gate is closed. It did not: ai.lua loads minuet
-- with `cond`, so with the gate closed the plugin sits on disk unloaded while
-- blink still listed `minuet` in `sources.default` and kept a provider pointing
-- at `minuet.blink` —
--
--   ERROR Failed to run healthcheck for "blink.cmp" plugin. Exception:
--   .../provider/init.lua:39: module 'minuet.blink' not found
--
-- Found on glacial 2026-12-02. It surfaced there because nvim ran from an
-- environment with no AI_GATEWAY (the environment.d case), which is also how a
-- work laptop and a desktop-launched nvim see it. Both halves of blink's config
-- had to be gated: the healthcheck enumerates configured providers, so removing
-- the source from `default` alone still failed it.
--
-- Read the environment, never a cached file: `vim.env` is the environment of
-- whatever launched nvim, which is the thing the rule is about.
local M = {}

local gateway = vim.env.AI_GATEWAY or vim.env.LITELLM_GATEWAY

-- Loopback literals only. A hostname that merely resolves to 127.0.0.1 today is
-- not the same guarantee — DNS can move, and this decides whether work code
-- leaves the machine.
local function is_loopback(url)
  if not url then
    return false
  end
  -- Bracketed IPv6 first: "[^/:]+" would otherwise stop at the first colon of
  -- "[::1]" and return "[", which is truthy and short-circuits the `or`.
  local host = url:match("^https?://%[([^%]]+)%]") or url:match("^https?://([^/:]+)")
  return host == "127.0.0.1" or host == "localhost" or host == "::1"
end

local enabled
if vim.env.DOTFILES_AI == "off" or gateway == nil or gateway == "" then
  enabled = false
elseif (vim.env.DOTFILES_PROFILE or "work") == "personal" then
  enabled = true
else
  enabled = is_loopback(gateway)
end

-- Inline completion can also run against a FIM server on this host, separately
-- from AI_GATEWAY. The gateway carries chat (role/reasoning has no local
-- equivalent), so pointing AI_GATEWAY at a laptop's Ollama to get local
-- completion would break chat. AI_COMPLETION_ENDPOINT is the second endpoint.
--
-- It is LOOPBACK ONLY, on every profile. A remote value is ignored, not
-- honoured on "personal": its whole point is that completion keeps working with
-- no network, and the remote case is already AI_GATEWAY's job, with the profile
-- rule above. One variable, one rule, so a work machine cannot be talked into a
-- remote endpoint through this side door.
local completion_endpoint = vim.env.AI_COMPLETION_ENDPOINT
local local_completion = vim.env.DOTFILES_AI ~= "off" and is_loopback(completion_endpoint)

-- Named for the variable that supplies it, not for whatever happens to be
-- serving: LiteLLM on the homelab, Ollama on a laptop. Only read where
-- `enabled` is true, so a consumer never has to handle nil.
M.gateway = gateway
M.enabled = enabled
M.is_loopback = is_loopback

-- Only read where `local_completion` is true. minuet loads when EITHER backend
-- is available; plugins/ai.lua owns the choice between them (:AiCompletion).
M.completion_endpoint = completion_endpoint
M.local_completion = local_completion
M.completion_enabled = enabled or local_completion

return M
