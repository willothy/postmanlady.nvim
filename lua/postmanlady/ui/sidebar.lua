--- Sidebar pane for postmanlady.nvim.
---
--- Renders the collections tree and request history, and maintains a mapping
--- from buffer line to the item on it so selection actions can act on the row
--- under the cursor. Expansion state for collections lives on the UI state.

local Canvas = require('postmanlady.ui.render')
local storage = require('postmanlady.storage')
local environment = require('postmanlady.environment')
local config = require('postmanlady.config')

local M = {}

local ns = vim.api.nvim_create_namespace('postmanlady.sidebar')

--- An item rendered on a sidebar line.
---@class postmanlady.ui.SidebarItem
---@field kind "collection"|"request"|"history"|"section"
---@field collection? string Owning collection name (for requests).
---@field index? integer Index within its collection or the history list.
---@field request? postmanlady.Request
---@field entry? postmanlady.HistoryEntry

--- Ensure sidebar-specific state exists.
---@param state postmanlady.ui.State
---@return { expanded: table<string, boolean>, index: table<integer, postmanlady.ui.SidebarItem> }
local function sidebar_state(state)
  state.sidebar = state.sidebar or { expanded = {}, index = {} }
  return state.sidebar
end

--- Compact status/time suffix for a history entry.
---@param entry postmanlady.HistoryEntry
---@return string
local function history_suffix(entry)
  if entry.error then
    return 'ERR'
  end
  if entry.status > 0 then
    return tostring(entry.status)
  end
  return '—'
end

--- Render the sidebar for the current state.
---@param state postmanlady.ui.State
function M.render(state)
  local sb = sidebar_state(state)
  sb.index = {}
  local icons = config.get().ui.icons
  local canvas = Canvas.new()

  local function map(line, item)
    sb.index[line] = item
  end

  -- Header: active environment and backend.
  local active_env = environment.active()
  canvas:line({
    { ' ' .. icons.environment .. ' ', 'Icon' },
    { active_env and active_env.name or 'no environment', 'Meta' },
  })
  canvas:line({ { '   backend: ' .. config.get().backend, 'Meta' } })
  canvas:blank()

  -- Collections.
  canvas:line({ { ' Collections', 'Title' } })
  local collections = storage.collections()
  if #collections == 0 then
    canvas:line({ { '   (none — press a to create)', 'Meta' } })
  end
  for _, collection in ipairs(collections) do
    local expanded = sb.expanded[collection.name]
    local chevron = expanded and icons.chevron_open or icons.chevron_closed
    local line = canvas:line({
      { '  ' .. chevron .. ' ', 'Icon' },
      { icons.collection .. ' ', 'Icon' },
      { collection.name, 'Header' },
      { ('  (%d)'):format(#collection.requests), 'Meta' },
    })
    map(line, { kind = 'collection', collection = collection.name })

    if expanded then
      for index, request in ipairs(collection.requests) do
        local label = request.name and request.name ~= '' and request.name or request.url
        local rline = canvas:line({
          { '       ', 'Meta' },
          { ('%-6s'):format(request.method), 'Method' },
          { label },
        })
        map(rline, {
          kind = 'request',
          collection = collection.name,
          index = index,
          request = request,
        })
      end
    end
  end
  canvas:blank()

  -- History (most recent first).
  canvas:line({ { ' ' .. icons.history .. ' History', 'Title' } })
  local history = storage.history()
  if #history == 0 then
    canvas:line({ { '   (empty)', 'Meta' } })
  end
  for i = #history, 1, -1 do
    local entry = history[i]
    local method = entry.request.method or 'GET'
    local url = entry.request.url or ''
    local line = canvas:line({
      {
        '   ' .. ('%3s'):format(history_suffix(entry)) .. ' ',
        entry.error and 'StatusServerError' or 'Meta',
      },
      { ('%-5s'):format(method), 'Method' },
      { url },
    })
    map(line, { kind = 'history', index = i, entry = entry })
  end

  canvas:flush(state.bufs.sidebar, ns)
end

--- Return the item on the given 0-based line, if any.
---@param state postmanlady.ui.State
---@param line integer 1-based cursor line.
---@return postmanlady.ui.SidebarItem?
function M.item_at(state, line)
  local sb = sidebar_state(state)
  return sb.index[line - 1]
end

--- Toggle expansion of a collection.
---@param state postmanlady.ui.State
---@param name string
function M.toggle_collection(state, name)
  local sb = sidebar_state(state)
  sb.expanded[name] = not sb.expanded[name]
end

return M
