-- The side of a session that runs inside its nvim server: tabs of shells, the
-- bar, the float, the picker, and what the mux command and plugins ask of a
-- running session over RPC. Loaded by plugin/mux.lua in sessions only.
local M = {}

if not vim.g.mux_session then return M end

local cli = require("mux.cli")

-- Shells fill their window: no gutter, no cursorline.
local function terminal_look(win)
  vim.wo[win].number = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = false
  -- With the global nowrap, a line wider than the window lets the view scroll sideways.
  -- [0] is :setlocal, so a file opened later in this window keeps nowrap.
  vim.wo[win][0].wrap = true
end

local function open_shell()
  vim.cmd.terminal()
  vim.bo.buflisted = false
end

local function set_highlights()
  local fill = vim.api.nvim_get_hl(0, { name = "StatusLine", link = false })
  local dim = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  vim.api.nvim_set_hl(0, "MuxFill", { fg = fill.fg, bg = fill.bg })
  vim.api.nvim_set_hl(0, "MuxTab", { fg = dim.fg, bg = fill.bg })
  vim.api.nvim_set_hl(0, "MuxTabSel", { fg = fill.fg, bg = fill.bg, bold = true })
end

-- Session on the left, tabs centered, clock on the right.
-- The tabs are padded by hand so they stay centered in the window even though
-- the left and right text differ in width; %= then pushes the clock to the edge.
function M.statusline()
  local left = " \u{e795} " .. (vim.g.session_name or "") -- terminal icon
  local right = os.date("%I:%M %p") .. " 󰥔 "
  local sep = " • "

  local names = {}
  local current = vim.api.nvim_get_current_tabpage()
  local tabs, tabs_width = {}, 0
  for i, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local ok, name = pcall(vim.api.nvim_tabpage_get_var, tab, "name")
    name = ok and name or tostring(i)
    table.insert(names, name)
    tabs_width = tabs_width + vim.fn.strdisplaywidth(name)
    local hl = tab == current and "%#MuxTabSel#" or "%#MuxTab#"
    table.insert(tabs, hl .. name:gsub("%%", "%%%%"))
  end
  tabs_width = tabs_width + vim.fn.strdisplaywidth(sep) * (#names - 1)

  local pad_left = math.floor((vim.o.columns - tabs_width) / 2) - vim.fn.strdisplaywidth(left)
  return table.concat({
    "%#MuxFill#" .. left:gsub("%%", "%%%%"),
    string.rep(" ", math.max(pad_left, 1)),
    table.concat(tabs, "%#MuxTab#" .. sep),
    "%#MuxFill#%=" .. right,
  })
end

function M.start(name)
  local session = cli.sessions()[name]
  if not session then
    vim.notify("No session named " .. name, vim.log.levels.ERROR)
    return
  end
  vim.g.session_name = name
  local root = vim.fn.expand(session.path)
  vim.cmd.cd(root)

  for i, tab in ipairs(session.tabs) do
    -- The first tab reuses the tabpage nvim started with.
    if i > 1 then vim.cmd.tabnew() end
    if type(tab) == "string" then tab = { tab } end
    vim.t.name = tab[1]
    -- :tcd, so later splits and shells in this tab start there too.
    if tab.path then
      local path = vim.fn.expand(tab.path)
      vim.cmd.tcd(vim.startswith(path, "/") and path or vim.fs.joinpath(root, path))
    end
    open_shell()
  end
  vim.cmd.tabfirst()
end

-- New tabs are unnamed; the bar shows their number until :TabRename.
function M.new_tab()
  vim.cmd.tabnew()
  open_shell()
end

function M.vsplit()
  vim.cmd.vsplit()
  open_shell()
end

-- A shell on the right of the tab. Toggling it off only hides it, so the shell
-- and its scrollback are still there when it comes back.
function M.toggle_sidebar()
  local buf = vim.t.sidebar
  if buf and vim.api.nvim_buf_is_valid(buf) then
    local win = vim.fn.bufwinid(buf)
    if win ~= -1 then
      -- Closing the tab's only window would close the tab, so leave it.
      if #vim.api.nvim_tabpage_list_wins(0) > 1 then vim.api.nvim_win_close(win, false) end
      return
    end
    vim.cmd("botright vsplit")
    vim.api.nvim_win_set_buf(0, buf)
    vim.cmd.startinsert()
    return
  end
  vim.cmd("botright vsplit")
  open_shell()
  vim.bo.bufhidden = "hide"
  vim.t.sidebar = vim.api.nvim_get_current_buf()
end

-- One command shown in a float over the tab, such as a dashboard. Hiding it
-- keeps the command running, so it comes back as it was. Kept in _G so a
-- config reload doesn't lose track of it and start a second one.
_G.mux_overlay = _G.mux_overlay or {}
local overlay = _G.mux_overlay

local function overlay_win()
  return overlay.win and vim.api.nvim_win_is_valid(overlay.win) and overlay.win or nil
end

local function overlay_size()
  -- Leave the global status line and the command line uncovered.
  local lines = vim.o.lines - vim.o.cmdheight - 1
  local w, h = math.floor(vim.o.columns * 0.9), math.floor(lines * 0.85)
  return { relative = "editor", width = w, height = h, row = math.floor((lines - h) / 2) - 1, col = math.floor((vim.o.columns - w) / 2) }
end

-- Hides the float and goes back to the window it covered. Returns "" so it
-- can be called over RPC.
function M.hide_overlay()
  local win = overlay_win()
  if not win then return "" end
  overlay.win = nil
  vim.api.nvim_win_close(win, true)
  if overlay.under and vim.api.nvim_win_is_valid(overlay.under) then
    vim.api.nvim_set_current_win(overlay.under)
  end
  if vim.bo.buftype == "terminal" then vim.cmd.startinsert() end
  return ""
end

-- Shows the float over the current tab, starting `cmd` in it the first time.
-- Returns "" so it can be called over RPC.
function M.show_overlay(cmd)
  local win = overlay_win()
  if win and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
    vim.api.nvim_set_current_win(win)
    vim.cmd.startinsert()
    return ""
  end
  -- Floats belong to one tab, so one on another tab moves here.
  if win then vim.api.nvim_win_close(win, true) end
  overlay.under = vim.api.nvim_get_current_win()
  local fresh = not (overlay.buf and vim.api.nvim_buf_is_valid(overlay.buf))
  if fresh then overlay.buf = vim.api.nvim_create_buf(false, false) end
  local opts = vim.tbl_extend("force", overlay_size(), { border = "rounded", style = "minimal" })
  overlay.win = vim.api.nvim_open_win(overlay.buf, true, opts)
  if fresh then
    vim.fn.jobstart(cmd, { term = true })
    vim.bo[overlay.buf].bufhidden = "hide"
  end
  vim.cmd.startinsert()
  return ""
end

function M.toggle_overlay(cmd)
  local win = overlay_win()
  if win and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
    M.hide_overlay()
  else
    M.show_overlay(cmd)
  end
end

-- Closes the tab showing terminal `buf` once its command exits, and goes back
-- to the tab it was opened from. The last tab stays, since closing it would
-- end the session.
local function close_finished(buf, back)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if #vim.api.nvim_list_tabpages() > 1 then
      vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(vim.api.nvim_win_get_tabpage(win)))
    end
  end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  if vim.api.nvim_tabpage_is_valid(back) then vim.api.nvim_set_current_tabpage(back) end
  if vim.bo.buftype == "terminal" then vim.cmd.startinsert() end
end

-- Hides the float, if any, and shows the tab named `name`, for the plan and the
-- code review. The first time, it makes the tab and runs `cmd` (a list) there,
-- and the tab closes when `cmd` exits. When the tab is already open, `keys` are
-- typed into it instead, so its nvim can catch up rather than a second one
-- starting. Returns "" so it can be called over RPC.
function M.open_tab(name, cmd, keys)
  M.hide_overlay()
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local ok, n = pcall(vim.api.nvim_tabpage_get_var, tab, "name")
    if ok and n == name then
      vim.api.nvim_set_current_tabpage(tab)
      if vim.bo.buftype == "terminal" then
        if keys then vim.api.nvim_chan_send(vim.bo.channel, keys) end
        vim.cmd.startinsert()
      end
      return ""
    end
  end
  local back = vim.api.nvim_get_current_tabpage()
  vim.cmd.tabnew()
  vim.t.name = name
  local buf = vim.api.nvim_get_current_buf()
  vim.fn.jobstart(cmd, {
    term = true,
    on_exit = function() vim.schedule(function() close_finished(buf, back) end) end,
  })
  vim.bo.buflisted = false
  terminal_look(0)
  vim.cmd.startinsert()
  return ""
end

-- Moves to the next pane in direction dir (h/j/k/l), for C-hjkl in a shell and
-- for a nested nvim at its last split (mappings/general.lua). Returns false
-- when there is no pane that way.
function M.move(dir)
  local win = vim.api.nvim_get_current_win()
  vim.cmd.wincmd(dir)
  if vim.api.nvim_get_current_win() == win then return false end
  if vim.bo.buftype == "terminal" then vim.cmd.startinsert() end
  return true
end

-- The tab's hidden sidebar shell, which no window shows, so it has to be
-- deleted by hand when the tab goes away or its shell keeps running.
local function hidden_sidebar(tab)
  local ok, buf = pcall(vim.api.nvim_tabpage_get_var, tab, "sidebar")
  if ok and vim.api.nvim_buf_is_valid(buf) and #vim.fn.win_findbuf(buf) == 0 then return buf end
end

-- Close the tab and kill its shells. The last tab takes
-- the whole session with it.
function M.close_tab()
  if #vim.api.nvim_list_tabpages() == 1 then
    vim.cmd("qa!")
    return
  end
  local terms = { hidden_sidebar(0) }
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    -- The float only hides, so its command outlives the tab it was over.
    if vim.bo[buf].buftype == "terminal" and buf ~= overlay.buf then table.insert(terms, buf) end
  end
  vim.cmd.tabclose()
  for _, buf in ipairs(terms) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  end
end

-- Names of the foreground processes of the terminal in buffer `buf` (default:
-- the current one), read from its pty. A tool's children share its process
-- group, so nvim opened from yazi shows up alongside yazi.
local function fg_comms(buf)
  local chan = vim.bo[buf or 0].channel
  if chan == 0 then return {} end
  local pty = vim.api.nvim_get_chan_info(chan).pty
  if not pty then return {} end
  local out = vim.system({ "ps", "-o", "stat=,comm=", "-t", vim.fs.basename(pty) }):wait().stdout or ""
  local comms = {}
  for line in out:gmatch("[^\n]+") do
    local stat, comm = line:match("^%s*(%S+)%s+(.+)$")
    if stat and stat:find("+", 1, true) then table.insert(comms, (vim.fs.basename(comm):gsub("^%-", ""))) end
  end
  return comms
end

function M.fg_comm() return fg_comms()[1] end

function M.fg_is_nvim()
  for _, comm in ipairs(fg_comms()) do
    if comm:match("^n?vim$") then return true end
  end
  return false
end

-- Tool launchers (yazi, lazygit, file/grep pickers). A nested nvim gets its own
-- command as keys; an idle shell gets the shell command typed in; anything else
-- (claude, a server) is left alone, so the tool opens in a new tab.
function M.launch(nvim_keys, shell_cmd)
  if M.fg_is_nvim() then
    vim.api.nvim_chan_send(vim.bo.channel, nvim_keys)
    return
  end
  local comm = M.fg_comm()
  if not (comm and comm:match("^[zb]?a?sh$")) then M.new_tab() end
  -- Wait for a new tab's shell to start before typing into it.
  vim.defer_fn(function()
    if vim.bo.buftype == "terminal" then vim.api.nvim_chan_send(vim.bo.channel, shell_cmd .. "\r") end
  end, comm and 0 or 300)
end

-- Moves this window to session `name`, starting it first if needed. :connect
-- moves the window that last attached to or focused this server, so a shell
-- can call this too (`mux <name>`, hotkeys). Returns the error, or "" when it
-- worked.
function M.switch(name)
  local sock = cli.sock(name)
  if vim.fs.normalize(vim.v.servername) == sock then return "" end
  local ok, err = cli.ensure(name)
  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
    return err
  end
  cli.remember(name)
  vim.cmd({ cmd = "connect", args = { sock } })
  return ""
end

-- The session folder's branch, how far it is from the default branch, uncommitted
-- changes, and the session's own status (see lua/mux/config.lua), for the picker preview.
-- Only local git calls, so it shows quickly.
local function preview_lines(dir, session)
  local function run(cmd)
    local r = vim.system(cmd, { cwd = dir, text = true }):wait()
    return r.code == 0 and vim.trim(r.stdout) or nil
  end
  if not vim.uv.fs_stat(dir) then return { "Folder not found: " .. dir } end
  local lines = { vim.fn.fnamemodify(dir, ":~") }
  if not run({ "git", "rev-parse", "--git-dir" }) then return lines end

  local line = run({ "git", "symbolic-ref", "--short", "-q", "HEAD" })
    or ("detached at " .. (run({ "git", "rev-parse", "--short", "HEAD" }) or "?"))
  -- In a fork setup upstream is the source repo; origin is the fork.
  local remote = run({ "git", "remote", "get-url", "upstream" }) and "upstream" or "origin"
  local base = run({ "git", "rev-parse", "--abbrev-ref", remote .. "/HEAD" })
  if base and base ~= "" then
    local behind, ahead = (run({ "git", "rev-list", "--left-right", "--count", base .. "...HEAD" }) or ""):match("(%d+)%s+(%d+)")
    line = ("%s  ↑%s ↓%s %s"):format(line, ahead or "?", behind or "?", base)
  end
  table.insert(lines, line)

  -- -uno: scanning for untracked files is most of git status's time in a large repo.
  local changed = run({ "git", "status", "--short", "-uno" }) or ""
  line = (changed == "" and 0 or #vim.split(changed, "\n")) .. " changed"
  local ok, status = pcall(session.status or function() end, dir)
  if ok and status and status ~= "" then line = line .. " · " .. status end
  table.insert(lines, line)
  return lines
end

-- Picker over the sessions, for `mux` with no name run inside a
-- session. ▶ marks this window's session and ● the other running ones. Uses
-- snacks when it is installed, for the preview, else vim.ui.select. Returns ""
-- so it can be called with --remote-expr.
function M.pick()
  local items = {}
  local ok, sessions = pcall(cli.sessions)
  if not ok then
    vim.notify(sessions, vim.log.levels.ERROR)
    return ""
  end
  for name, def in pairs(sessions) do
    local mark = name == vim.g.session_name and "▶" or cli.alive(cli.sock(name)) and "●" or " "
    table.insert(items, { text = name, mark = mark, dir = vim.fn.expand(def.path), session = def })
  end
  table.sort(items, function(a, b) return a.text < b.text end)
  local has_snacks, snacks = pcall(require, "snacks")
  if not has_snacks then
    vim.ui.select(items, {
      prompt = "Sessions",
      format_item = function(item) return item.mark .. " " .. item.text end,
    }, function(item)
      if item then M.switch(item.text) end
    end)
    return ""
  end
  snacks.picker({
    title = "Sessions",
    items = items,
    format = function(item) return { { item.mark .. " ", "Special" }, { item.text } } end,
    preview = function(ctx)
      ctx.preview:reset()
      ctx.preview:set_lines(preview_lines(ctx.item.dir, ctx.item.session))
    end,
    layout = { preset = "select", preview = true },
    -- Start in the list, so j/k move right away; i or / goes to the search box.
    focus = "list",
    -- Runs from the Enter keypress, so :connect has the UI to move.
    confirm = function(picker, item)
      picker:close()
      if item then M.switch(item.text) end
    end,
  })
  return ""
end

local function first_buf()
  local tab = vim.api.nvim_list_tabpages()[1]
  return vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_list_wins(tab)[1])
end

-- Types text and Enter into the terminal of this session's first tab, for
-- plugins that start commands in a session no window shows. Waits for the
-- prompt so the shell doesn't get the text while still starting. Enter goes
-- separately because some tools (claude among them) read a fast burst as a
-- paste, where Enter adds a newline instead of submitting. Returns the error, or
-- "" when it worked.
function M.send(text)
  local buf = first_buf()
  local chan = vim.bo[buf].channel
  if vim.bo[buf].buftype ~= "terminal" or chan == 0 then return "no terminal in the first tab" end
  vim.wait(5000, function()
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false)):match("%S") ~= nil
  end, 50)
  vim.api.nvim_chan_send(chan, text)
  vim.wait(200)
  vim.api.nvim_chan_send(chan, "\r")
  return ""
end

-- The foreground processes of this session's first tab, one name per line,
-- for plugins that need to know what runs there before typing into it.
function M.first_fg() return table.concat(fg_comms(first_buf()), "\n") end

-- Ptys of this session's terminals, one per line, for `mux kill` and plugins that stop a session.
function M.ptys()
  local ptys = {}
  for _, chan in ipairs(vim.api.nvim_list_chans()) do
    if chan.pty and chan.pty ~= "" then table.insert(ptys, chan.pty) end
  end
  return table.concat(ptys, "\n")
end

-- Re-run the config in this session, keeping its shells, for `mux restart`.
-- Autocmds the config made are removed first, or each reload would add another
-- copy. Returns the error, or "" when it worked.
function M.reload()
  local config = vim.fn.resolve(vim.fn.stdpath("config"))
  local function in_config(path) return vim.startswith(vim.fn.resolve(path), config .. "/") end

  for _, au in ipairs(vim.api.nvim_get_autocmds({})) do
    if type(au.callback) == "function" then
      local src = debug.getinfo(au.callback, "S").source
      if src:sub(1, 1) == "@" and in_config(src:sub(2)) then pcall(vim.api.nvim_del_autocmd, au.id) end
    end
  end
  -- require() returns cached modules, so drop every module from lua/ to run it again.
  for path, kind in vim.fs.dir(config .. "/lua", { depth = math.huge }) do
    if kind == "file" and path:match("%.lua$") then
      local mod = path:gsub("%.lua$", ""):gsub("/init$", ""):gsub("/", ".")
      package.loaded[mod] = nil
    end
  end
  -- mux's modules and the sources' plugins live outside the config, so drop
  -- them too. A source's plugin is the first part of its module name.
  local roots = { mux = true }
  local ok_cfg, cfg = pcall(require("mux.config").get)
  for mod in pairs(ok_cfg and cfg.sources or {}) do
    roots[mod:match("^[^.]+")] = true
  end
  for mod in pairs(package.loaded) do
    if roots[mod:match("^[^.]+")] then package.loaded[mod] = nil end
  end

  -- snacks refuses a second setup() and shows an error unless this is reset.
  if package.loaded.snacks then package.loaded.snacks.did_setup = false end

  local ok, err = pcall(vim.cmd.source, vim.env.MYVIMRC)
  if not ok then
    vim.notify("Config reload failed: " .. err, vim.log.levels.ERROR)
    return err
  end
  -- Runs this module's new code, which the config may not require itself.
  require("mux.session")
  -- options.lua sets number/signcolumn/cursorline with vim.opt, which also
  -- changes the current window, so a shell there would get a gutter back.
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "terminal" then terminal_look(win) end
  end
  return ""
end

vim.o.showtabline = 0
vim.o.laststatus = 3
vim.o.statusline = "%!v:lua.require'mux.session'.statusline()"
-- The outer terminal's scrollback is copy mode, but each kept line slows output:
-- at 100000, printing 300k lines takes about 4x as long as at 10000.
vim.o.scrollback = 10000

set_highlights()
vim.api.nvim_create_autocmd({ "ColorScheme", "VimResized" }, {
  group = vim.api.nvim_create_augroup("mux_bar", { clear = true }),
  callback = function(ev)
    if ev.event == "ColorScheme" then set_highlights() end
    local win = overlay_win()
    if ev.event == "VimResized" and win then vim.api.nvim_win_set_config(win, overlay_size()) end
    vim.cmd.redrawstatus()
  end,
})
-- Keep the clock current. The timer is kept in _G so a config reload restarts it
-- instead of adding a second one.
_G.mux_clock = _G.mux_clock or vim.uv.new_timer()
_G.mux_clock:start(30000, 30000, vim.schedule_wrap(function() vim.cmd.redrawstatus() end))

vim.api.nvim_create_user_command("MuxSession", function(opts) M.start(opts.args) end, {
  nargs = 1,
  complete = function() return vim.tbl_keys(cli.sessions()) end,
  desc = "Start a named session",
})

vim.api.nvim_create_user_command("TabRename", function(opts)
  vim.t.name = opts.args
  vim.cmd.redrawstatus()
end, { nargs = 1, desc = "Rename the current tab" })

local group = vim.api.nvim_create_augroup("mux_session", { clear = true })

-- Typing in a terminal goes straight to the shell.
vim.api.nvim_create_autocmd("TermOpen", {
  group = group,
  callback = function()
    terminal_look(0)
    vim.cmd.startinsert()
  end,
})
vim.api.nvim_create_autocmd({ "TabEnter", "VimEnter" }, {
  group = group,
  callback = function()
    if vim.bo.buftype == "terminal" then vim.cmd.startinsert() end
  end,
})

-- `exit` in a shell closes its tab. nvim's own TermClose default
-- deletes the buffer first (leaving an empty window in the tab), so drop it
-- and handle every exit here.
for _, au in ipairs(vim.api.nvim_get_autocmds({ group = "nvim.terminal", event = "TermClose" })) do
  if au.desc and au.desc:match("^Automatically close terminal buffers") then vim.api.nvim_del_autocmd(au.id) end
end
vim.api.nvim_create_autocmd("TermClose", {
  group = group,
  callback = function(ev)
    -- The float's command ending only closes the float.
    if ev.buf == overlay.buf then
      vim.schedule(function()
        M.hide_overlay()
        if vim.api.nvim_buf_is_valid(ev.buf) then vim.api.nvim_buf_delete(ev.buf, { force = true }) end
      end)
      return
    end
    local wins = vim.fn.win_findbuf(ev.buf)
    local tab = wins[1] and vim.api.nvim_win_get_tabpage(wins[1])
    vim.schedule(function()
      -- A float over the tab doesn't count, or the tab would outlive its last shell.
      local splits = tab and vim.api.nvim_tabpage_is_valid(tab) and vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_config(win).relative == ""
      end, vim.api.nvim_tabpage_list_wins(tab)) or {}
      if #splits == 1 then
        if #vim.api.nvim_list_tabpages() == 1 then
          vim.cmd("qa!")
          return
        end
        local sidebar = hidden_sidebar(tab)
        vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(tab))
        if sidebar then vim.api.nvim_buf_delete(sidebar, { force = true }) end
      end
      if vim.api.nvim_buf_is_valid(ev.buf) then vim.api.nvim_buf_delete(ev.buf, { force = true }) end
    end)
  end,
})

return M
