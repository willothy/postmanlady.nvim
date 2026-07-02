--- Request editor pane for postmanlady.nvim.
---
--- Owns the editable request buffer, which holds a request as the stacked form
--- defined by |postmanlady.ui.form| (method/URL line plus Query Params, Headers,
--- Auth and Body sections). The editor renders a request into the form and
--- parses the current contents back into a request model on demand.

local Request = require('postmanlady.request')
local Form = require('postmanlady.ui.form')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

--- Namespace for the inline method lint extmark.
local lint_ns = vim.api.nvim_create_namespace('postmanlady.editor.lint')

--- Set the editor pane winbar to reflect a request's context. A non-standard
--- method is shown with a warning-coloured badge.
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
  local badge_name = Request.is_standard_method(method)
      and (highlight.method_group(method) .. 'Badge')
    or 'WarnBadge'
  local badge = highlight.group(badge_name)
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

--- Update the inline lint: flag a non-standard HTTP method on the request line
--- with an extmark (underlined token + end-of-line note), or clear it.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
local function lint(state, request)
  local buf = state.bufs.editor
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, lint_ns, 0, -1)
  if Request.is_standard_method(request.method) then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local idx = Request.request_line_index(lines)
  if not idx then
    return
  end

  -- The offending method is the first token of the request line; find its byte
  -- span by hand so we can underline exactly what was typed.
  local line = lines[idx]
  local first = 1
  while first <= #line and (line:sub(first, first) == ' ' or line:sub(first, first) == '\t') do
    first = first + 1
  end
  local last = first
  while last <= #line and line:sub(last, last) ~= ' ' and line:sub(last, last) ~= '\t' do
    last = last + 1
  end
  if last <= first then
    return
  end

  vim.api.nvim_buf_set_extmark(buf, lint_ns, idx - 1, first - 1, {
    end_col = last - 1,
    hl_group = highlight.group('Warn'),
    virt_text = { { '  ⚠ non-standard HTTP method', highlight.group('Warn') } },
    virt_text_pos = 'eol',
  })
end

--- Refresh the editor chrome (winbar + inline lint) for a request.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
local function refresh(state, request)
  set_winbar(state, request)
  lint(state, request)
end

--- Load a request into the editor buffer.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
function M.load(state, request)
  state.current_request = request
  local buf = state.bufs.editor
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, Form.render(request))
  refresh(state, request)

  -- Live-update the winbar badge and inline lint as the request is edited.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = buf,
    group = vim.api.nvim_create_augroup('PostmanLadyEditor' .. buf, { clear = true }),
    callback = function()
      refresh(state, Form.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
    end,
  })
end

--- Parse the current editor buffer contents into a request model.
---@param state postmanlady.ui.State
---@return postmanlady.Request
function M.current(state)
  local lines = vim.api.nvim_buf_get_lines(state.bufs.editor, 0, -1, false)
  local request = Form.parse(lines)
  -- Preserve the name of the loaded request if the buffer did not specify one.
  if (not request.name or request.name == '') and state.current_request then
    request.name = state.current_request.name
  end
  state.current_request = request
  return request
end

return M
