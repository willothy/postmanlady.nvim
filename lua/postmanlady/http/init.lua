--- HTTP client facade for postmanlady.nvim.
---
--- Resolves a request against the active configuration, dispatches it to the
--- selected transport backend (`curl` or `net`) and delivers a normalised
--- |postmanlady.http.Response| to the caller.

local config = require('postmanlady.config')

local M = {}

--- A fully-resolved HTTP request handed to a backend.
---@class postmanlady.http.Request
---@field method string HTTP method, upper-case.
---@field url string Absolute request URL.
---@field headers { name: string, value: string }[] Ordered request headers.
---@field body? string Optional request body.
---@field timeout integer Timeout in milliseconds.
---@field follow_redirects boolean Whether to follow redirects.
---@field verify_ssl boolean Whether to verify TLS certificates.

--- A normalised HTTP response produced by a backend.
---@class postmanlady.http.Response
---@field status integer HTTP status code (0 if the backend cannot report it).
---@field reason? string Reason phrase, when available.
---@field http_version? string Negotiated HTTP version.
---@field headers postmanlady.http.Headers Parsed response headers.
---@field body string Response body.
---@field time_ms number Total request time in milliseconds.
---@field size integer Downloaded body size in bytes.
---@field redirects integer Number of redirects followed.
---@field url string Effective URL after redirects.
---@field backend string Name of the backend that produced the response.

--- Supported HTTP methods.
M.methods = { 'GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS' }

--- Resolve the backend module for a given name.
---@param name string
---@return { name: string, request: fun(req: postmanlady.http.Request, cb: fun(err: string?, resp: postmanlady.http.Response?)): { close: fun() } }
local function backend_for(name)
  if name == 'net' then
    return require('postmanlady.http.net')
  end
  return require('postmanlady.http.curl')
end

--- Return `value` if non-nil, otherwise `fallback`. Correctly preserves an
--- explicit `false` (unlike the `x == nil and a or b` idiom).
---@generic T
---@param value T?
---@param fallback T
---@return T
local function default(value, fallback)
  if value == nil then
    return fallback
  end
  return value
end

--- Fill in configuration-derived defaults for a partially-specified request.
---@param spec postmanlady.http.RequestSpec
---@return postmanlady.http.Request
local function resolve(spec)
  local cfg = config.get()
  return {
    method = (spec.method or 'GET'):upper(),
    url = spec.url,
    headers = spec.headers or {},
    body = spec.body,
    timeout = spec.timeout or cfg.timeout,
    follow_redirects = default(spec.follow_redirects, cfg.follow_redirects),
    verify_ssl = default(spec.verify_ssl, cfg.verify_ssl),
  }
end

--- A caller-supplied request specification. Only `url` is required; everything
--- else falls back to configuration defaults.
---@class postmanlady.http.RequestSpec
---@field method? string
---@field url string
---@field headers? { name: string, value: string }[]
---@field body? string
---@field timeout? integer
---@field follow_redirects? boolean
---@field verify_ssl? boolean

--- Send an HTTP request. The callback is always invoked on the main loop.
---@param spec postmanlady.http.RequestSpec
---@param callback fun(err: string?, resp: postmanlady.http.Response?)
---@return { close: fun() } handle A handle whose `close()` cancels the request.
function M.request(spec, callback)
  assert(type(spec) == 'table', 'request spec must be a table')
  assert(type(spec.url) == 'string' and spec.url ~= '', 'request requires a url')

  if vim.fn.executable('curl') ~= 1 then
    vim.schedule(function()
      callback('curl executable not found on PATH', nil)
    end)
    return { close = function() end }
  end

  local req = resolve(spec)
  local backend = backend_for(config.get().backend)
  return backend.request(req, callback)
end

return M
