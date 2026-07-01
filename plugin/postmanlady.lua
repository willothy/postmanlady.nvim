--- Plugin entry point for postmanlady.nvim.
---
--- Registers the :PostmanLady user command. All heavy modules are required
--- lazily inside the command so merely having the plugin on the runtimepath
--- costs nothing at startup.

if vim.g.loaded_postmanlady then
  return
end
vim.g.loaded_postmanlady = true

--- Subcommands and their handlers.
local subcommands = {
  open = function()
    require('postmanlady').open()
  end,
  close = function()
    require('postmanlady').close()
  end,
  toggle = function()
    require('postmanlady').toggle()
  end,
  send = function()
    require('postmanlady').send()
  end,
}

vim.api.nvim_create_user_command('PostmanLady', function(opts)
  local action = opts.args ~= '' and opts.args or 'toggle'
  local handler = subcommands[action]
  if not handler then
    vim.notify(('postmanlady: unknown subcommand %q'):format(action), vim.log.levels.ERROR)
    return
  end
  handler()
end, {
  nargs = '?',
  desc = 'Open the postmanlady HTTP client UI',
  complete = function(arglead)
    return vim.tbl_filter(function(name)
      return name:sub(1, #arglead) == arglead
    end, vim.tbl_keys(subcommands))
  end,
})
