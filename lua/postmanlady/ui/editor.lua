--- Request editor pane for postmanlady.nvim.
---
--- Renders a |postmanlady.Request| as a structured stacked form: a method/URL
--- line followed by the Query Params, Headers, Auth and Body sections, each
--- introduced by a real `─ Title ─` delimiter line. Because the delimiters are
--- real lines, section boundaries are unambiguous (content can never leak into
--- the wrong section) and parsing just splits on them. The delimiters are made
--- non-editable by snapping the cursor off them.
---
--- Editing is form-like: `o`/`O` insert a row pre-filled with the section's
--- separator (`Key: ` / `key = `) and drop you at the key; `<Tab>` jumps from
--- key to value; and leaving insert re-normalises and column-aligns the form.
--- Malformed rows are flagged inline.

local Request = require('postmanlady.request')
local Form = require('postmanlady.ui.form')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

--- Namespace for inline lint extmarks (method + malformed rows).
local lint_ns = vim.api.nvim_create_namespace('postmanlady.editor.lint')

--- Indentation of editable rows in non-verbatim sections.
local INDENT = '  '

--- Character used to draw section delimiter lines.
local RULE = '─'

--- The key/value separator for a section, or nil for free-form sections.
---@param key string
---@return string?
local function separator(key)
  if key == 'params' then
    return '='
  elseif key == 'headers' then
    return ':'
  end
  return nil
end

--- Whether a line is a section delimiter.
---@param line string?
---@return boolean
local function is_header(line)
  return line ~= nil and line:sub(1, #RULE) == RULE
end

--- Editable width available in the editor window.
---@param state postmanlady.ui.State
---@return integer
local function editor_width(state)
  local win = state.wins.editor
  if vim.api.nvim_win_is_valid(win) then
    return math.max(20, vim.api.nvim_win_get_width(win) - 1)
  end
  return 40
end

--- Render a section delimiter line filling `width`.
---@param title string
---@param width integer
---@return string
local function header_line(title, width)
  local prefix = RULE .. ' ' .. title .. ' '
  local fill = math.max(0, width - vim.fn.strdisplaywidth(prefix))
  return prefix .. RULE:rep(fill)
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

--- 1-based line numbers of the section delimiter lines, in order.
---@param lines string[]
---@return integer[]
local function header_rows(lines)
  local rows = {}
  for index, line in ipairs(lines) do
    if is_header(line) then
      rows[#rows + 1] = index
    end
  end
  return rows
end

--- Build the buffer lines for a request, returning the lines and the 1-based
--- first-content row of each section (by key).
---@param state postmanlady.ui.State
---@param request postmanlady.Request
---@return string[] lines
---@return table<string, integer> starts
local function render_lines(state, request)
  local content = Form.to_content(request)
  local width = editor_width(state)
  local lines = { content.line }
  local starts = {}
  for _, desc in ipairs(Form.sections) do
    lines[#lines + 1] = header_line(section_title(desc, request), width)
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
  return lines, starts
end

--- Parse the buffer into a request by splitting on the delimiter lines.
---@param state postmanlady.ui.State
---@return postmanlady.Request
local function parse_buffer(state)
  local lines = vim.api.nvim_buf_get_lines(state.bufs.editor, 0, -1, false)
  local headers = header_rows(lines)
  local content = { line = lines[1] or '' }
  for index, desc in ipairs(Form.sections) do
    local rows = {}
    local header = headers[index]
    if header then
      local from = header + 1
      local to = headers[index + 1] and (headers[index + 1] - 1) or #lines
      for row = from, to do
        rows[#rows + 1] = lines[row]
      end
    end
    content[desc.key] = rows
  end
  return Form.from_content(content)
end

--- Set the editor pane winbar to reflect a request's context.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
local function set_winbar(state, request)
  local win = state.wins.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local icons = config.get().ui.icons
  local method = request.method or 'GET'
  local badge_name = Request.is_standard_method(method)
      and (highlight.method_group(method) .. 'Badge')
    or 'WarnBadge'
  local badge = highlight.group(badge_name)
  local title = highlight.group('Title')
  local meta = highlight.group('Meta')

  local name = request.name and request.name ~= '' and request.name or (icons.request .. ' Request')
  local context = state.current_collection and (' — ' .. state.current_collection)
    or ' — scratch'

  vim.wo[win].winbar = table.concat({
    ('%%#%s# %s %%*'):format(badge, method),
    (' %%#%s#%s%%*'):format(title, name),
    ('%%#%s#%s%%*'):format(meta, context),
  })
end

--- Add a warn extmark underlining a line range with an end-of-line note.
---@param buf integer
---@param row integer 0-based line.
---@param from integer 0-based start col.
---@param to integer 0-based end col.
---@param note string
local function warn_mark(buf, row, from, to, note)
  vim.api.nvim_buf_set_extmark(buf, lint_ns, row, from, {
    end_col = to,
    hl_group = highlight.group('Warn'),
    virt_text = { { '  ⚠ ' .. note, highlight.group('Warn') } },
    virt_text_pos = 'eol',
  })
end

--- Inline validation: flag a non-standard method and malformed key/value rows.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
local function lint(state, request)
  local buf = state.bufs.editor
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, lint_ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)

  -- Non-standard HTTP method: underline the method token on the request line.
  if not Request.is_standard_method(request.method) then
    local line = lines[1] or ''
    local first = line:find('%S')
    if first then
      local last = line:find('%s', first) or (#line + 1)
      warn_mark(buf, 0, first - 1, last - 1, 'non-standard HTTP method')
    end
  end

  -- Malformed rows: a key/value row missing its separator or its key.
  local headers = header_rows(lines)
  for index, desc in ipairs(Form.sections) do
    local sep = separator(desc.key)
    local header = headers[index]
    if sep and header then
      local to = headers[index + 1] and (headers[index + 1] - 1) or #lines
      for row = header + 1, to do
        local text = vim.trim(lines[row] or '')
        if text ~= '' and text:sub(1, 1) ~= '#' then
          local at = text:find(sep, 1, true)
          if not at then
            warn_mark(buf, row - 1, 0, #lines[row], ('missing %q separator'):format(sep))
          elseif vim.trim(text:sub(1, at - 1)) == '' then
            warn_mark(buf, row - 1, 0, #lines[row], 'missing key')
          end
        end
      end
    end
  end
end

--- Refresh the editor chrome (winbar + inline lint) for a request.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
local function refresh(state, request)
  set_winbar(state, request)
  lint(state, request)
end

--- The (section index, offset-within-section) of a buffer row. Section index 0
--- is the request-line region above the first delimiter.
---@param lines string[]
---@param row integer 1-based.
---@return integer section_index
---@return integer offset
local function locate(lines, row)
  local headers = header_rows(lines)
  if not headers[1] or row < headers[1] then
    return 0, row - 1
  end
  for index = #headers, 1, -1 do
    if row > headers[index] then
      return index, row - (headers[index] + 1)
    end
  end
  return 0, row - 1
end

--- Re-render the form from the parsed buffer, normalising and column-aligning
--- it, and restore the cursor to the same field. Runs on leaving insert.
---@param state postmanlady.ui.State
local function reconcile(state)
  local buf = state.bufs.editor
  local win = state.wins.editor
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local cursor = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_cursor(win) or { 1, 0 }
  local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local section_index, offset = locate(before, cursor[1])

  local request = parse_buffer(state)
  state.current_request = request
  local lines, starts = render_lines(state, request)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  refresh(state, request)

  if vim.api.nvim_win_is_valid(win) then
    local target = 1 + offset
    if section_index > 0 then
      target = (starts[Form.sections[section_index].key] or 2) + offset
    end
    target = math.max(1, math.min(target, #lines))
    if is_header(lines[target]) then
      target = math.min(target + 1, #lines)
    end
    pcall(vim.api.nvim_win_set_cursor, win, { target, math.min(cursor[2], #(lines[target] or '')) })
  end
end

--- Load a request into the editor buffer.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
function M.load(state, request)
  state.current_request = request
  local buf = state.bufs.editor
  vim.bo[buf].modifiable = true
  local lines = render_lines(state, request)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  refresh(state, request)

  local group = vim.api.nvim_create_augroup('PostmanLadyEditor' .. buf, { clear = true })

  -- Live winbar + lint as the request is edited (no buffer edits here).
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    buffer = buf,
    group = group,
    callback = function()
      refresh(state, parse_buffer(state))
    end,
  })

  -- Normalise and align when leaving insert mode.
  vim.api.nvim_create_autocmd('InsertLeave', {
    buffer = buf,
    group = group,
    callback = function()
      reconcile(state)
    end,
  })

  -- Keep the cursor off the (non-editable) delimiter lines.
  vim.api.nvim_create_autocmd('CursorMoved', {
    buffer = buf,
    group = group,
    callback = function()
      local win = state.wins.editor
      if not vim.api.nvim_win_is_valid(win) then
        return
      end
      local pos = vim.api.nvim_win_get_cursor(win)
      local buffer_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      if is_header(buffer_lines[pos[1]]) then
        local dir = pos[1] >= (state.editor_cursor_line or pos[1]) and 1 or -1
        local target = pos[1] + dir
        while buffer_lines[target] and is_header(buffer_lines[target]) do
          target = target + dir
        end
        if buffer_lines[target] then
          vim.api.nvim_win_set_cursor(win, { target, pos[2] })
          pos[1] = target
        end
      end
      state.editor_cursor_line = pos[1]
    end,
  })
end

--- The section descriptor and 1-based content start for the cursor's section.
---@param state postmanlady.ui.State
---@return { key: string, title: string, verbatim?: boolean }? desc
local function cursor_section(state)
  local lines = vim.api.nvim_buf_get_lines(state.bufs.editor, 0, -1, false)
  local index = select(1, locate(lines, vim.api.nvim_win_get_cursor(state.wins.editor)[1]))
  return index > 0 and Form.sections[index] or nil
end

--- Insert a new row in the current section. In key/value sections the row is
--- pre-filled with the separator and the cursor is placed at the key in insert
--- mode; elsewhere it behaves like a plain `o`/`O`.
---@param state postmanlady.ui.State
---@param above boolean
function M.add_row(state, above)
  local win = state.wins.editor
  local buf = state.bufs.editor
  local desc = cursor_section(state)
  local sep = desc and separator(desc.key)
  if not sep then
    vim.cmd('normal! ' .. (above and 'O' or 'o'))
    vim.cmd('startinsert!')
    return
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local at = above and (row - 1) or row
  vim.api.nvim_buf_set_lines(buf, at, at, false, { INDENT .. sep .. ' ' })
  vim.api.nvim_win_set_cursor(win, { at + 1, #INDENT })
  vim.cmd('startinsert')
end

--- In insert mode, jump the cursor from the key to the value (past the
--- separator) on the current row; a no-op elsewhere.
---@param state postmanlady.ui.State
function M.field_next(state)
  local win = state.wins.editor
  local line = vim.api.nvim_get_current_line()
  local at = line:find('[:=]')
  if at then
    local col = at -- 0-based position just after the separator
    if line:sub(at + 1, at + 1) == ' ' then
      col = at + 1
    end
    vim.api.nvim_win_set_cursor(win, { vim.api.nvim_win_get_cursor(win)[1], col })
  end
end

--- Move the cursor to the first field of an adjacent section.
---@param state postmanlady.ui.State
---@param dir 1|-1
function M.jump_section(state, dir)
  local win = state.wins.editor
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(state.bufs.editor, 0, -1, false)
  local headers = header_rows(lines)
  local current = vim.api.nvim_win_get_cursor(win)[1]

  local target
  if dir == 1 then
    for _, header in ipairs(headers) do
      if header + 1 > current then
        target = header + 1
        break
      end
    end
  else
    local current_start
    for _, header in ipairs(headers) do
      if header < current then
        current_start = header
      end
    end
    for _, header in ipairs(headers) do
      if current_start and header < current_start then
        target = header + 1
      end
    end
  end

  if target and lines[target] then
    vim.api.nvim_win_set_cursor(win, { target, math.min(#INDENT, #lines[target]) })
  end
end

--- Parse the current editor buffer contents into a request model.
---@param state postmanlady.ui.State
---@return postmanlady.Request
function M.current(state)
  local request = parse_buffer(state)
  if (not request.name or request.name == '') and state.current_request then
    request.name = state.current_request.name
  end
  state.current_request = request
  return request
end

return M
