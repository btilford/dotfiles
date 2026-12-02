local o = vim.o

-- WSL: talk to the Windows clipboard directly, because the X/Wayland route is
-- conditional on a display that is often not there.
--
-- Provider autodetect finds xsel, since WSLg ships an X server, and that works
-- in a shell launched from the GUI. It fails the moment $DISPLAY is absent:
--
--   clipboard: No provider. Try ":checkhealth" or ":h clipboard".
--
-- on every `"+` access. Reproduced on glacial 2026-12-01 with one nvim build —
-- DISPLAY set, xsel works; DISPLAY unset, that error — and "unset" is the normal
-- state in a tmux server started before WSLg, a plain `ssh` into WSL (how
-- dotfiles-sync arrives), and any systemd user unit. `:checkhealth` reports the
-- provider as OK either way, because it is only asked whether a binary exists.
--
-- clip.exe and powershell.exe need no display at all: they are Windows binaries
-- reached over the interop PATH, so this works in every one of those contexts.
--
-- win32yank.exe is preferred when present, purely on cost: measured here,
-- clip.exe copies in 42ms while a PowerShell paste is 285ms, and `unnamedplus`
-- below means every yank pays the copy. It is winget's `equalsraf.win32yank`,
-- so it belongs in the Windows package list — nothing apt can install puts it on
-- WSL's PATH.
--
-- cache_enabled = 0 is a correctness choice, measured rather than copied from a
-- recipe. With it at 1, a register read after nvim's own copy returns nvim's
-- value even when the Windows clipboard has changed underneath (verified: it
-- answered "from-nvim" where the real clipboard held "changed-in-windows"). At 0
-- both cases read the real clipboard, and the price is one process per paste.
--
-- UTF-8 survives the clip.exe/Get-Clipboard round trip on Windows 11 — verified
-- with "héllo → ü ✓" — and the CR strip below is what keeps every pasted line
-- from ending in ^M, since Get-Clipboard emits CRLF.
if vim.fn.has("wsl") == 1 then
  if vim.fn.executable("win32yank.exe") == 1 then
    local copy = { "win32yank.exe", "-i", "--crlf" }
    local paste = { "win32yank.exe", "-o", "--lf" }
    vim.g.clipboard = {
      name = "win32yank",
      copy = { ["+"] = copy, ["*"] = copy },
      paste = { ["+"] = paste, ["*"] = paste },
      cache_enabled = 0,
    }
  elseif vim.fn.executable("clip.exe") == 1 and vim.fn.executable("powershell.exe") == 1 then
    local paste = {
      "powershell.exe",
      "-NoProfile",
      "-NoLogo",
      "-Command",
      [[[Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))]],
    }
    vim.g.clipboard = {
      name = "wsl-interop",
      copy = { ["+"] = { "clip.exe" }, ["*"] = { "clip.exe" } },
      paste = { ["+"] = paste, ["*"] = paste },
      cache_enabled = 0,
    }
  end
end

-- Sync clipboard between OS and Neovim.
--  Schedule the setting after `UiEnter` because it can increase startup-time.
--  Remove this option if you want your OS clipboard to remain independent.
--  See `:help 'clipboard'`
vim.schedule(function()
  vim.o.clipboard = "unnamedplus"
end) -- Enable break indent
vim.o.breakindent = true

-- Save undo history
vim.o.undofile = true

-- Case-insensitive searching UNLESS \C or one or more capital letters in the search term
vim.o.ignorecase = true
vim.o.smartcase = true
vim.o.hlsearch = true
vim.o.incsearch = true

-- Keep signcolumn on by default
vim.o.signcolumn = "yes"

-- Decrease update time
vim.o.updatetime = 200

-- Decrease mapped sequence wait time
vim.o.timeoutlen = 300

-- Configure how new splits should be opened
vim.o.splitright = true
vim.o.splitbelow = true

o.cursorlineopt = "both" -- to enable cursorline!

vim.opt.conceallevel = 1
-- vim.wo.number relativenumber = true
vim.opt.numberwidth = 3
vim.opt.signcolumn = "yes:1"
-- vim.opt.statuscolumn = "%1%s"
-- Make line numbers default
vim.o.number = true
-- You can also add relative line numbers, to help with jumping.
--  Experiment for yourself to see if you like it!
vim.o.relativenumber = true

-- Enable mouse mode, can be useful for resizing splits for example!
vim.o.mouse = "a"

-- Don't show the mode, since it's already in the status line
vim.o.showmode = false
vim.o.tabstop = 4
vim.o.softtabstop = 4
vim.o.shiftwidth = 4
vim.o.expandtab = true
vim.o.autoindent = true
vim.o.smarttab = true
vim.o.smartcase = true
vim.o.smartindent = true
-- vim.o.sessionoptions = {
-- 	"buffers",
-- 	"tabpages",
-- 	"globals",
-- }
-- Sets how neovim will display certain whitespace characters in the editor.
--  See `:help 'list'`
--  and `:help 'listchars'`
--
--  Notice listchars is set using `vim.opt` instead of `vim.o`.
--  It is very similar to `vim.o` but offers an interface for conveniently interacting with tables.
--   See `:help lua-options`
--   and `:help lua-options-guide`
vim.o.list = true
vim.opt.listchars = { tab = "» ", trail = "·", nbsp = "␣" }

-- Preview substitutions live, as you type!
vim.o.inccommand = "split"

-- Show which line your cursor is on
vim.o.cursorline = true

-- Minimal number of screen lines to keep above and below the cursor.
vim.o.scrolloff = 10
vim.o.sidescrolloff = 8

-- if performing an operation that would fail due to unsaved changes in the buffer (like `:q`),
-- instead raise a dialog asking if you wish to save the current file(s)
-- See `:help 'confirm'`
vim.o.confirm = true
