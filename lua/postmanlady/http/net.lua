--- Native `vim.net.request` transport backend for postmanlady.nvim.
---
--- This backend uses Neovim nightly's built-in HTTP API. It is intentionally
--- available for users who prefer the native transport, but note its
--- limitations: `vim.net.request` returns only the response *body*. It exposes
--- no status code, response headers, timing or transfer size, and it passes
--- curl's `--fail`, so 4xx/5xx responses arrive as errors rather than bodies.
--- The `curl` backend is the default precisely because a request client needs
--- that metadata.

local Headers = require('postmanlady.http.headers')

local M = {}

M.name = 'net'

--- Perform an HTTP request via `vim.net.request`. The callback is invoked on
--- the main loop (scheduled) to keep UI updates safe.
---@param req postmanlady.http.Request
---@param callback fun(err: string?, resp: postmanlady.http.Response?)
---@return { close: fun() }
function M.request(req, callback)
  -- `vim.net.request` takes headers as a name/value map; flatten the ordered
  -- list, letting later duplicates win.
  local header_map = {}
  for _, entry in ipairs(req.headers) do
    header_map[entry.name] = entry.value
  end

  ---@type vim.net.request.Opts
  local opts = {
    headers = header_map,
    retry = 0,
  }
  if req.body and req.body ~= '' and req.method ~= 'HEAD' then
    opts.body = req.body
  end

  local job = vim.net.request(req.method, req.url, opts, function(err, res)
    vim.schedule(function()
      if err then
        callback(vim.trim(tostring(err)), nil)
        return
      end

      local body = res and res.body or ''
      ---@type postmanlady.http.Response
      local response = {
        -- vim.net.request does not surface the status code. It only calls back
        -- without error when curl succeeded (2xx/3xx under --fail), so we
        -- cannot report the precise code; 0 signals "unknown".
        status = 0,
        reason = nil,
        http_version = nil,
        headers = Headers.new({}, nil),
        body = body,
        time_ms = 0,
        size = #body,
        redirects = 0,
        url = req.url,
        backend = M.name,
      }
      callback(nil, response)
    end)
  end)

  return {
    close = function()
      job:close()
    end,
  }
end

return M
