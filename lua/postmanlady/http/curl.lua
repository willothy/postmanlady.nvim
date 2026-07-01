--- curl transport backend for postmanlady.nvim.
---
--- Drives `curl` through |vim.system()| and captures the full response: status
--- line, headers, body, timing and transfer sizes. Response headers and body
--- are written to temporary files (so they never collide with the write-out
--- metadata on stdout), and a single tab-separated metadata record is written
--- to stdout for us to parse.

local Headers = require('postmanlady.http.headers')

local M = {}

M.name = 'curl'

--- Sentinel that prefixes the write-out metadata line so it can be located
--- unambiguously in stdout.
local META_SENTINEL = 'PMLMETA\t'

--- Ordered write-out fields. Kept in one fixed order so the record can be
--- parsed positionally after splitting on tabs. None of these values can
--- contain a tab or newline, which keeps the record unambiguous.
local META_FIELDS = {
  'http_code',
  'time_total',
  'size_download',
  'num_redirects',
  'scheme',
  'method',
  'content_type',
  'url_effective',
}

--- Read a file's raw bytes using libuv (safe in a fast event context).
---@param path string
---@return string?
local function read_file(path)
  local fd = vim.uv.fs_open(path, 'r', 420)
  if not fd then
    return nil
  end
  local stat = vim.uv.fs_fstat(fd)
  local data = stat and stat.size > 0 and vim.uv.fs_read(fd, stat.size, 0) or ''
  vim.uv.fs_close(fd)
  return data
end

--- Best-effort removal of a temporary file.
---@param path string
local function unlink(path)
  vim.uv.fs_unlink(path, function() end)
end

--- Build the `--write-out` format string from `META_FIELDS`.
---@return string
local function writeout_format()
  local parts = {}
  for _, field in ipairs(META_FIELDS) do
    table.insert(parts, '%{' .. field .. '}')
  end
  return META_SENTINEL .. table.concat(parts, '\t')
end

--- Locate and parse the metadata record from curl's stdout.
---@param stdout string
---@return table<string, string>?
local function parse_meta(stdout)
  local idx = stdout:find(META_SENTINEL, 1, true)
  if not idx then
    return nil
  end
  local record = stdout:sub(idx + #META_SENTINEL)
  -- The record is a single line; drop anything after a trailing newline.
  local nl = record:find('\n', 1, true)
  if nl then
    record = record:sub(1, nl - 1)
  end
  local values = vim.split(record, '\t', { plain = true })
  local meta = {}
  for i, field in ipairs(META_FIELDS) do
    meta[field] = values[i]
  end
  return meta
end

--- Assemble the curl argument vector for a request.
---@param req postmanlady.http.Request
---@param opts { headerfile: string, bodyfile: string }
---@return string[]
local function build_args(req, opts)
  local args = {
    'curl',
    '--silent',
    '--show-error',
    '--globoff',
    '--compressed',
    '--dump-header',
    opts.headerfile,
    '--output',
    opts.bodyfile,
    '--write-out',
    writeout_format(),
  }

  if req.follow_redirects then
    table.insert(args, '--location')
  end
  if not req.verify_ssl then
    table.insert(args, '--insecure')
  end
  if req.timeout and req.timeout > 0 then
    vim.list_extend(args, { '--max-time', tostring(req.timeout / 1000) })
  end

  if req.method == 'HEAD' then
    table.insert(args, '--head')
  else
    vim.list_extend(args, { '--request', req.method })
  end

  for _, entry in ipairs(req.headers) do
    vim.list_extend(args, { '--header', entry.name .. ': ' .. entry.value })
  end

  -- Send a body for any method that carries one (read from stdin to avoid
  -- argv length limits and to keep binary data intact).
  if req.body and req.body ~= '' and req.method ~= 'HEAD' then
    vim.list_extend(args, { '--data-binary', '@-' })
  end

  table.insert(args, req.url)
  return args
end

--- Normalise a curl `--write-out` numeric field.
---@param value string?
---@return number
local function num(value)
  return tonumber(value or '') or 0
end

--- Perform an HTTP request. The callback is always invoked on the main loop.
---@param req postmanlady.http.Request
---@param callback fun(err: string?, resp: postmanlady.http.Response?)
---@return { close: fun() }
function M.request(req, callback)
  local headerfile = vim.fn.tempname()
  local bodyfile = vim.fn.tempname()
  local args = build_args(req, { headerfile = headerfile, bodyfile = bodyfile })

  local system_opts = { text = false } ---@type vim.SystemOpts
  if req.body and req.body ~= '' and req.method ~= 'HEAD' then
    system_opts.stdin = req.body
  end

  local job = vim.system(args, system_opts, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        local stderr = result.stderr and vim.trim(tostring(result.stderr)) or ''
        local message = stderr ~= '' and stderr
          or ('curl exited with code %d'):format(result.code)
        unlink(headerfile)
        unlink(bodyfile)
        callback(message, nil)
        return
      end

      local meta = parse_meta(tostring(result.stdout or ''))
      local header_raw = read_file(headerfile) or ''
      local body = read_file(bodyfile) or ''
      unlink(headerfile)
      unlink(bodyfile)

      local headers = Headers.parse(header_raw)
      local status = meta and math.floor(num(meta.http_code)) or headers.status or 0

      ---@type postmanlady.http.Response
      local response = {
        status = status,
        reason = headers.reason,
        http_version = headers.version,
        headers = headers,
        body = body,
        time_ms = meta and num(meta.time_total) * 1000 or 0,
        size = meta and math.floor(num(meta.size_download)) or #body,
        redirects = meta and math.floor(num(meta.num_redirects)) or 0,
        url = (meta and meta.url_effective) or req.url,
        backend = M.name,
      }
      callback(nil, response)
    end)
  end)

  return {
    close = function()
      job:kill('sigterm')
    end,
  }
end

return M
