--- Sidebar pane for postmanlady.nvim.
---
--- Renders the collections tree and request history, and maintains a mapping
--- from buffer line to the item on it so selection actions can act on the row
--- under the cursor. Expansion state for collections lives on the UI state.

local Canvas = require('postmanlady.ui.render')
local storage = require('postmanlady.storage')
local environment = require('postmanlady.environment')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

--- Left accent bar drawn before section titles.
local ACCENT_BAR = '▎'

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

--- Whether a request row is the one currently loaded in the editor.
---@param state postmanlady.ui.State
---@param collection string
---@param request postmanlady.Request
---@return boolean
local function is_active(state, collection, request)
  return state.current_collection == collection
    and state.current_request ~= nil
    and state.current_request.name == request.name
    and request.name ~= nil
    and request.name ~= ''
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

  local function section(title, icon)
    canvas:line({
      { ' ' .. ACCENT_BAR .. ' ', 'Accent' },
      { icon .. '  ', 'Icon' },
      { title, 'Title' },
    })
  end

  -- Title bar. The icon column is shared by the title and environment rows so
  -- their left edges align.
  canvas:blank()
  canvas:line({ { ' ' .. icons.send .. '  ', 'Accent' }, { 'postmanlady', 'Title' } })
  local active_env = environment.active()
  canvas:line({
    { ' ' .. icons.environment .. '  ', 'Icon' },
    { active_env and active_env.name or 'no environment', 'Meta' },
    { '  ·  ' .. config.get().backend, 'Meta' },
  })
  canvas:blank()

  -- Collections.
  local keymaps = config.get().keymaps
  local new_collection_key = keymaps.sidebar.new_collection or 'a'
  local save_key = keymaps.editor.save or '<C-s>'

  section('COLLECTIONS', icons.collection)
  local collections = storage.collections()
  if #collections == 0 then
    canvas:line({
      { '   (none — press ', 'Meta' },
      { new_collection_key, 'Accent' },
      { ' to create one)', 'Meta' },
    })
  end
  for _, collection in ipairs(collections) do
    local expanded = sb.expanded[collection.name]
    local chevron = expanded and icons.chevron_open or icons.chevron_closed
    local folder = expanded and icons.folder_open or icons.folder_closed
    -- `  ▸ 󰉋 Name   N` — fold chevron, folder icon, name, request count.
    local line = canvas:line({
      { '  ' .. chevron .. ' ', 'Meta' },
      { folder .. '  ', 'Icon' },
      { collection.name, 'Header' },
      { ('   %d'):format(#collection.requests), 'Meta' },
    })
    map(line, { kind = 'collection', collection = collection.name })

    if expanded then
      if #collection.requests == 0 then
        canvas:line({
          { '      (empty — save with ', 'Meta' },
          { save_key, 'Accent' },
          { ')', 'Meta' },
        })
      end
      for index, request in ipairs(collection.requests) do
        local label = request.name and request.name ~= '' and request.name or request.url
        local active = is_active(state, collection.name, request)
        -- Requests indent under the collection's folder icon.
        local rline = canvas:line({
          { active and '    ● ' or '      ', 'Accent' },
          { (' %-4s '):format(request.method), highlight.method_group(request.method) .. 'Badge' },
          { '  ' .. label, active and 'Title' or nil },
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
  section('HISTORY', icons.history)
  local history = storage.history()
  if #history == 0 then
    canvas:line({ { '   (empty)', 'Meta' } })
  end
  for i = #history, 1, -1 do
    local entry = history[i]
    local method = entry.request.method or 'GET'
    local url = entry.request.url or ''
    local status_hl = entry.error and 'StatusServerError' or 'Meta'
    -- `  200  GET    url` — aligned status and method columns.
    local line = canvas:line({
      { '  ' .. ('%3s'):format(history_suffix(entry)) .. '  ', status_hl },
      { ('%-6s'):format(method), highlight.method_group(method) },
      { ' ' .. url },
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
