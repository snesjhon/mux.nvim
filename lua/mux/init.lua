-- mux's Lua API for the user's nvim config. Plugins built on mux use
-- lua/mux/cli.lua.
local M = {}

-- Sets keys for mux sessions: require("mux").keys({ ["<C-h>"] = "left", ... },
-- { launch = { ["<C-S-n>"] = { nvim = ":LazyGit", shell = "lazygit" } } }).
-- See lua/mux/keys.lua for the actions. Does nothing outside a session.
function M.keys(map, opts) require("mux.keys").set(map, opts) end

return M
