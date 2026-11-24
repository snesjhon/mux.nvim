-- Keys for mux sessions, set from the user's config with require("mux").keys().
-- The user picks the keys; mux supplies what each action does. Nothing is set
-- outside a session, except the move actions in an nvim opened from a
-- session's shell, so they can leave it at its last split.
local M = {}

local dirs = { left = "h", down = "j", up = "k", right = "l" }

-- Every action name, for checking the user's map.
M.actions = {
  "prev_tab", "next_tab", "new_tab", "close_tab", "split", "sidebar", "pick", "float",
  "resize_left", "resize_right", "copy_mode", "left", "down", "up", "right",
}

-- Moves to the next split in direction `dir`. Returns false when there is none.
local function wincmd(dir)
  local win = vim.api.nvim_get_current_win()
  vim.cmd.wincmd(dir)
  return vim.api.nvim_get_current_win() ~= win
end

-- Moves the divider toward `dir` (h or l). :vertical resize grows or shrinks
-- the current window, which would push the divider the wrong way in the
-- rightmost split.
local function resize(dir)
  local has_right = vim.fn.winnr("l") ~= vim.fn.winnr()
  local grow = (dir == "l") == has_right
  vim.cmd("vertical resize " .. (grow and "+3" or "-3"))
end

-- What each action does inside a session. `key` is the key it is mapped to,
-- for actions that pass it on to what runs in the terminal.
local function session_actions(key)
  local s = require("mux.session")
  local function pass(k) vim.api.nvim_chan_send(vim.bo.channel, vim.keycode(k)) end
  local actions = {
    prev_tab = function() vim.cmd.tabprevious() end,
    next_tab = function() vim.cmd.tabnext() end,
    new_tab = s.new_tab,
    close_tab = s.close_tab,
    split = s.vsplit,
    sidebar = s.toggle_sidebar,
    pick = s.pick,
    float = function()
      local cmd = require("mux.config").get().float
      if not cmd then return vim.notify("mux: set float in the mux config to use the float key", vim.log.levels.WARN) end
      s.toggle_overlay(cmd)
    end,
    resize_left = function() resize("h") end,
    resize_right = function() resize("l") end,
    -- An nvim in front gets the key; otherwise normal mode over the
    -- scrollback, to scroll and copy.
    copy_mode = function()
      if vim.fn.mode() == "t" and s.fg_is_nvim() then return pass(key) end
      vim.cmd.stopinsert()
    end,
  }
  -- An nvim in front gets the key to move between its own splits; a shell gets
  -- it only when there is no pane that way, so C-l still clears a lone shell.
  for name, dir in pairs(dirs) do
    actions[name] = function()
      if vim.fn.mode() == "n" then return s.move(dir) end
      if s.fg_is_nvim() or not s.move(dir) then pass(key) end
    end
  end
  return actions
end

-- Move actions for an nvim opened from a session's shell: past its last split,
-- the session moves to its next pane.
local function nested_actions(outer)
  local actions = {}
  for name, dir in pairs(dirs) do
    actions[name] = function()
      if wincmd(dir) then return end
      local ok, chan = pcall(vim.fn.sockconnect, "pipe", outer, { rpc = true })
      if not ok or chan == 0 then return end
      pcall(vim.rpcrequest, chan, "nvim_exec_lua", "return require('mux.session').move(...)", { dir })
      vim.fn.chanclose(chan)
    end
  end
  return actions
end

-- Turns a launcher's nvim keys into what is typed: ":Cmd" runs that command
-- from normal mode; anything else is sent as is.
local function nvim_keys(keys)
  if keys:sub(1, 1) == ":" then return "\27" .. keys .. "\r" end
  return keys
end

-- map: key -> action name (see session_actions). opts.launch: key -> { nvim =
-- keys or ":Cmd", shell = command }, a tool that opens in the nvim in front, or
-- else as a shell command (in a new tab when something else runs there).
function M.set(map, opts)
  opts = opts or {}
  local outer = not vim.g.mux_session and vim.env.NVIM and require("mux.cli").current()
  if not vim.g.mux_session and not outer then return end
  for key, name in pairs(map) do
    if not vim.tbl_contains(M.actions, name) then
      vim.notify(("mux.keys: no action named %s (for %s)"):format(name, key), vim.log.levels.WARN)
    else
      -- Outside a session only the move actions exist; the rest are skipped.
      local action = (outer and nested_actions(outer) or session_actions(key))[name]
      if action then vim.keymap.set({ "n", "t" }, key, action, { desc = "mux: " .. name:gsub("_", " ") }) end
    end
  end
  if outer then return end
  local s = require("mux.session")
  for key, l in pairs(opts.launch or {}) do
    vim.keymap.set("t", key, function() s.launch(nvim_keys(l.nvim), l.shell) end, { desc = "mux: launch " .. l.shell })
  end
end

return M
