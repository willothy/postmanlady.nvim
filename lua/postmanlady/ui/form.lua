--- Stacked request form for postmanlady.nvim.
---
--- Renders a |postmanlady.Request| as an editable, Postman-style form and
--- parses it back. All sections are shown at once in one buffer:
---
---     POST  https://api.example.com/users
---
---     ▎ Query Params
---       active = true
---
---     ▎ Headers
---       Content-Type  : application/json
---
---     ▎ Auth
---       Type: bearer
---       Token: {{token}}
---
---     ▎ Body  (json)
---       { "name": "{{name}}" }
---
--- `render` and `parse` are inverse: query params are a view of the URL's query
--- string, and Auth is a view of the `Authorization` header, so the underlying
--- model stays a plain Request. The parser is hand-written (no patterns).

local Request = require('postmanlady.request')

local M = {}

--- Left accent bar prefixing section headers.
local ACCENT = '▎'

--- Ordered section definitions: the rendered title and the key parsed back.
local sections = {
  params = 'Query Params',
  headers = 'Headers',
  auth = 'Auth',
  body = 'Body',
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
      local hex = str:sub(i + 1, i + 2)
      local byte = tonumber(hex, 16)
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

--- Identify a section header line, returning its parsed key.
---@param trimmed string
---@return string? key One of the keys of `sections`, or nil.
local function section_key(trimmed)
  if trimmed:sub(1, #ACCENT) ~= ACCENT then
    return nil
  end
  local title = vim.trim(trimmed:sub(#ACCENT + 1))
  for key, name in pairs(sections) do
    if title:sub(1, #name) == name then
      return key
    end
  end
  return 'unknown'
end

--- Render a request as stacked-form buffer lines.
---@param request postmanlady.Request
---@return string[]
function M.render(request)
  local lines = {}
  local base, query = split_url(request.url or '')
  local params = parse_query(query)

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

  table.insert(lines, request.method .. '  ' .. base)
  table.insert(lines, '')

  table.insert(lines, ACCENT .. ' ' .. sections.params)
  if #params == 0 then
    table.insert(lines, '  # key = value')
  else
    for _, param in ipairs(params) do
      table.insert(lines, '  ' .. param.key .. ' = ' .. param.value)
    end
  end
  table.insert(lines, '')

  table.insert(lines, ACCENT .. ' ' .. sections.headers)
  if #headers == 0 then
    table.insert(lines, '  # Key: Value')
  else
    local width = 0
    for _, header in ipairs(headers) do
      width = math.max(width, #header.name)
    end
    for _, header in ipairs(headers) do
      table.insert(
        lines,
        '  ' .. header.name .. string.rep(' ', width - #header.name) .. ' : ' .. header.value
      )
    end
  end
  table.insert(lines, '')

  table.insert(lines, ACCENT .. ' ' .. sections.auth)
  table.insert(lines, '  Type: ' .. auth.type)
  if auth.type == 'bearer' then
    table.insert(lines, '  Token: ' .. (auth.token or ''))
  elseif auth.type == 'basic' then
    table.insert(lines, '  Username: ' .. (auth.username or ''))
    table.insert(lines, '  Password: ' .. (auth.password or ''))
  end
  table.insert(lines, '')

  local content_type = header_value(request.headers or {}, 'content-type')
  local body_type
  if content_type and content_type:find('json', 1, true) then
    body_type = 'json'
  elseif request.body and request.body ~= '' then
    body_type = 'text'
  end
  table.insert(
    lines,
    ACCENT .. ' ' .. sections.body .. (body_type and ('  (' .. body_type .. ')') or '')
  )
  if request.body and request.body ~= '' then
    vim.list_extend(lines, vim.split(request.body, '\n', { plain = true }))
  end

  return lines
end

--- Parse stacked-form buffer lines back into a canonical request.
---@param lines string[]
---@return postmanlady.Request
function M.parse(lines)
  local method, url = 'GET', ''
  local got_request_line = false
  local params, headers = {}, {}
  local auth = { type = 'none' }
  local body_lines = {}
  local section = 'preamble'

  -- Outside the body, blank lines and `#` comments carry no data.
  local function is_content(trimmed)
    return trimmed ~= '' and trimmed:sub(1, 1) ~= '#'
  end

  for _, raw in ipairs(lines) do
    local trimmed = vim.trim(raw)
    local key = section_key(trimmed)
    if key then
      section = key
    elseif section == 'body' then
      table.insert(body_lines, raw)
    elseif is_content(trimmed) then
      if not got_request_line then
        method, url = parse_request_line(trimmed)
        got_request_line = true
      elseif section == 'params' then
        local k, v = split_first(trimmed, '=')
        if k == nil then
          k = trimmed
        end
        if k ~= '' then
          table.insert(params, { key = k, value = v })
        end
      elseif section == 'headers' then
        local k, v = split_first(trimmed, ':')
        if k and k ~= '' then
          table.insert(headers, { name = k, value = v })
        end
      elseif section == 'auth' then
        local k, v = split_first(trimmed, ':')
        if k then
          k = k:lower()
          if k == 'type' then
            auth.type = v:lower()
          elseif k == 'token' then
            auth.token = v
          elseif k == 'username' then
            auth.username = v
          elseif k == 'password' then
            auth.password = v
          end
        end
      end
    end
  end

  -- Fold any query typed directly into the URL into the params list.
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

  while #body_lines > 0 and vim.trim(body_lines[1]) == '' do
    table.remove(body_lines, 1)
  end
  while #body_lines > 0 and vim.trim(body_lines[#body_lines]) == '' do
    table.remove(body_lines)
  end

  return Request.new({
    method = method,
    url = final_url,
    headers = headers,
    body = table.concat(body_lines, '\n'),
  })
end

return M
