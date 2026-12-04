local M = {}

M.TERM = "com.superlogical.terminal"
M.SHELL = "com.superlogical.terminal.shell"

-- Same set tmux.nvim's is_vim regex matches: (view|n?vim?x?)(diff)?
local VIM = {
  view = true,
  vi = true,
  vim = true,
  vimx = true,
  nvim = true,
  nvimx = true,
  vimdiff = true,
  nvimdiff = true,
  viewdiff = true,
}

-- True when the block's foreground process is a vim. Any lookup failure
-- answers false, so the key falls back to moving rex focus rather than
-- vanishing into a terminal that is not listening for it.
function M.is_vim(block_id)
  if not block_id then
    return false
  end
  local r = rex.block.call(M.TERM, "process", { block_id = block_id })
  local name = r and r.foreground and r.foreground.name
  return name ~= nil and VIM[name] == true
end

-- The server runs with launchd's or systemd's bare PATH. Read the login shell's
-- PATH once, so rex.exec finds the tools a terminal would.
local function login_path()
  local shell = os.getenv("SHELL") or "sh"
  local r = rex.exec({ shell, "-l", "-c", "printenv PATH" }, { stderr = false, timeout = 5 })
  local path = r and r.ok and r.stdout:match("([^\n]+)\n*$") or os.getenv("PATH") or ""
  -- A login shell is not an interactive one: ~/.cargo/bin is added only by the
  -- interactive zshrc (50-custom), so tde, tuicr and clipborg were missing here
  -- and every u.has() guard on them left its keys unbound. `-i` would run the
  -- whole interactive startup (lig, atuin) on each config load, so append the
  -- per-user bin dirs instead, after the system ones.
  local function append(dir)
    if not (":" .. path .. ":"):find(":" .. dir .. ":", 1, true) then
      path = path .. ":" .. dir
    end
  end
  local home = os.getenv("HOME")
  if home then
    for _, dir in ipairs({ "/.cargo/bin", "/.local/bin", "/.local/share/mise/shims" }) do
      append(home .. dir)
    end
  end
  -- rex itself: Rex puts its CLI on PATH only inside its terminals
  -- ($REX_BIN_DIR), so a binding that runs tde (which runs rex) found no rex:
  -- "tde nav --toggle failed: running rex: No such file or directory". On
  -- macOS the CLI lives in the app bundle and beside the server; each is added
  -- only where it exists.
  local function has_rex(dir)
    local f = io and io.open(dir .. "/rex", "r")
    if f then
      f:close()
      return true
    end
    return false
  end
  local rex_dirs = { "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS" }
  if home then
    table.insert(
      rex_dirs,
      home
        .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
    )
  end
  for _, dir in ipairs(rex_dirs) do
    if has_rex(dir) then
      append(dir)
    end
  end
  return path
end
local PATH = login_path()

-- rex.exec with the login shell's PATH.
function M.exec(argv, opts)
  opts = opts or {}
  opts.env = opts.env or {}
  opts.env.PATH = opts.env.PATH or PATH
  return rex.exec(argv, opts)
end

-- bin's full path on the login PATH, or nil. A block started with a command (a
-- popup) runs it with the server's bare PATH, so a command there needs this.
function M.which(bin)
  local r = M.exec({ "sh", "-c", 'command -v "$1"', "sh", bin }, { stderr = false })
  return r ~= nil and r.ok and r.stdout:match("^(/[^\n]+)") or nil
end

-- True when bin is on the login PATH: the tmux.conf `if-shell 'command -v'` guard.
function M.has(bin)
  local r = M.exec({ "sh", "-c", 'command -v "$1"', "sh", bin }, { stdout = false, stderr = false })
  return r ~= nil and r.ok
end

-- The directory the terminal last reported (OSC 7), as a plain path.
-- Programs that send no OSC 7 fall back to the foreground process's cwd.
function M.cwd(block_id)
  if not block_id then
    return nil
  end
  local r = rex.block.call(M.TERM, "pwd", { block_id = block_id })
  local uri = r and r.pwd
  if not uri then
    local p = rex.block.call(M.TERM, "process", { block_id = block_id })
    local fg = p and (p.foreground or p.child)
    return fg and fg.cwd
  end
  local path = uri:match("^file://[^/]*(/.*)$") or uri
  return (path:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

-- A centred floating layer running argv: rex's display-popup -E.
-- The terminal closes when the program exits, so quit = dismiss.
function M.popup(ctx, argv, opts)
  opts = opts or {}
  local w, h = opts.w or 0.9, opts.h or 0.85
  local cwd = opts.cwd
  if cwd == nil and opts.follow_cwd ~= false then
    cwd = M.cwd(ctx.block_id)
  end
  local r, err = rex.session.new_layer({
    bounds = { (1 - w) / 2, (1 - h) / 2, w, h },
    focus = true,
    layout = rex.layout.block({
      flavor = M.SHELL,
      options = { command = argv, cwd = cwd },
    }),
  })
  if err ~= nil then
    error(err, 0)
  end
  return r
end

return M
