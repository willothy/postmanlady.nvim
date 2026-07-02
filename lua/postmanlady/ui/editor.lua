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

--- Section-header prefix; these lines are structural chrome, not editable.
local SECTION_PREFIX = '▎'

--- Whether a line is a section header (form chrome).
---@param line string?
---@return boolean
local function is_section(line)
  return line ~= nil and vim.trim(line):sub(1, #SECTION_PREFIX) == SECTION_PREFIX
end

--- Find the nearest editable (non-section) line from `from`, searching in
--- `dir` first, then the opposite direction. Returns nil if none exist.
---@param lines string[]
---@param from integer 1-based line to search out from.
---@param dir 1|-1
---@return integer?
local function seek_editable(lines, from, dir)
  for _, step in ipairs({ dir, -dir }) do
    local i = from + step
    while i >= 1 and i <= #lines do
      if not is_section(lines[i]) then
        return i
      end
      i = i + step
    end
  end
  return nil
end

--- 1-based line numbers of every section header in the buffer.
---@param buf integer
---@return integer[]
local function section_lines(buf)
  local result = {}
  for index, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if is_section(line) then
      table.insert(result, index)
    end
  end
  return result
end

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

  local group = vim.api.nvim_create_augroup('PostmanLadyEditor' .. buf, { clear = true })

  -- Live-update the winbar badge and inline lint as the request is edited.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = buf,
    group = group,
    callback = function()
      refresh(state, Form.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
    end,
  })

  -- Keep the cursor off section-header lines: they are structural chrome, so
  -- landing on one bumps to the nearest editable line in the direction of
  -- travel — the cursor snaps between sections rather than resting on a header.
  state.editor_cursor_line = 1
  vim.api.nvim_create_autocmd('CursorMoved', {
    buffer = buf,
    group = group,
    callback = function()
      local win = state.wins.editor
      if not vim.api.nvim_win_is_valid(win) then
        return
      end
      local pos = vim.api.nvim_win_get_cursor(win)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      if is_section(lines[pos[1]]) then
        local dir = pos[1] >= (state.editor_cursor_line or pos[1]) and 1 or -1
        local target = seek_editable(lines, pos[1], dir)
        if target then
          local col = math.min(pos[2], math.max(0, #lines[target]))
          vim.api.nvim_win_set_cursor(win, { target, col })
          pos[1] = target
        end
      end
      state.editor_cursor_line = pos[1]
    end,
  })
end

--- Move the cursor to the first field of an adjacent form section.
---@param state postmanlady.ui.State
---@param dir 1|-1 1 for the next section, -1 for the previous.
function M.jump_section(state, dir)
  local win = state.wins.editor
  local buf = state.bufs.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local current = vim.api.nvim_win_get_cursor(win)[1]
  local headers = section_lines(buf)
  local target
  if dir == 1 then
    for _, line in ipairs(headers) do
      if line > current then
        target = line
        break
      end
    end
  else
    -- The header starting the section at or before the cursor, then the one
    -- before it, so `prev` from within a section goes to the previous section.
    local current_header
    for _, line in ipairs(headers) do
      if line <= current then
        current_header = line
      end
    end
    for _, line in ipairs(headers) do
      if current_header and line < current_header then
        target = line
      end
    end
  end
  if target then
    local total = vim.api.nvim_buf_line_count(buf)
    vim.api.nvim_win_set_cursor(win, { math.min(target + 1, total), 0 })
  end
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
