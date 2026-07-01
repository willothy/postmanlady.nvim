--- Environments and variable substitution for postmanlady.nvim.
---
--- An environment is a named set of variables. Templates reference variables
--- with `{{name}}` syntax; substitution is performed by a hand-written scanner
--- (no pattern matching) so that braces in bodies are handled predictably and
--- unresolved variables can be reported rather than silently dropped.
---
--- The module also owns the in-memory registry of environments and the
--- currently active selection. Persistence is layered on top in
--- |postmanlady.storage|.

---@class postmanlady.Environment
---@field name string Unique environment name.
---@field variables table<string, string> Variable name to value.
local Environment = {}
Environment.__index = Environment

--- Create a new environment.
---@param name string
---@param variables? table<string, string>
---@return postmanlady.Environment
function Environment.new(name, variables)
  return setmetatable({ name = name, variables = variables or {} }, Environment)
end

--- Expand `{{name}}` references in a template against a variable table.
---
--- Scans the string one character at a time. A `{{` opens a reference that runs
--- until the next `}}`; the trimmed inner text is the variable name. Unresolved
--- references are left verbatim and reported through the second return value.
---@param template string
---@param variables table<string, string>
---@return string result
---@return string[] missing Names referenced but not present in `variables`.
function Environment.expand(template, variables)
  local out = {}
  local missing = {}
  local seen_missing = {}
  local i = 1
  local len = #template

  while i <= len do
    local open = template:find('{{', i, true)
    if not open then
      table.insert(out, template:sub(i))
      break
    end

    -- Emit the literal text before the opening braces.
    table.insert(out, template:sub(i, open - 1))

    local close = template:find('}}', open + 2, true)
    if not close then
      -- No closing braces: the remainder is literal.
      table.insert(out, template:sub(open))
      break
    end

    local name = vim.trim(template:sub(open + 2, close - 1))
    local value = variables[name]
    if value ~= nil then
      table.insert(out, value)
    else
      -- Preserve the unresolved reference and record it once.
      table.insert(out, template:sub(open, close + 1))
      if not seen_missing[name] then
        seen_missing[name] = true
        table.insert(missing, name)
      end
    end

    i = close + 2
  end

  return table.concat(out), missing
end

--- Expand a template against this environment's variables.
---@param template string
---@return string result
---@return string[] missing
function Environment:substitute(template)
  return Environment.expand(template, self.variables)
end

--- Registry of known environments and the active selection.
local M = {
  Environment = Environment,
  ---@type table<string, postmanlady.Environment>
  _environments = {},
  ---@type string?
  _active = nil,
}

--- Replace the entire environment registry (used when loading from disk).
---@param environments postmanlady.Environment[]
---@param active? string
function M.load(environments, active)
  M._environments = {}
  for _, env in ipairs(environments) do
    M._environments[env.name] = env
  end
  M._active = (active and M._environments[active]) and active or nil
end

--- Return all environments as a list sorted by name.
---@return postmanlady.Environment[]
function M.list()
  local names = vim.tbl_keys(M._environments)
  table.sort(names)
  return vim.tbl_map(function(name)
    return M._environments[name]
  end, names)
end

--- Add or replace an environment.
---@param env postmanlady.Environment
function M.set(env)
  M._environments[env.name] = env
  if not M._active then
    M._active = env.name
  end
end

--- Remove an environment by name.
---@param name string
function M.remove(name)
  M._environments[name] = nil
  if M._active == name then
    M._active = nil
  end
end

--- Return the active environment, or nil if none is selected.
---@return postmanlady.Environment?
function M.active()
  return M._active and M._environments[M._active] or nil
end

--- Select the active environment by name. Passing nil clears the selection.
---@param name string?
function M.set_active(name)
  if name == nil or M._environments[name] then
    M._active = name
  end
end

--- Expand a template against the active environment. With no active
--- environment, references are all reported as missing and left verbatim.
---@param template string
---@return string result
---@return string[] missing
function M.substitute(template)
  local env = M.active()
  return Environment.expand(template, env and env.variables or {})
end

return M
