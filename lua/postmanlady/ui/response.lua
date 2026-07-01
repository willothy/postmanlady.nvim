--- Response viewer pane for postmanlady.nvim.
---
--- Renders a normalised |postmanlady.http.Response|, an in-flight indicator, or
--- an error into the response buffer, and reflects a one-line status summary in
--- the pane's winbar.

local Canvas = require('postmanlady.ui.render')
local highlight = require('postmanlady.highlight')
local json = require('postmanlady.json')
local config = require('postmanlady.config')

local M = {}

local ns = vim.api.nvim_create_namespace('postmanlady.response')

--- Left accent bar drawn before section titles.
local ACCENT_BAR = '▎'

--- Braille spinner frames for the in-flight indicator.
local SPINNER_FRAMES = { '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' }

--- Stop and dispose of a state's spinner timer, if any.
---@param state postmanlady.ui.State
local function stop_spinner(state)
  if state.spinner then
    state.spinner:stop()
    if not state.spinner:is_closing() then
      state.spinner:close()
    end
    state.spinner = nil
  end
end

--- Public alias so the orchestrator can stop the spinner on close.
M.stop_spinner = stop_spinner

--- Fallback reason phrases for common status codes (HTTP/2 status lines carry
--- no reason phrase).
local reasons = {
  [200] = 'OK',
  [201] = 'Created',
  [202] = 'Accepted',
  [204] = 'No Content',
  [301] = 'Moved Permanently',
  [302] = 'Found',
  [304] = 'Not Modified',
  [307] = 'Temporary Redirect',
  [308] = 'Permanent Redirect',
  [400] = 'Bad Request',
  [401] = 'Unauthorized',
  [403] = 'Forbidden',
  [404] = 'Not Found',
  [405] = 'Method Not Allowed',
  [409] = 'Conflict',
  [422] = 'Unprocessable Entity',
  [429] = 'Too Many Requests',
  [500] = 'Internal Server Error',
  [502] = 'Bad Gateway',
  [503] = 'Service Unavailable',
  [504] = 'Gateway Timeout',
}

--- Short highlight name for a status code's class.
---@param status integer
---@return string
local function status_hl(status)
  if status >= 500 then
    return 'StatusServerError'
  elseif status >= 400 then
    return 'StatusClientError'
  elseif status >= 300 then
    return 'StatusRedirect'
  elseif status >= 200 then
    return 'StatusOk'
  end
  return 'Meta'
end

--- Human-readable reason phrase for a status code.
---@param response postmanlady.http.Response
---@return string
local function reason_for(response)
  if response.reason and response.reason ~= '' then
    return response.reason
  end
  return reasons[response.status] or ''
end

--- Format a byte count compactly.
---@param bytes integer
---@return string
local function human_size(bytes)
  if bytes < 1024 then
    return ('%d B'):format(bytes)
  elseif bytes < 1024 * 1024 then
    return ('%.1f KB'):format(bytes / 1024)
  end
  return ('%.1f MB'):format(bytes / (1024 * 1024))
end

--- Set the response pane winbar from a list of chunks.
---@param win integer
---@param chunks postmanlady.ui.Chunk[]
local function set_winbar(win, chunks)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local parts = {}
  for _, chunk in ipairs(chunks) do
    local text = chunk[1]:gsub('%%', '%%%%')
    if chunk[2] then
      table.insert(parts, ('%%#%s#%s%%*'):format(highlight.group(chunk[2]), text))
    else
      table.insert(parts, text)
    end
  end
  vim.wo[win].winbar = table.concat(parts)
end

--- Prepare the body for display, pretty-printing JSON when configured.
---@param response postmanlady.http.Response
---@return string[] lines
local function body_lines(response)
  local body = response.body or ''
  if body == '' then
    return { '' }
  end
  if config.get().ui.pretty_print and response.headers:content_type() == 'application/json' then
    body = json.prettify(body)
  end
  return vim.split(body, '\n', { plain = true })
end

--- Render the initial welcome/hint screen.
---@param state postmanlady.ui.State
function M.render_welcome(state)
  set_winbar(state.wins.response, { { ' Response ', 'Title' } })
  local canvas = Canvas.new()
  canvas:blank()
  canvas:line({ { '  Edit the request on the left, then send it.', 'Meta' } })
  canvas:blank()
  canvas:line({ { '  The response appears here: status, headers and body.', 'Meta' } })
  canvas:flush(state.bufs.response, ns)
end

--- Render an animated in-flight indicator until the response arrives.
---@param state postmanlady.ui.State
function M.render_loading(state)
  stop_spinner(state)
  local frame = 1
  local start = vim.uv.hrtime()

  local function paint()
    if not vim.api.nvim_buf_is_valid(state.bufs.response) then
      stop_spinner(state)
      return
    end
    local glyph = SPINNER_FRAMES[frame]
    frame = frame % #SPINNER_FRAMES + 1
    local elapsed = (vim.uv.hrtime() - start) / 1e6

    set_winbar(state.wins.response, { { ' ' .. glyph .. '  Sending… ', 'Accent' } })
    local canvas = Canvas.new()
    canvas:blank()
    canvas:line({
      { '  ' .. glyph .. '  ', 'Accent' },
      { 'Sending request…', 'Title' },
      { ('   %d ms'):format(math.floor(elapsed)), 'Meta' },
    })
    canvas:flush(state.bufs.response, ns)
  end

  paint()
  local timer = vim.uv.new_timer()
  state.spinner = timer
  timer:start(90, 90, vim.schedule_wrap(paint))
end

--- Render an error message.
---@param state postmanlady.ui.State
---@param message string
function M.render_error(state, message)
  stop_spinner(state)
  set_winbar(state.wins.response, { { '  Error ', 'StatusServerError' } })
  local canvas = Canvas.new()
  canvas:blank()
  canvas:line({ { '  Request failed', 'StatusServerError' } })
  canvas:blank()
  for _, line in ipairs(vim.split(message, '\n', { plain = true })) do
    canvas:line({ { '  ' .. line, 'Meta' } })
  end
  canvas:flush(state.bufs.response, ns)
end

--- Render a completed response.
---@param state postmanlady.ui.State
---@param response postmanlady.http.Response
function M.render(state, response)
  stop_spinner(state)
  local hl = status_hl(response.status)
  local status_text = response.status > 0 and tostring(response.status) or '—'
  local reason = reason_for(response)

  local summary = {
    { ' ' .. status_text .. (reason ~= '' and (' ' .. reason) or '') .. ' ', hl },
    { '  ', 'Meta' },
    { ('%d ms'):format(math.floor(response.time_ms + 0.5)), 'Meta' },
    { '  ·  ', 'Meta' },
    { human_size(response.size), 'Meta' },
  }
  if response.http_version then
    vim.list_extend(summary, { { '  ·  ', 'Meta' }, { 'HTTP/' .. response.http_version, 'Meta' } })
  end
  if response.backend == 'net' then
    vim.list_extend(summary, { { '  ·  ', 'Meta' }, { 'net backend (body only)', 'Meta' } })
  end
  set_winbar(state.wins.response, summary)

  local canvas = Canvas.new()
  local function section(title)
    canvas:line({ { ' ' .. ACCENT_BAR .. ' ', 'Accent' }, { title, 'Title' } })
  end

  -- Status badge line.
  canvas:blank()
  local meta = { ('%d ms'):format(math.floor(response.time_ms + 0.5)), human_size(response.size) }
  if response.http_version then
    table.insert(meta, 'HTTP/' .. response.http_version)
  end
  canvas:line({
    { '  ', 'Meta' },
    { ' ' .. status_text .. ' ', hl .. 'Badge' },
    { reason ~= '' and (' ' .. reason) or '', hl },
    { '   ' .. table.concat(meta, '  ·  '), 'Meta' },
  })
  canvas:blank()

  section('Request')
  canvas:line({ { '   ' .. (response.url or ''), 'Url' } })
  canvas:blank()

  section('Headers')
  if #response.headers.entries == 0 then
    canvas:line({ { '     (none reported by this backend)', 'Meta' } })
  else
    for _, entry in ipairs(response.headers.entries) do
      canvas:line({
        { '   ' .. entry.name, 'Header' },
        { ': ', 'Meta' },
        { entry.value },
      })
    end
  end
  canvas:blank()

  section('Body')
  local body = body_lines(response)
  if #body == 1 and body[1] == '' then
    canvas:line({ { '     (empty)', 'Meta' } })
  else
    for _, line in ipairs(body) do
      canvas:raw('   ' .. line)
    end
  end

  canvas:flush(state.bufs.response, ns)
end

return M
