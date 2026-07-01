--- HTTP response header parsing and lookup.
---
--- Parses the raw header stream emitted by curl's `--dump-header` (which, when
--- following redirects, contains one header block per response) and exposes the
--- headers of the final response through a small case-insensitive accessor.

---@class postmanlady.http.Headers
---@field entries { name: string, value: string }[] Ordered headers of the final response.
---@field version? string HTTP version from the status line (e.g. "1.1", "2").
---@field status? integer Numeric status code from the status line.
---@field reason? string Reason phrase from the status line.
local Headers = {}
Headers.__index = Headers

--- Construct a Headers object.
---@param entries { name: string, value: string }[]
---@param status_line? string
---@return postmanlady.http.Headers
function Headers.new(entries, status_line)
  local self = setmetatable({ entries = entries }, Headers)
  if status_line then
    self:_parse_status_line(status_line)
  end
  return self
end

--- Parse a status line such as `HTTP/1.1 200 OK` or `HTTP/2 404`.
---@param line string
function Headers:_parse_status_line(line)
  local parts = vim.split(vim.trim(line), ' ', { plain = true, trimempty = true })
  local proto = parts[1]
  if proto then
    -- proto is "HTTP/1.1" or "HTTP/2"; take the text after the slash.
    local slash = proto:find('/', 1, true)
    if slash then
      self.version = proto:sub(slash + 1)
    end
  end
  if parts[2] then
    self.status = tonumber(parts[2])
  end
  if parts[3] then
    self.reason = table.concat(parts, ' ', 3)
  end
end

--- Look up a header value, case-insensitively. Returns the first match.
---@param name string
---@return string?
function Headers:get(name)
  local lower = name:lower()
  for _, entry in ipairs(self.entries) do
    if entry.name:lower() == lower then
      return entry.value
    end
  end
  return nil
end

--- Return the `Content-Type` header value (without any parameters), lowercased.
---@return string?
function Headers:content_type()
  local ct = self:get('content-type')
  if not ct then
    return nil
  end
  local semi = ct:find(';', 1, true)
  local base = semi and ct:sub(1, semi - 1) or ct
  return vim.trim(base):lower()
end

--- Split a raw header stream into individual lines, tolerating CRLF and LF.
---@param raw string
---@return string[]
local function split_lines(raw)
  -- Normalise CRLF to LF, then split on LF. This is byte normalisation, not
  -- structural parsing; the block/field parsing below is done by hand.
  local normalised = raw:gsub('\r\n', '\n'):gsub('\r', '\n')
  return vim.split(normalised, '\n', { plain = true })
end

--- Parse a raw header dump, returning the headers of the *final* response.
---
--- curl writes one header block per hop when following redirects. Blocks begin
--- with a status line (`HTTP/...`) and are terminated by a blank line. We keep
--- only the last complete block so callers see the response they actually
--- landed on.
---@param raw string
---@return postmanlady.http.Headers
function Headers.parse(raw)
  local lines = split_lines(raw)

  local current_status = nil ---@type string?
  local current_entries = {} ---@type { name: string, value: string }[]
  local final_status = nil ---@type string?
  local final_entries = {} ---@type { name: string, value: string }[]

  local function commit_block()
    if current_status then
      final_status = current_status
      final_entries = current_entries
    end
  end

  for _, line in ipairs(lines) do
    if line:sub(1, 5) == 'HTTP/' then
      -- Start of a new response block.
      current_status = line
      current_entries = {}
    elseif line == '' then
      -- Blank line terminates the current block.
      if current_status then
        commit_block()
        current_status = nil
      end
    elseif current_status then
      local colon = line:find(':', 1, true)
      if colon then
        local name = vim.trim(line:sub(1, colon - 1))
        local value = vim.trim(line:sub(colon + 1))
        table.insert(current_entries, { name = name, value = value })
      end
      -- Lines without a colon (obsolete header folding) are ignored.
    end
  end
  -- Commit a trailing block that was not followed by a blank line.
  commit_block()

  return Headers.new(final_entries, final_status)
end

return Headers
