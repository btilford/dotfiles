-- tde in Rex: the same keys .tmux.conf gives it, from the same source.
--
-- tmux sources `tde keys export tmux` at load; this reads `tde keys export rex`
-- the same way, so the binds follow the installed tde and ~/.config/tde, and
-- nothing generated is committed. The export only names actions (tde_portal,
-- tde_jump_a, ...) and leaves defining them to dotfiles: that is ACTIONS below.
--
-- tde wins every key it exports. That is the tmux.conf decision: tde's portal
-- took prefix C-s and its sessions view prefix S from sesh. keys.lua asks
-- M.owns() before each bind and skips the ones tde holds, so sesh stays on
-- those keys only where tde is not installed. Without that, keys.lua's sesh
-- binds and tde's landed on the same two keys and one silently replaced the
-- other.

local u = require("util")

local M = {}
local owned = {}

-- The portal's float size, as `tde portal --float` sizes it.
local FLOAT = { w = 0.8, h = 0.7 }

-- A key binding runs on the server, which has no pane environment. tde finds
-- the session, pane and client it acts on from these, as it would in a pane.
local function run(ctx, argv)
  local r = u.exec(argv, {
    env = { REX_SESSION = ctx.session_id, REX_BLOCK = ctx.block_id, REX_CLIENT = ctx.client_id },
    stdout = false,
    timeout = 10,
  })
  if r == nil or not r.ok then
    error(table.concat(argv, " ") .. " failed: " .. tostring(r and r.stderr or "no result"), 0)
  end
end

local function popup(ctx, argv)
  u.popup(ctx, argv, FLOAT)
end

-- tde by its full path: a popup's block runs its command with the server's bare
-- PATH, which has no ~/.cargo/bin, so a bare "tde" is not found there.
local TDE = u.which("tde") or "tde"

-- Action name -> what it does. A name from a newer tde with no entry here is
-- left unbound rather than bound to an action that does not exist.
local function action_for(name)
  if name == "tde_portal" then
    return popup, { TDE, "portal" }
  elseif name == "tde_attention" then
    return popup, { TDE, "portal", "--attention" }
  elseif name == "tde_dash" then
    return popup, { TDE, "dash" }
  elseif name == "tde_nav" then
    return run, { TDE, "nav", "--toggle" }
  elseif name == "tde_context" then
    return run, { TDE, "context", "--toggle" }
  elseif name == "tde_cmd" then
    return run, { TDE, "cmd", "--open" }
  end
  local upper = name:match("^tde_jump_upper_(%a)$")
  if upper then
    return run, { TDE, "jump", upper:upper() }
  end
  local letter = name:match("^tde_jump_(%a)$")
  if letter then
    return run, { TDE, "jump", letter }
  end
  local view = name:match("^tde_portal_([%w_-]+)$")
  if view then
    return popup, { TDE, "portal", "--view", view }
  end
  return nil
end

-- Rex names shifted punctuation by its unshifted key (keys.lua: `%` is
-- shift+5), and refuses the character itself: `tde keys export rex` prints
-- `ctrl+b>:`, which rex rejects as `unknown key ":"`. US layout.
local SHIFTED = {
  ["~"] = "`",
  ["!"] = "1",
  ["@"] = "2",
  ["#"] = "3",
  ["$"] = "4",
  ["%"] = "5",
  ["^"] = "6",
  ["&"] = "7",
  ["*"] = "8",
  ["("] = "9",
  [")"] = "0",
  ["_"] = "-",
  ["+"] = "=",
  ["{"] = "[",
  ["}"] = "]",
  ["|"] = "\\",
  [":"] = ";",
  ['"'] = "'",
  ["<"] = ",",
  [">"] = ".",
  ["?"] = "/",
}

local function rex_seq(seq)
  local keys = {}
  -- `>` separates keys, so a literal `>` cannot appear in a sequence anyway.
  for key in seq:gmatch("[^>]+") do
    local mods, last = key:match("^(.-)([^+]+)$")
    if last and #last == 1 and SHIFTED[last] then
      key = mods .. "shift+" .. SHIFTED[last]
    end
    table.insert(keys, key)
  end
  return table.concat(keys, ">")
end

-- Read the export, define each action it names, and bind its keys.
function M.setup()
  if not u.has("tde") then
    return
  end
  local r = u.exec({ "tde", "keys", "export", "rex" }, { stderr = false, timeout = 5 })
  if r == nil or not r.ok then
    return
  end
  local defined = {}
  for seq, name in r.stdout:gmatch('rex%.bind%("([^"]+)",%s*"([^"]+)"%)') do
    local fn, argv = action_for(name)
    if fn then
      if not defined[name] then
        rex.action({
          name = name,
          title = "tde: " .. table.concat(argv, " ", 2),
          category = "tde",
          run = function(ctx)
            fn(ctx, argv)
          end,
        })
        defined[name] = true
      end
      -- One key rex refuses must not fail the whole config (and every other bind).
      seq = rex_seq(seq)
      if pcall(rex.bind, seq, name) then
        owned[seq] = true
      end
    end
  end
end

-- True when tde bound this key sequence, so keys.lua leaves it alone.
function M.owns(seq)
  return owned[seq] == true
end

return M
