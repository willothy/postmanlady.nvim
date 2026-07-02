--- Stacked request form model for postmanlady.nvim.
---
--- Decomposes a |postmanlady.Request| into the editable rows of each form
--- section (Query Params, Headers, Auth, Body) and reassembles a request from
--- them. The section *headers* are not part of this model — the editor renders
--- them as non-editable virtual lines and tracks section boundaries with
--- extmarks (see |postmanlady.ui.editor|); this module only deals with the
--- editable content of each section.
---
--- Query params are a view of the URL's query string (percent-encoded
--- round-trip) and Auth is a view of the `Authorization` header (Bearer and
--- Basic), so the underlying model stays a plain Request. The parser is
--- hand-written (no patterns).

local Request = require('postmanlady.request')

local M = {}

--- Ordered section descriptors. `verbatim` sections (the body) keep their text
--- exactly; others are trimmed, line-oriented `key/value` rows.
M.sections = {
  { key = 'params', title = 'Query Params' },
  { key = 'headers', title = 'Headers' },
  { key = 'auth', title = 'Auth' },
  { key = 'body', title = 'Body', verbatim = true },
}

--- Unreserved URL characters that never need percent-encoding (RFC 3986).
local function is_unreserved(byte)
  return (byte >= 48 and byte <= 57) -- 0-9
    or (byte >= 65 and byte <= 90) -- A-Z
    or (byte >= 97 and byte <= 122) -- a-z
    or byte == 45 -- -
    or byte == 46 -- .
    or byte == 95 -- _
    or byte == 126 -- ~
end

--- Percent-encode a query component, encoding everything but unreserved bytes.
---@param str string
---@return string
local function percent_encode(str)
  local out = {}
  for i = 1, #str do
    local byte = str:byte(i)
    if is_unreserved(byte) then
      out[#out + 1] = string.char(byte)
    else
      out[#out + 1] = ('%%%02X'):format(byte)
    end
  end
  return table.concat(out)
end

--- Percent-decode a query component (`%XX` escapes and `+` as space).
---@param str string
---@return string
local function percent_decode(str)
  local out = {}
  local i = 1
  local len = #str
  while i <= len do
    local c = str:sub(i, i)
    if c == '%' and i + 2 <= len then
      local byte = tonumber(str:sub(i + 1, i + 2), 16)
      if byte then
        out[#out + 1] = string.char(byte)
        i = i + 3
      else
        out[#out + 1] = c
        i = i + 1
      end
    elseif c == '+' then
      out[#out + 1] = ' '
      i = i + 1
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

--- Split a string on the first occurrence of a single-character separator,
--- trimming both sides. Returns nil if the separator is absent.
---@param line string
---@param sep string
---@return string? key
---@return string value
local function split_first(line, sep)
  local at = line:find(sep, 1, true)
  if not at then
    return nil, ''
  end
  return vim.trim(line:sub(1, at - 1)), vim.trim(line:sub(at + #sep))
end

--- Split a URL into its base (everything before `?`) and query string.
---@param url string
---@return string base
---@return string query
local function split_url(url)
  local at = url:find('?', 1, true)
  if not at then
    return url, ''
  end
  return url:sub(1, at - 1), url:sub(at + 1)
end

--- Parse a query string into an ordered list of key/value pairs.
---@param query string
---@return { key: string, value: string }[]
local function parse_query(query)
  local params = {}
  if query == '' then
    return params
  end
  for _, pair in ipairs(vim.split(query, '&', { plain = true })) do
    if pair ~= '' then
      local eq = pair:find('=', 1, true)
      local key = eq and pair:sub(1, eq - 1) or pair
      local value = eq and pair:sub(eq + 1) or ''
      if key ~= '' then
        table.insert(params, { key = percent_decode(key), value = percent_decode(value) })
      end
    end
  end
  return params
end

--- Build a query string from key/value pairs.
---@param params { key: string, value: string }[]
---@return string
local function build_query(params)
  local parts = {}
  for _, param in ipairs(params) do
    parts[#parts + 1] = percent_encode(param.key) .. '=' .. percent_encode(param.value)
  end
  return table.concat(parts, '&')
end

--- Find a header value by case-insensitive name.
---@param headers { name: string, value: string }[]
---@param name string
---@return string?
local function header_value(headers, name)
  local lower = name:lower()
  for _, header in ipairs(headers) do
    if header.name:lower() == lower then
      return header.value
    end
  end
  return nil
end

--- Interpret an Authorization header value as an auth section, or nil if it is
--- not a recognised scheme.
---@param value string
---@return { type: string, token?: string, username?: string, password?: string }?
local function detect_auth(value)
  if value:sub(1, 7):lower() == 'bearer ' then
    return { type = 'bearer', token = vim.trim(value:sub(8)) }
  end
  if value:sub(1, 6):lower() == 'basic ' then
    local ok, decoded = pcall(vim.base64.decode, vim.trim(value:sub(7)))
    if ok and decoded then
      local user, pass = split_first(decoded, ':')
      if user ~= nil then
        return { type = 'basic', username = user, password = pass }
      end
    end
  end
  return nil
end

--- Parse a request line (`METHOD URL` or just `URL`).
---@param line string
---@return string method
---@return string url
local function parse_request_line(line)
  local ws
  for k = 1, #line do
    local c = line:sub(k, k)
    if c == ' ' or c == '\t' then
      ws = k
      break
    end
  end
  local first = ws and line:sub(1, ws - 1) or line
  if ws and Request.is_word_method(first) then
    return first:upper(), vim.trim(line:sub(ws + 1))
  end
  return 'GET', line
end

--- The editable content of a request, split into per-section row lists.
---@class postmanlady.ui.form.Content
---@field line string The request line (`METHOD URL`).
---@field params string[] `key = value` rows.
---@field headers string[] `Key: Value` rows.
---@field auth string[] Auth field rows (`Type:` and its fields).
---@field body string[] Verbatim body lines.

--- Decompose a request into editable per-section rows.
---@param request postmanlady.Request
---@return postmanlady.ui.form.Content
function M.to_content(request)
  local base, query = split_url(request.url or '')

  -- Split the Authorization header out into the Auth section when recognised.
  local auth = { type = 'none' }
  local headers = {}
  for _, header in ipairs(request.headers or {}) do
    local detected = header.name:lower() == 'authorization'
        and auth.type == 'none'
        and detect_auth(header.value)
      or nil
    if detected then
      auth = detected
    else
      table.insert(headers, header)
    end
  end

  local param_pairs = parse_query(query)
  local param_width = 0
  for _, param in ipairs(param_pairs) do
    param_width = math.max(param_width, #param.key)
  end
  local params = {}
  for _, param in ipairs(param_pairs) do
    params[#params + 1] = param.key
      .. string.rep(' ', param_width - #param.key)
      .. ' = '
      .. param.value
  end

  local header_rows = {}
  local width = 0
  for _, header in ipairs(headers) do
    width = math.max(width, #header.name)
  end
  for _, header in ipairs(headers) do
    header_rows[#header_rows + 1] = header.name
      .. string.rep(' ', width - #header.name)
      .. ' : '
      .. header.value
  end

  local auth_rows = { 'Type: ' .. auth.type }
  if auth.type == 'bearer' then
    auth_rows[#auth_rows + 1] = 'Token: ' .. (auth.token or '')
  elseif auth.type == 'basic' then
    auth_rows[#auth_rows + 1] = 'Username: ' .. (auth.username or '')
    auth_rows[#auth_rows + 1] = 'Password: ' .. (auth.password or '')
  end

  local body = (request.body and request.body ~= '')
      and vim.split(request.body, '\n', { plain = true })
    or {}

  return {
    line = request.method .. '  ' .. base,
    params = params,
    headers = header_rows,
    auth = auth_rows,
    body = body,
  }
end

--- The body-type hint shown in the Body section title.
---@param request postmanlady.Request
---@return string?
function M.body_type(request)
  local content_type = header_value(request.headers or {}, 'content-type')
  if content_type and content_type:find('json', 1, true) then
    return 'json'
  elseif request.body and request.body ~= '' then
    return 'text'
  end
  return nil
end

--- Parse rows for a `key`/`value` section on the given separator, skipping
--- blank and `#`-commented rows.
---@param rows string[]
---@param sep string
---@param on { [1]: string, [2]: string } Field names for the pair, e.g. {'key','value'}.
---@return table[]
local function parse_pairs(rows, sep, on)
  local out = {}
  for _, row in ipairs(rows) do
    local trimmed = vim.trim(row)
    if trimmed ~= '' and trimmed:sub(1, 1) ~= '#' then
      local key, value = split_first(trimmed, sep)
      if key == nil then
        key = trimmed
      end
      if key ~= '' then
        out[#out + 1] = { [on[1]] = key, [on[2]] = value }
      end
    end
  end
  return out
end

--- Reassemble a request from per-section editable rows.
---@param content postmanlady.ui.form.Content
---@return postmanlady.Request
function M.from_content(content)
  local method, url = parse_request_line(vim.trim(content.line or ''))

  local params = parse_pairs(content.params or {}, '=', { 'key', 'value' })
  local headers = parse_pairs(content.headers or {}, ':', { 'name', 'value' })

  local auth = { type = 'none' }
  for _, row in ipairs(content.auth or {}) do
    local trimmed = vim.trim(row)
    if trimmed ~= '' and trimmed:sub(1, 1) ~= '#' then
      local key, value = split_first(trimmed, ':')
      if key then
        key = key:lower()
        if key == 'type' then
          auth.type = value:lower()
        elseif key == 'token' then
          auth.token = value
        elseif key == 'username' then
          auth.username = value
        elseif key == 'password' then
          auth.password = value
        end
      end
    end
  end

  local body_lines = vim.deepcopy(content.body or {})
  while #body_lines > 0 and vim.trim(body_lines[1]) == '' do
    table.remove(body_lines, 1)
  end
  while #body_lines > 0 and vim.trim(body_lines[#body_lines]) == '' do
    table.remove(body_lines)
  end

  -- Fold any query typed into the URL into the params, then rebuild the URL.
  local base, query = split_url(url)
  vim.list_extend(params, parse_query(query))
  local qs = build_query(params)
  local final_url = qs ~= '' and (base .. '?' .. qs) or base

  -- Fold the Auth section back into an Authorization header.
  if auth.type == 'bearer' and auth.token and auth.token ~= '' then
    table.insert(headers, { name = 'Authorization', value = 'Bearer ' .. auth.token })
  elseif auth.type == 'basic' and ((auth.username or '') ~= '' or (auth.password or '') ~= '') then
    local encoded = vim.base64.encode((auth.username or '') .. ':' .. (auth.password or ''))
    table.insert(headers, { name = 'Authorization', value = 'Basic ' .. encoded })
  end

  return Request.new({
    method = method,
    url = final_url,
    headers = headers,
    body = table.concat(body_lines, '\n'),
  })
end

return M
