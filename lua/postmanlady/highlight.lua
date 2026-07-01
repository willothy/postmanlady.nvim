--- Highlight-group management for postmanlady.nvim.
---
--- Translates the `highlights` section of the resolved configuration into real
--- highlight groups prefixed with `PostmanLady`. Users refer to the short names
--- (e.g. `Method`); the actual groups are namespaced to avoid collisions.

local M = {}

--- Prefix applied to every postmanlady highlight group.
M.prefix = 'PostmanLady'

--- Resolve the fully-qualified highlight group name for a short name.
---@param name string Short highlight name, e.g. "Method".
---@return string
function M.group(name)
  return M.prefix .. name
end

--- Short highlight names that also get a filled "badge" variant (`<name>Badge`)
--- whose background is the source colour.
local badge_sources = {
  'Method',
  'Warn',
  'MethodGet',
  'MethodPost',
  'MethodPut',
  'MethodPatch',
  'MethodDelete',
  'MethodHead',
  'MethodOptions',
  'StatusOk',
  'StatusRedirect',
  'StatusClientError',
  'StatusServerError',
}

--- Map an HTTP method to its short highlight name.
local method_groups = {
  GET = 'MethodGet',
  POST = 'MethodPost',
  PUT = 'MethodPut',
  PATCH = 'MethodPatch',
  DELETE = 'MethodDelete',
  HEAD = 'MethodHead',
  OPTIONS = 'MethodOptions',
}

--- Return the short highlight name for an HTTP method.
---@param method string
---@return string
function M.method_group(method)
  return method_groups[method:upper()] or 'Method'
end

--- Define filled badge variants of the badge-source groups. A badge uses the
--- source group's foreground colour as its background, with the editor's
--- background colour as the (contrasting) text, so it adapts to any colorscheme.
local function apply_badges()
  local normal = vim.api.nvim_get_hl(0, { name = 'Normal' })
  for _, name in ipairs(badge_sources) do
    local src = vim.api.nvim_get_hl(0, { name = M.group(name), link = false })
    if src.fg then
      vim.api.nvim_set_hl(0, M.group(name .. 'Badge'), {
        bg = src.fg,
        fg = normal.bg,
        bold = true,
        default = true,
      })
    end
  end
end

--- (Re)define all configured highlight groups and their badge variants.
---@param highlights table<string, string|vim.api.keyset.highlight>
function M.apply(highlights)
  for name, spec in pairs(highlights) do
    local group = M.group(name)
    if type(spec) == 'string' then
      vim.api.nvim_set_hl(0, group, { link = spec, default = true })
    else
      local def = vim.deepcopy(spec)
      def.default = true
      vim.api.nvim_set_hl(0, group, def)
    end
  end
  apply_badges()
end

return M
