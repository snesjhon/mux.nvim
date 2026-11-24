-- mux's config: $MUX_CONFIG, else $XDG_CONFIG_HOME/mux/config.lua (default
-- ~/.config/mux/config.lua), a Lua file returning:
--   sessions  name -> session:
--     path     the session's folder
--     tabs     one shell per tab: "name", or { "name", path = <folder> }
--     default  true for what plain `mux` attaches to before any other session
--     status   a function(folder) returning a short text for the picker preview
--   sources   module -> plugin folder: Lua modules that add sessions, each with
--             sessions(configured) returning name -> session (fields as above).
--             The folder goes on the runtimepath first, since the mux command
--             runs without your nvim config; true when it's already there.
--   float     the command (a list) the float key runs in a float over the tab
-- A config.local.lua next to it, when there is one, is merged in (sessions and
-- sources by name), so private sessions can live outside a shared config. It
-- can be a link to another repo.
local M = {}

-- Commands mux has itself, which sessions can't be named after.
M.builtins = { "restart", "kill", "setup", "names", "help" }

function M.file()
  if vim.env.MUX_CONFIG and vim.env.MUX_CONFIG ~= "" then return vim.env.MUX_CONFIG end
  local home = vim.env.XDG_CONFIG_HOME or vim.fs.joinpath(vim.env.HOME, ".config")
  return vim.fs.joinpath(home, "mux", "config.lua")
end

local function load(file)
  if not vim.uv.fs_stat(file) then return {} end
  local ok, res = pcall(dofile, file)
  if not ok then error("mux: " .. file .. ": " .. res, 0) end
  return type(res) == "table" and res or {}
end

-- Puts each source's plugin folder on the runtimepath, once.
local function add_sources(sources)
  local rtp = vim.opt.rtp:get()
  for _, dir in pairs(sources) do
    if type(dir) == "string" then
      dir = vim.fs.normalize(dir)
      if not vim.tbl_contains(rtp, dir) then vim.opt.rtp:prepend(dir) end
    end
  end
end

-- The config, read fresh each time: sessions can come and go while a server
-- runs. Errors from a broken config are raised with a message for the user.
function M.get()
  local file = M.file()
  local cfg = load(file)
  local extra = load(vim.fs.joinpath(vim.fs.dirname(file), "config.local.lua"))
  for _, key in ipairs({ "sessions", "sources" }) do
    cfg[key] = vim.tbl_extend("force", cfg[key] or {}, extra[key] or {})
  end
  for k, v in pairs(extra) do
    if k ~= "sessions" and k ~= "sources" then cfg[k] = v end
  end
  for name, s in pairs(cfg.sessions) do
    if vim.tbl_contains(M.builtins, name) then error(("mux: session %s has the name of a mux command"):format(name), 0) end
    s.tabs = s.tabs or { "shell" }
  end
  add_sources(cfg.sources)
  return cfg
end

return M
