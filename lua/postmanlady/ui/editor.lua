--- Request editor pane for postmanlady.nvim.
---
--- Owns the editable request buffer. The buffer holds a request in the DSL
--- defined by |postmanlady.request|; the editor loads a request into it and
--- parses the current contents back into a request model on demand.

local Request = require('postmanlady.request')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

--- Set the editor pane winbar to reflect a request's context.
---@param state postmanlady.ui.State
---@param request? postmanlady.Request Request to display (defaults to the loaded one).
local function set_winbar(state, request)
  local win = state.wins.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local icons = config.get().ui.icons
  request = request or state.current_request
  local method = request and request.method or 'GET'
  local badge = highlight.group(highlight.method_group(method) .. 'Badge')
  local title = highlight.group('Title')
  local meta = highlight.group('Meta')

  local name = request and request.name and request.name ~= '' and request.name
    or (icons.request .. ' Request')
  local context = state.current_collection and (' — ' .. state.current_collection)
    or ' — scratch'

  vim.wo[win].winbar = table.concat({
    ('%%#%s# %s %%*'):format(badge, method),
    (' %%#%s#%s%%*'):format(title, name),
    ('%%#%s#%s%%*'):format(meta, context),
  })
end

--- Load a request into the editor buffer.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
function M.load(state, request)
  state.current_request = request
  local buf = state.bufs.editor
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, request:render())
  set_winbar(state)

  -- Live-update the winbar method badge as the request line is edited.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = buf,
    group = vim.api.nvim_create_augroup('PostmanLadyEditor' .. buf, { clear = true }),
    callback = function()
      set_winbar(state, Request.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
    end,
  })
end

--- Parse the current editor buffer contents into a request model.
---@param state postmanlady.ui.State
---@return postmanlady.Request
function M.current(state)
  local lines = vim.api.nvim_buf_get_lines(state.bufs.editor, 0, -1, false)
  local request = Request.parse(lines)
  -- Preserve the name of the loaded request if the buffer did not specify one.
  if (not request.name or request.name == '') and state.current_request then
    request.name = state.current_request.name
  end
  state.current_request = request
  return request
end

return M
