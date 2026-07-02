--- Request model and buffer DSL for postmanlady.nvim.
---
--- A request is edited as plain text in a well-defined, hand-parsed format:
---
---     ### Optional request name
---     POST https://api.example.com/users?active=true
---     Content-Type: application/json
---     Authorization: Bearer {{token}}
---
---     { "name": "postmanlady" }
---
--- The first substantive line is the request line (`METHOD URL`, method
--- optional and defaulting to GET). Subsequent lines up to the first blank line
--- are `Key: Value` headers. Everything after the blank line is the body.
--- Lines beginning with `#` are comments; a leading `### text` line names the
--- request.

local http = require('postmanlady.http')
local environment = require('postmanlady.environment')

--- Set of recognised HTTP methods for request-line detection.
local method_set = {}
for _, method in ipairs(http.methods) do
  method_set[method] = true
end

---@class postmanlady.Request
---@field name? string Human-readable request name.
---@field method string HTTP method, upper-case.
---@field url string Request URL, possibly containing `{{variables}}`.
---@field headers { name: string, value: string }[] Ordered request headers.
---@field body string Request body (empty string when absent).
local Request = {}
Request.__index = Request

--- Construct a request.
---@param opts? { name?: string, method?: string, url?: string, headers?: { name: string, value: string }[], body?: string }
---@return postmanlady.Request
function Request.new(opts)
  opts = opts or {}
  return setmetatable({
    name = opts.name,
    method = (opts.method or 'GET'):upper(),
    url = opts.url or '',
    headers = opts.headers or {},
    body = opts.body or '',
  }, Request)
end

--- Whether a token is composed solely of ASCII letters, i.e. it looks like an
--- HTTP method (whether or not it is a standard one).
---@param token string
---@return boolean
function Request.is_word_method(token)
  if #token == 0 then
    return false
  end
  for k = 1, #token do
    local b = token:byte(k)
    local is_alpha = (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
    if not is_alpha then
      return false
    end
  end
  return true
end

--- Local alias for the request-line parser below.
local looks_like_method = Request.is_word_method

--- Whether a method is one of the standard HTTP methods postmanlady recognises.
---@param method string
---@return boolean
function Request.is_standard_method(method)
  return method_set[method:upper()] == true
end

--- Return the 1-based index of the request line — the first non-blank,
--- non-comment line — within buffer lines, or nil if there is none.
---@param lines string[]
---@return integer?
function Request.request_line_index(lines)
  for idx, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if trimmed ~= '' and trimmed:sub(1, 1) ~= '#' then
      return idx
    end
  end
  return nil
end

--- Parse a header line into a name/value pair, or nil if it is not a header.
---@param line string
---@return { name: string, value: string }?
local function parse_header(line)
  local colon = line:find(':', 1, true)
  if not colon then
    return nil
  end
  return {
    name = vim.trim(line:sub(1, colon - 1)),
    value = vim.trim(line:sub(colon + 1)),
  }
end

--- Parse buffer lines into a request.
---@param lines string[]
---@return postmanlady.Request
function Request.parse(lines)
  local req = Request.new()

  local i = 1
  local n = #lines

  -- Preamble: skip blank lines and comments, capturing an optional name.
  while i <= n do
    local line = lines[i]
    local trimmed = vim.trim(line)
    if trimmed == '' then
      i = i + 1
    elseif trimmed:sub(1, 3) == '###' then
      req.name = vim.trim(trimmed:sub(4))
      i = i + 1
    elseif trimmed:sub(1, 1) == '#' then
      i = i + 1
    else
      break
    end
  end

  -- Request line: `METHOD URL` or just `URL`. Split on the first run of
  -- whitespace by hand rather than with a pattern.
  if i <= n then
    local line = vim.trim(lines[i])
    local ws = nil
    for k = 1, #line do
      local c = line:sub(k, k)
      if c == ' ' or c == '\t' then
        ws = k
        break
      end
    end

    -- A word-like first token followed by more text is the method, even if it
    -- is not a standard one (e.g. a typo like `PUTS`). This keeps what the user
    -- typed visible so it can be flagged, rather than silently defaulting to
    -- GET. A lone token with no following URL is treated as the URL.
    local first = ws and line:sub(1, ws - 1) or line
    if ws and looks_like_method(first) then
      req.method = first:upper()
      req.url = vim.trim(line:sub(ws + 1))
    else
      req.method = 'GET'
      req.url = line
    end
    i = i + 1
  end

  -- Headers: until the first blank line.
  while i <= n do
    local line = lines[i]
    if vim.trim(line) == '' then
      i = i + 1
      break
    end
    if vim.trim(line):sub(1, 1) ~= '#' then
      local header = parse_header(line)
      if header and header.name ~= '' then
        table.insert(req.headers, header)
      end
    end
    i = i + 1
  end

  -- Body: the remainder, with surrounding blank lines trimmed.
  local body_lines = {}
  for j = i, n do
    table.insert(body_lines, lines[j])
  end
  while #body_lines > 0 and vim.trim(body_lines[1]) == '' do
    table.remove(body_lines, 1)
  end
  while #body_lines > 0 and vim.trim(body_lines[#body_lines]) == '' do
    table.remove(body_lines)
  end
  req.body = table.concat(body_lines, '\n')

  return req
end

--- Render the request back into buffer lines.
---@return string[]
function Request:render()
  local lines = {}
  if self.name and self.name ~= '' then
    table.insert(lines, '### ' .. self.name)
  end
  table.insert(lines, self.method .. ' ' .. self.url)
  for _, header in ipairs(self.headers) do
    table.insert(lines, header.name .. ': ' .. header.value)
  end
  if self.body ~= '' then
    table.insert(lines, '')
    vim.list_extend(lines, vim.split(self.body, '\n', { plain = true }))
  end
  return lines
end

--- Resolve the request against the active environment, substituting variables
--- in the URL, header values and body.
---@return postmanlady.http.RequestSpec spec
---@return string[] missing Unresolved variable names across all fields.
function Request:resolve()
  local missing = {}
  local function expand(str)
    local result, miss = environment.substitute(str)
    vim.list_extend(missing, miss)
    return result
  end

  local headers = {}
  for _, header in ipairs(self.headers) do
    table.insert(headers, { name = expand(header.name), value = expand(header.value) })
  end

  local body = self.body ~= '' and expand(self.body) or nil

  ---@type postmanlady.http.RequestSpec
  local spec = {
    method = self.method,
    url = expand(self.url),
    headers = headers,
    body = body,
  }
  return spec, missing
end

--- Serialise the request to a plain table (for persistence).
---@return table
function Request:to_table()
  return {
    name = self.name,
    method = self.method,
    url = self.url,
    headers = self.headers,
    body = self.body,
  }
end

--- Reconstruct a request from a serialised table.
---@param tbl table
---@return postmanlady.Request
function Request.from_table(tbl)
  return Request.new(tbl)
end

return Request
