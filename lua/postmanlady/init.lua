--- postmanlady.nvim — a Neovim-native HTTP client with a full tabpage UI.
---
--- The name is a nod to Silicon Valley: the first woman Dinesh shook hands with
--- was the "postman-lady".
---
--- Entry point and public API. `require('postmanlady').setup{}` configures the
--- plugin; the UI is opened lazily through |postmanlady.open|.

local config = require('postmanlady.config')
local highlight = require('postmanlady.highlight')

local M = {}

--- Whether |postmanlady.setup| has run.
local did_setup = false

--- Ensure the plugin has been configured, applying defaults if the user never
--- called |postmanlady.setup| explicitly.
local function ensure_setup()
  if not did_setup then
    M.setup({})
  end
end

--- Configure postmanlady. Safe to call multiple times; the last call wins.
---@param opts? postmanlady.Config
function M.setup(opts)
  local resolved = config.setup(opts)
  highlight.apply(resolved.highlights)
  require('postmanlady.storage').load()

  vim.api.nvim_create_autocmd('ColorScheme', {
    group = vim.api.nvim_create_augroup('PostmanLadyHighlights', { clear = true }),
    desc = 'Reapply postmanlady highlights after a colorscheme change',
    callback = function()
      highlight.apply(config.get().highlights)
    end,
  })

  did_setup = true
end

--- Open the postmanlady UI in its dedicated tabpage.
function M.open()
  ensure_setup()
  require('postmanlady.ui').open()
end

--- Close the postmanlady UI if it is open.
function M.close()
  require('postmanlady.ui').close()
end

--- Toggle the postmanlady UI.
function M.toggle()
  ensure_setup()
  require('postmanlady.ui').toggle()
end

--- Send the current request, opening the UI first if necessary.
function M.send()
  ensure_setup()
  local ui = require('postmanlady.ui')
  if not ui.is_open() then
    ui.open()
  end
  require('postmanlady.ui.actions').send(ui.state())
end

return M
