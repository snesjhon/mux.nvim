-- Sessions load their side of mux here. :Mux runs the mux command from nvim.
if vim.g.loaded_mux then return end
vim.g.loaded_mux = true

if vim.g.mux_session then require("mux.session") end

vim.api.nvim_create_user_command("Mux", function(opts)
  local cmd = vim.list_extend({ require("mux.cli").bin() }, opts.fargs)
  vim.system(cmd, { text = true }, function(r)
    vim.schedule(function()
      local msg = vim.trim((r.stderr or "") .. (r.stdout or ""))
      if msg ~= "" then vim.notify(msg, r.code == 0 and vim.log.levels.INFO or vim.log.levels.ERROR) end
    end)
  end)
end, {
  nargs = "+",
  complete = function(_, line)
    if #vim.split(line, "%s+") > 2 then return {} end
    local out = vim.system({ require("mux.cli").bin(), "names" }, { text = true }):wait().stdout or ""
    return vim.list_extend(vim.split(vim.trim(out), "\n"), { "restart", "kill" })
  end,
  desc = "Run a mux command",
})
