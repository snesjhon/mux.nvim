-- mux's Lua API, for the mux command and for plugins built on mux: start,
-- find, call, switch, and stop sessions. lua/mux/session.lua is the side that
-- runs inside each session.
--
-- Every session is a headless nvim server listening on <dir>/<name>.sock. A
-- window is just a UI attached to one of them, so `:connect` moves the window to
-- another session and closing the window leaves the session running. Sessions
-- come from the config and its sources (see lua/mux/config.lua). Messages go to
-- stderr.
--
-- Needs nvim 0.12 or later. Opening a session window from a hotkey needs macOS
-- and Ghostty. The session picker uses snacks.nvim when it is installed.
local M = {}

function M.dir() return vim.fs.joinpath(vim.fs.normalize(vim.env.TMPDIR or "/tmp"), "mux-sessions") end

function M.sock(name) return vim.fs.joinpath(M.dir(), name .. ".sock") end

-- The mux.nvim folder.
function M.root()
  return vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
end

-- The mux command, called by path so it works before `mux setup` puts it on PATH.
function M.bin() return vim.fs.joinpath(M.root(), "bin", "mux") end

-- A warning in nvim's messages, or on stderr from the mux command, where
-- stdout carries output such as names for completion.
local function warn(msg)
  if vim.g.mux_session or #vim.api.nvim_list_uis() > 0 then return vim.notify(msg, vim.log.levels.WARN) end
  io.stderr:write(msg, "\n")
end

-- The configured sessions plus the ones each source adds. Read fresh each
-- time: sessions can come and go while a server runs. A configured session
-- wins over a source's of the same name. A source that isn't installed is
-- skipped quietly, and one that fails is skipped with a warning, so a broken
-- plugin never stops mux. With no sessions at all (no config yet), there is
-- one, main, in the home folder, so plain `mux` still drops you into a shell.
function M.sessions()
  local cfg = require("mux.config").get()
  local all = vim.deepcopy(cfg.sessions)
  for mod in pairs(cfg.sources) do
    local ok, extra = pcall(function() return require(mod).sessions(cfg.sessions) end)
    if not ok and tostring(extra):find("module '" .. mod .. "' not found", 1, true) then
      -- Not installed (or its folder isn't there): nothing to add.
    elseif ok and type(extra) == "table" then
      for name, s in pairs(extra) do
        s.tabs = s.tabs or { "shell" }
        if not all[name] then all[name] = s end
      end
    else
      -- One line: a long message in a headless session waits on a prompt nobody sees.
      local why = ok and "sessions() returned no table" or tostring(extra):match("[^\n]*")
      warn(("mux: source %s skipped: %s"):format(mod, why))
    end
  end
  if next(all) == nil then all.main = { path = "~", default = true, tabs = { "shell" } } end
  return all
end

-- Socket files of every session started so far, running or not.
function M.socks()
  local socks = {}
  if not vim.uv.fs_stat(M.dir()) then return socks end
  for file in vim.fs.dir(M.dir()) do
    if file:match("%.sock$") then table.insert(socks, vim.fs.joinpath(M.dir(), file)) end
  end
  table.sort(socks)
  return socks
end

-- The session of the shell this runs in, when it runs inside one.
function M.current()
  local nvim = vim.env.NVIM and vim.fs.normalize(vim.env.NVIM)
  if nvim and vim.fs.dirname(nvim) == M.dir() then return nvim end
end

function M.alive(sock)
  local ok, chan = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true })
  if not ok or chan == 0 then return false end
  vim.fn.chanclose(chan)
  return true
end

-- Runs Lua `code` in the session on `sock` with `...` as its arguments. Returns
-- the result, or nil and the error.
function M.call(sock, code, ...)
  local ok, chan = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true })
  if not ok or chan == 0 then return nil, vim.fs.basename(sock) .. " is not running" end
  local done, res = pcall(vim.rpcrequest, chan, "nvim_exec_lua", code, { ... })
  pcall(vim.fn.chanclose, chan)
  if not done then return nil, res end
  return res
end

-- Starts session `name`'s server if it isn't running, and waits until it
-- answers. Returns true, or false and the error.
function M.ensure(name)
  local sock = M.sock(name)
  if M.alive(sock) then return true end
  if not M.sessions()[name] then return false, "no session named " .. name end
  os.remove(sock)
  vim.fn.mkdir(M.dir(), "p")
  -- detach: the server keeps running after whatever started it exits. mux goes
  -- on the runtimepath first, so sessions work even when the nvim config doesn't load it.
  vim.system({
    vim.v.progpath, "--headless", "--listen", sock,
    "--cmd", ("lua vim.opt.rtp:prepend(%q)"):format(M.root()),
    "--cmd", "let g:mux_session = 1",
    "+MuxSession " .. name,
  },
    { detach = true, stdin = false, stdout = false, stderr = false }
  )
  if vim.wait(5000, function() return M.alive(sock) end, 50) then return true end
  return false, "session " .. name .. " did not start"
end

-- Plain `mux` outside a session attaches to the session saved here.
function M.remember(name)
  local f = io.open(vim.fs.joinpath(M.dir(), "last"), "w")
  if f then
    f:write(name, "\n")
    f:close()
  end
end

-- Moves the window showing the session on `sock` to session `name` (see switch
-- in init.lua). Returns true, or false and the error.
function M.switch(sock, name)
  local res, err = M.call(sock, "return require('mux.session').switch(...)", name)
  err = err or (res ~= "" and res) or nil
  return not err, err
end

-- From inside a session: moves this window to session `name` and opens `cmd`
-- in its tab named `tab` (see open_tab in init.lua). Returns false outside a
-- session, else true and the error, if any.
function M.open_tab(name, tab, cmd, keys)
  local current = M.current()
  if not (current and name) then return false end
  if vim.fs.normalize(M.sock(name)) ~= current then
    -- A float stays behind in this session, hidden.
    M.call(current, "return require('mux.session').hide_overlay()")
    local ok, err = M.switch(current, name)
    if not ok then return true, err end
  end
  local _, err = M.call(M.sock(name), "return require('mux.session').open_tab(...)", tab, cmd, keys)
  return true, err
end

-- Quits the session on `sock`. Each shell gets a hangup, but anything that
-- outlives it (background jobs, tools that ignore the hangup) keeps running.
function M.quit_one(sock)
  -- A separate client with a timeout: a server already shutting down (its last
  -- shell exited) may never answer.
  vim.system(
    { vim.v.progpath, "--clean", "--headless", "--server", sock, "--remote-send", "<Cmd>qa!<CR>" },
    { stdin = false, timeout = 2000 }
  ):wait()
end

-- Quits the sessions on `socks` (default: all) and returns how many were
-- running. Run inside one of them, quitting its own server ends the calling
-- shell, so that one is left for the caller to quit last; it is returned too.
function M.quit(socks)
  local n, own = 0, nil
  for _, sock in ipairs(socks or M.socks()) do
    if M.alive(sock) then
      n = n + 1
      if sock == M.current() then
        own = sock
      else
        M.quit_one(sock)
      end
    else
      os.remove(sock) -- nothing is listening, so this is a leftover file
    end
  end
  return n, own
end

local function output(cmd)
  local r = vim.system(cmd, { text = true }):wait()
  return r.code == 0 and r.stdout or ""
end

-- Stops every process on the ptys of the sessions on `socks` (default: all)
-- and their children, which catches ones that moved off the pty. Returns the
-- number of running sessions and of processes stopped.
function M.kill_procs(socks)
  local kids, parent = {}, {}
  for pid, ppid in output({ "ps", "-A", "-o", "pid=,ppid=" }):gmatch("(%d+)%s+(%d+)") do
    pid, ppid = tonumber(pid), tonumber(ppid)
    parent[pid] = ppid
    kids[ppid] = kids[ppid] or {}
    table.insert(kids[ppid], pid)
  end
  local queue, n = {}, 0
  for _, sock in ipairs(socks or M.socks()) do
    local ptys = M.alive(sock) and M.call(sock, "return require('mux.session').ptys()")
    if ptys then
      n = n + 1
      for pty in ptys:gmatch("[^\n]+") do
        for pid in output({ "ps", "-o", "pid=", "-t", vim.fs.basename(pty) }):gmatch("%d+") do
          table.insert(queue, tonumber(pid))
        end
      end
    end
  end
  if n == 0 then return 0, 0 end

  -- This process and the shells that ran it, when run inside a session.
  local skip, p = {}, vim.uv.os_getpid()
  while p and p > 1 do
    skip[p] = true
    p = parent[p]
  end
  local pids, seen = {}, {}
  while #queue > 0 do
    p = table.remove(queue, 1)
    if not seen[p] then
      seen[p] = true
      if not skip[p] then table.insert(pids, p) end
      vim.list_extend(queue, kids[p] or {})
    end
  end

  for _, pid in ipairs(pids) do
    vim.uv.kill(pid, "sigterm")
  end
  local function left()
    return vim.tbl_filter(function(pid) return vim.uv.kill(pid, 0) == 0 end, pids)
  end
  -- Give them a second to exit cleanly before forcing it.
  vim.wait(1000, function() return #left() == 0 end, 50)
  for _, pid in ipairs(left()) do
    vim.uv.kill(pid, "sigkill")
  end
  return n, #pids
end

function M.say(msg) io.stderr:write(msg, "\n") end

function M.fail(msg)
  io.stderr:write(msg, "\n")
  os.exit(1)
end

-- Hands this terminal to `cmd` until it exits, then exits with its code.
function M.exec(cmd)
  local code
  local handle = vim.uv.spawn(cmd[1], { args = vim.list_slice(cmd, 2), stdio = { 0, 1, 2 } }, function(c) code = c end)
  if not handle then M.fail("could not start " .. cmd[1]) end
  vim.wait(math.huge, function() return code ~= nil end, 50)
  os.exit(code)
end

-- A cold-started Ghostty opens its own blank window. It is closed once the
-- session window exists, so only one is left.
local new_window = [[
on run argv
  set wasRunning to application "Ghostty" is running
  tell application "Ghostty"
    activate
    set blank to missing value
    if not wasRunning then
      repeat 50 times
        if (count of windows) > 0 then exit repeat
        delay 0.1
      end repeat
      if (count of windows) > 0 then set blank to window 1
    end if
    set cfg to new surface configuration
    set command of cfg to item 2 of argv & " -l -i -c '" & item 3 of argv & " " & item 1 of argv & "'"
    new window with configuration cfg
    if blank is not missing value then close window blank
  end tell
end run
]]

-- For hotkeys, which run mux with no terminal: moves the window showing a
-- session to `name`, or opens a new Ghostty window on it when none is open.
local function show(name)
  for _, sock in ipairs(M.socks()) do
    if (M.call(sock, "return #vim.api.nvim_list_uis()") or 0) > 0 then
      local ok, err = M.switch(sock, name)
      if not ok then M.fail("mux: " .. err) end
      vim.system({ "open", "-a", "Ghostty" }):wait()
      return
    end
  end
  -- A login, interactive shell, so the session's shells start the way a terminal's do.
  vim.system({ "osascript", "-", name, vim.env.SHELL or "/bin/zsh", M.bin() }, { stdin = new_window }):wait()
end

-- Shows session `name`: inside a session, switches this window; from a
-- hotkey, the open window; otherwise attaches this terminal.
function M.open(name)
  local current = M.current()
  if current then
    local ok, err = M.switch(current, name)
    if not ok then M.fail("mux: " .. err) end
    return
  end
  if vim.uv.guess_handle(0) ~= "tty" then return show(name) end
  local ok, err = M.ensure(name)
  if not ok then M.fail("mux: " .. err) end
  M.remember(name)
  M.exec({ vim.v.progpath, "--remote-ui", "--server", M.sock(name) })
end

-- Re-runs the nvim config in every running session (see reload in init.lua).
function M.restart()
  local n = 0
  for _, sock in ipairs(M.socks()) do
    if M.alive(sock) then
      local res, err = M.call(sock, "return require('mux.session').reload()")
      err = err or (res ~= "" and res) or nil
      if err then
        M.say("mux: " .. vim.fs.basename(sock):gsub("%.sock$", "") .. ": " .. err)
      else
        n = n + 1
      end
    end
  end
  if n == 0 then M.fail("mux: no sessions reloaded") end
  M.say(("mux: reloaded config in %d session(s)"):format(n))
end

-- Stops every process in the sessions, then quits the servers.
function M.kill()
  local n, procs = M.kill_procs()
  if n == 0 then M.fail("mux: no running sessions") end
  M.say(("mux: killed %d session(s) and %d process(es)"):format(n, procs))
  -- A session quits by itself once its last shell exits, so this only catches the rest.
  local _, own = M.quit()
  if own then M.quit_one(own) end
end

-- `mux [name]`: inside a session with no name, the picker; otherwise attaches
-- or switches to `name`, by default the last session a window showed, or the
-- one marked default the first time, like tmux attach.
function M.attach(cmd)
  local current = M.current()
  if not cmd and current then
    local _, err = M.call(current, "return require('mux.session').pick()")
    if err then M.fail("mux: " .. err) end
    return
  end
  local name = cmd
  local sessions = M.sessions()
  if not name then
    local f = io.open(vim.fs.joinpath(M.dir(), "last"))
    name = f and vim.trim(f:read("*a")) or ""
    if f then f:close() end
    if not sessions[name] then
      for n, s in pairs(sessions) do
        if s.default then name = n end
      end
    end
  end
  if not sessions[name] then M.fail("mux: no session named " .. name) end
  M.open(name)
end

return M
