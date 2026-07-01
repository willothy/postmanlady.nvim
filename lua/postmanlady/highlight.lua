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

--- (Re)define all configured highlight groups.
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
end

return M
