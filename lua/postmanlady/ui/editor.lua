--- Request editor pane for postmanlady.nvim.
---
--- Owns the editable request buffer, which holds a request as a stacked form
--- (see |postmanlady.ui.form|): a method/URL line followed by the editable rows
--- of the Query Params, Headers, Auth and Body sections. The section *headers*
--- are rendered as non-editable virtual lines (extmark `virt_lines`) — they are
--- not buffer text, so the cursor can never reach or edit them — and each
--- section's start is tracked by an extmark so boundaries survive edits.

local Request = require('postmanlady.request')
local Form = require('postmanlady.ui.form')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

--- Namespace for the inline method lint extmark.
local lint_ns = vim.api.nvim_create_namespace('postmanlady.editor.lint')

--- Namespace for section boundary marks and their virtual-line headers.
local section_ns = vim.api.nvim_create_namespace('postmanlady.editor.sections')

--- Indentation for editable rows of non-verbatim sections.
local INDENT = '  '

--- Build the virtual lines rendered above a section: a blank spacer and the
--- accent-barred title.
---@param title string
---@return table
local function title_virt_lines(title)
  return {
    { { '', 'Normal' } },
    {
      { ' ', 'Normal' },
      { '▎ ', highlight.group('Accent') },
      { title, highlight.group('Title') },
    },
  }
end

--- Title shown for a section (the Body title includes its detected type).
---@param desc { key: string, title: string }
---@param request postmanlady.Request
---@return string
local function section_title(desc, request)
  if desc.key == 'body' then
    local body_type = Form.body_type(request)
    return body_type and ('Body  (' .. body_type .. ')') or 'Body'
  end
  return desc.title
end

--- The current start row (1-based) of each section, from its boundary mark.
---@param state postmanlady.ui.State
---@return integer[]
local function section_starts(state)
  local buf = state.bufs.editor
  local starts = {}
  for i, section in ipairs(state.editor_sections) do
    local pos = vim.api.nvim_buf_get_extmark_by_id(buf, section_ns, section.mark, {})
    starts[i] = (pos[1] or 0) + 1
  end
  return starts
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

  -- The request line is line 1; underline its first token (the typed method).
  local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ''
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

  vim.api.nvim_buf_set_extmark(buf, lint_ns, 0, first - 1, {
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

--- Parse the buffer into a request, using the section boundary marks to slice
--- rows into their sections.
---@param state postmanlady.ui.State
---@return postmanlady.Request
local function parse_buffer(state)
  local buf = state.bufs.editor
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local starts = section_starts(state)

  local content = { line = lines[1] or '' }
  for i, section in ipairs(state.editor_sections) do
    local from = starts[i]
    local to = (i < #state.editor_sections) and (starts[i + 1] - 1) or #lines
    local rows = {}
    for row = from, to do
      if lines[row] ~= nil then
        rows[#rows + 1] = lines[row]
      end
    end
    content[section.key] = rows
  end
  return Form.from_content(content)
end

--- Ensure every section keeps at least one editable row, so section headers
--- never stack and there is always a line to type on. Runs after edits.
---@param state postmanlady.ui.State
local function normalize(state)
  local buf = state.bufs.editor
  local win = state.wins.editor
  local starts = section_starts(state)
  local total = vim.api.nvim_buf_line_count(buf)
  local cursor = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_cursor(win) or nil

  local sections = state.editor_sections
  for i = #sections, 1, -1 do
    local from = starts[i]
    local to = (i < #sections) and (starts[i + 1] - 1) or total
    if to < from then
      -- Empty section: insert a placeholder row and re-anchor its mark to it.
      local placeholder = sections[i].verbatim and '' or INDENT
      vim.api.nvim_buf_set_lines(buf, from - 1, from - 1, false, { placeholder })
      vim.api.nvim_buf_set_extmark(buf, section_ns, from - 1, 0, {
        id = sections[i].mark,
        virt_lines = title_virt_lines(sections[i].title),
        virt_lines_above = true,
        right_gravity = true,
      })
      if cursor and cursor[1] >= from then
        cursor[1] = cursor[1] + 1
      end
    end
  end

  if cursor and vim.api.nvim_win_is_valid(win) then
    cursor[1] = math.min(cursor[1], vim.api.nvim_buf_line_count(buf))
    pcall(vim.api.nvim_win_set_cursor, win, cursor)
  end
end

--- Load a request into the editor buffer, rendering section headers as
--- non-editable virtual lines.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
function M.load(state, request)
  state.current_request = request
  local buf = state.bufs.editor
  local content = Form.to_content(request)

  -- Flatten the request line and each section's rows (placeholder if empty),
  -- recording each section's start row.
  local lines = { content.line }
  local starts = {}
  for _, desc in ipairs(Form.sections) do
    starts[desc.key] = #lines + 1
    local rows = content[desc.key]
    if #rows == 0 then
      lines[#lines + 1] = desc.verbatim and '' or INDENT
    else
      for _, row in ipairs(rows) do
        lines[#lines + 1] = desc.verbatim and row or (INDENT .. row)
      end
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  -- Anchor each section: a boundary mark carrying the virtual-line header.
  vim.api.nvim_buf_clear_namespace(buf, section_ns, 0, -1)
  state.editor_sections = {}
  for _, desc in ipairs(Form.sections) do
    local id = vim.api.nvim_buf_set_extmark(buf, section_ns, starts[desc.key] - 1, 0, {
      virt_lines = title_virt_lines(section_title(desc, request)),
      virt_lines_above = true,
      right_gravity = true,
    })
    state.editor_sections[#state.editor_sections + 1] = {
      key = desc.key,
      title = desc.title,
      verbatim = desc.verbatim,
      mark = id,
    }
  end

  refresh(state, request)

  local group = vim.api.nvim_create_augroup('PostmanLadyEditor' .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = buf,
    group = group,
    callback = function()
      normalize(state)
      refresh(state, parse_buffer(state))
    end,
  })
end

--- Move the cursor to the first field of an adjacent form section.
---@param state postmanlady.ui.State
---@param dir 1|-1 1 for the next section, -1 for the previous.
function M.jump_section(state, dir)
  local win = state.wins.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local current = vim.api.nvim_win_get_cursor(win)[1]
  local starts = section_starts(state)
  table.sort(starts)

  local target
  if dir == 1 then
    for _, row in ipairs(starts) do
      if row > current then
        target = row
        break
      end
    end
  else
    local current_start
    for _, row in ipairs(starts) do
      if row <= current then
        current_start = row
      end
    end
    for _, row in ipairs(starts) do
      if current_start and row < current_start then
        target = row
      end
    end
  end

  if target then
    local line = vim.api.nvim_buf_get_lines(state.bufs.editor, target - 1, target, false)[1] or ''
    vim.api.nvim_win_set_cursor(win, { target, math.min(#INDENT, #line) })
  end
end

--- Parse the current editor buffer contents into a request model.
---@param state postmanlady.ui.State
---@return postmanlady.Request
function M.current(state)
  local request = parse_buffer(state)
  -- Preserve the loaded request's name (the form does not carry it).
  if (not request.name or request.name == '') and state.current_request then
    request.name = state.current_request.name
  end
  state.current_request = request
  return request
end

return M
