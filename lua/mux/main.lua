-- The mux command (bin/mux): reads the arguments and runs the command.
local M = {}

local usage = [[
mux [session]    attach this terminal to a session, or switch this window to one
                 (inside a session, no name opens a picker; outside, the last session)
mux restart      reload the nvim config in every running session
mux kill         stop every process in the sessions' shells, then quit them
mux setup        put mux on PATH and check what it needs
mux names        the session names, for tab completion]]

local function dispatch(args)
  local cli = require("mux.cli")
  local cmd = args[1]
  if cmd == "-h" or cmd == "--help" or cmd == "help" then return cli.say(usage) end
  if cmd == "setup" then return require("mux.setup").run() end
  if cmd == "restart" then return cli.restart() end
  if cmd == "kill" then return cli.kill() end
  if cmd == "names" then
    local list = vim.tbl_keys(cli.sessions())
    table.sort(list)
    return io.stdout:write(table.concat(list, "\n"), "\n")
  end
  if cmd and cmd:match("^%-") then cli.fail("mux: unknown option " .. cmd .. "\n" .. usage) end
  cli.attach(cmd)
end

function M.main(args)
  -- A broken config raises its own message; anything else is a bug worth a trace.
  local ok, err = xpcall(dispatch, function(e)
    if type(e) == "string" and e:match("^mux: ") then return e end
    return debug.traceback(e, 2)
  end, args)
  if not ok then require("mux.cli").fail(err) end
end

return M
