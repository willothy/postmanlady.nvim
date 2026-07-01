--- Request editor pane for postmanlady.nvim.
---
--- Owns the editable request buffer. The buffer holds a request in the DSL
--- defined by |postmanlady.request|; the editor loads a request into it and
--- parses the current contents back into a request model on demand.

local Request = require('postmanlady.request')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

--- Set the editor pane winbar to reflect the request context.
---@param state postmanlady.ui.State
local function set_winbar(state)
  local win = state.wins.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local icons = config.get().ui.icons
  local group = highlight.group('Title')
  local context = state.current_collection and (' — ' .. state.current_collection)
    or ' — scratch'
  vim.wo[win].winbar = ('%%#%s# %s Request%s%%*'):format(group, icons.request, context)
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
