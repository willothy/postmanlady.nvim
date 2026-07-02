--- Request model for postmanlady.nvim.
---
--- A request holds a name, method, URL, ordered headers and a body. It is the
--- canonical model persisted in collections and edited through the stacked form
--- (see |postmanlady.ui.form|). Environment variables (`{{name}}`) in the URL,
--- header values and body are expanded at send time by |Request:resolve|.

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
