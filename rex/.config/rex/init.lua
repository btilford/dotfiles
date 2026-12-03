-- Rex config, modelled on ~/.tmux.conf.
--
-- Rex reads this file on the SERVER. On Linux rex is server-only (the beta has
-- no Linux client), so the keys below take effect in whichever client attaches:
-- Rex for Mac today. The same file serves the Mac's own local server.
--
-- After editing: `rex config check`, then `rex config reload` on the server box.
--
--   util.lua   shared helpers (vim detection, cwd lookup, floating popups)
--   nav.lua    C-hjkl / M-hjkl, vim-aware (the tmux.nvim contract)
--   popups.lua sesh picker, edit-output, tuicr, gh dash, clipborg, scratch
--   keys.lua   the C-b prefix table
--   tde.lua    tde's binds, from `tde keys export rex`; they win over keys.lua
--   hosts.private.lua  rex.host{} declarations, from private-dotfiles (optional)

require("nav")
require("popups")
require("keys")

local cfg = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/rex/"

local function load_optional(name)
  local f = io.open(cfg .. name, "r")
  if f then
    f:close()
    dofile(cfg .. name)
  end
end

-- Hosts: rex.host{} declarations, owned by the PRIVATE dotfiles repo (rex
-- package), because labels, users and addresses are private infrastructure.
-- Absent on a machine without private-dotfiles; Rex then lists only the hosts
-- added with `rex hosts add`. A declared host whose label a stored host already
-- uses is left out, so `rex hosts remove` the stored copy after declaring it.
load_optional("hosts.private.lua")

-- Machine-local overrides: untracked, loads last so it wins.
-- (`*.local.lua` is a reserved name, see the repo CLAUDE.md.)
load_optional("init.local.lua")
