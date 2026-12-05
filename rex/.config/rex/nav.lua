-- Seamless nvim <-> rex pane navigation: the tmux.nvim contract, rebuilt.
--
-- rex side (here): C-hjkl in a vim pane is forwarded to vim; anywhere else it
-- moves rex focus. nvim side (nvim/.../plugins/tmux.lua): C-hjkl moves between
-- vim windows and, at the edge, runs `rex focus <dir>`. So a split is a split,
-- whichever program owns it.
--
-- M-hjkl follows the tmux.nvim tmux plugin too: resize the rex pane, except in
-- vim, which gets the key.
--
-- Actions, not function bindings: rex.client.queue (needed to forward a key or
-- resize through the client) is only allowed inside an action. It also makes
-- them testable: `rex do smart_focus direction=left`.

local u = require("util")

local LETTER = { left = "h", down = "j", up = "k", right = "l" }

rex.action({
  name = "smart_focus",
  title = "Focus Pane (vim-aware)",
  category = "Pane",
  args = { direction = "string" },
  run = function(ctx, args)
    local d = args.direction
    if not LETTER[d] then
      error("direction must be left, down, up or right", 0)
    end
    if u.is_vim(ctx.block_id) then
      rex.client.queue("pane.send_key", { key = "ctrl+" .. LETTER[d] })
      return
    end
    -- no wrap: matches @tmux-nvim-navigation-cycle false
    local _, err = rex.session.focus_direction({ direction = d, wrap = false })
    if err ~= nil then
      error(err, 0)
    end
  end,
})

rex.action({
  name = "smart_resize",
  title = "Resize Pane (vim-aware)",
  category = "Pane",
  args = { direction = "string" },
  repeats = true,
  run = function(ctx, args)
    local d = args.direction
    if not LETTER[d] then
      error("direction must be left, down, up or right", 0)
    end
    if u.is_vim(ctx.block_id) then
      rex.client.queue("pane.send_key", { key = "alt+" .. LETTER[d] })
      return
    end
    rex.client.queue("pane.resize", { direction = d, amount = 1 })
  end,
})

for d, k in pairs(LETTER) do
  rex.bind("ctrl+" .. k, "smart_focus", { direction = d })
  rex.bind("alt+" .. k, "smart_resize", { direction = d })
end

-- Recent panes, as alt-tab does windows: `back` goes to the pane used before
-- this one, across windows, and with scope `all` across sessions too (scope
-- `session` stays in this one); presses within WALK seconds of each other (Tab
-- again after the prefix, which repeats) keep stepping further back, and
-- `forward` retraces the walk. After a pause a press starts a new walk from
-- where focus is, so two presses apart toggle between the last two panes.
--
-- Built on the server's own focus history (focus_history.reverse, whose cursor
-- keeps stepping back). It skips tde's own blocks, labelled `tde · nav`, `tde ·
-- context` and so on, and panes the walk has already shown. A step into another
-- session moves focus there without the app following, so the app is told to
-- select that session.

local WALK = 2 -- seconds between presses that still continue a walk

local walk = { blocks = {}, sessions = {}, at = 0, cursor = nil, time = 0, scope = nil }

-- Whether a block is one of tde's own panes, by its label. A block in another
-- session is asked of the CLI: a config's calls reach only the session it runs in.
local function chrome(ctx, session_id, block_id)
  local label
  if session_id == nil or session_id == ctx.session_id then
    local r = rex.session.describe_block({ block_id = block_id })
    label = r and r.block and r.block.label
  else
    local r = u.exec({
      "rex",
      "api",
      "call",
      "-s",
      session_id,
      "session.describe_block",
      rex.json.encode({ block_id = block_id }),
    }, { stderr = false, timeout = 5 })
    local ok, v = pcall(rex.json.decode, r and r.ok and r.stdout or "")
    label = ok and v and v.block and v.block.label
  end
  label = label or ""
  -- tde labels every pane it opens `tde · <surface>`: nav, context, the `:`
  -- line, the preview float. A nav run by hand in a shell has no label and is
  -- the user's pane.
  return label == "tde" or label:find("^tde · ") ~= nil
end

-- Show block `i` of the walk: its session in the app, then the block.
local function show(ctx, i)
  local session, block = walk.sessions[i], walk.blocks[i]
  if session and session ~= ctx.session_id then
    rex.client.queue("session.select", { session_id = session })
  end
  rex.call("session.focus_block", { session_id = session or ctx.session_id, block_id = block })
end

rex.action({
  name = "focus_recent",
  title = "Focus Recent Pane",
  category = "Pane",
  -- scope: `all` walks every session's panes, `session` only this session's.
  args = { direction = "string", scope = "string" },
  -- After the prefix, Tab and shift+Tab repeat without it (tmux's bind -r), so
  -- C-b Tab Tab Tab walks three panes back.
  repeats = true,
  run = function(ctx, args)
    if args.scope ~= "all" and args.scope ~= "session" then
      error("scope must be all or session", 0)
    end
    local now = os.time()
    -- Another scope's walk (the other key's) is not this one's to continue.
    local fresh = now - walk.time > WALK or walk.scope ~= args.scope
    walk.time = now
    if args.direction == "forward" then
      if not fresh and walk.at > 1 then
        walk.at = walk.at - 1
        show(ctx, walk.at)
      end
      return
    end
    if args.direction ~= "back" then
      error("direction must be back or forward", 0)
    end
    if fresh then
      walk = {
        blocks = { ctx.block_id },
        sessions = { ctx.session_id },
        at = 1,
        cursor = nil,
        time = now,
        scope = args.scope,
      }
    end
    -- Back again after `forward`: the walk already has the pane.
    if walk.at < #walk.blocks then
      walk.at = walk.at + 1
      show(ctx, walk.at)
      return
    end
    local seen = {}
    for _, b in ipairs(walk.blocks) do
      seen[b] = true
    end
    -- Each step moves focus; one that lands on tde's pane or a pane already
    -- shown is stepped past. Bounded, so a long history cannot hold the key.
    for _ = 1, 50 do
      local r = rex.call("focus_history.reverse", {
        cursor = walk.cursor,
        session_id = args.scope == "session" and ctx.session_id or nil,
      })
      if not (r and r.reversed) then
        break
      end
      walk.cursor = r.cursor
      if not seen[r.block_id] and not chrome(ctx, r.session_id, r.block_id) then
        walk.blocks[#walk.blocks + 1] = r.block_id
        walk.sessions[#walk.sessions + 1] = r.session_id
        walk.at = #walk.blocks
        show(ctx, walk.at)
        return
      end
    end
    -- Nothing further back: stay on the pane the walk is at.
    show(ctx, walk.at)
  end,
})

-- No prefix, across every session (keys.lua's C-b Tab stays in this one): hold
-- Alt and tap ; to walk back, shift+; forward. Not alt-tab:
-- AeroSpace takes alt-tab and alt-shift-tab for workspaces before Rex sees
-- them, and C-Tab is the app's own tab switcher. alt+; is free in AeroSpace,
-- nvim and zsh's line editing. keys.lua also binds C-b Tab.
rex.bind("alt+;", "focus_recent", { direction = "back", scope = "all" })
rex.bind("alt+shift+;", "focus_recent", { direction = "forward", scope = "all" })
