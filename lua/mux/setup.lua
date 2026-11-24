-- `mux setup`: checks the nvim version and links bin/mux onto PATH. Running it
-- again changes nothing.
local cli = require("mux.cli")
local M = {}

local function say(msg) cli.say(msg) end

local function ask(question)
  io.stderr:write(question, " [y/N] ")
  local answer = io.read("*l") or ""
  return answer:lower():match("^y") ~= nil
end

local function check_nvim()
  local v = vim.version()
  if vim.version.lt(v, { 0, 12, 0 }) then return say(("✗ nvim %s; mux needs 0.12 or later"):format(tostring(v))) end
  say(("✓ nvim %s"):format(tostring(v)))
end

-- Links ~/.local/bin/mux to this checkout's bin/mux, asking before replacing
-- anything else there.
local function link()
  local bin = vim.fs.joinpath(vim.env.HOME, ".local", "bin")
  local dest = vim.fs.joinpath(bin, "mux")
  local target = cli.bin()
  local current = vim.uv.fs_readlink(dest)
  if current == target then return say("✓ " .. dest .. " links to " .. target) end
  if vim.uv.fs_lstat(dest) then
    if not ask(("%s is %s. Replace it with a link to %s?"):format(dest, current and "a link to " .. current or "a file", target)) then
      return say("· left " .. dest .. " as it is")
    end
    os.remove(dest)
  end
  vim.fn.mkdir(bin, "p")
  assert(vim.uv.fs_symlink(target, dest))
  say("✓ linked " .. dest .. " to " .. target)
  if not vim.tbl_contains(vim.split(vim.env.PATH or "", ":"), bin) then say("! add " .. bin .. " to PATH") end
end

function M.run()
  check_nvim()
  link()
end

return M
