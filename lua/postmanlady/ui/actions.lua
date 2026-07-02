--- Interactive actions and keymaps for postmanlady.nvim.
---
--- Wires the panes together: sending the edited request, saving requests into
--- collections, opening items from the sidebar, and moving focus. Keymaps are
--- buffer-local and bound per pane by |actions.attach|.

local http = require('postmanlady.http')
local storage = require('postmanlady.storage')
local editor = require('postmanlady.ui.editor')
local sidebar = require('postmanlady.ui.sidebar')
local response = require('postmanlady.ui.response')
local Request = require('postmanlady.request')
local HistoryEntry = require('postmanlady.history')
local config = require('postmanlady.config')

local M = {}

--- Whether the UI state still refers to live buffers/windows.
---@param state postmanlady.ui.State
---@return boolean
local function alive(state)
  return state ~= nil
    and vim.api.nvim_buf_is_valid(state.bufs.response)
    and vim.api.nvim_buf_is_valid(state.bufs.editor)
end

--- Re-render the sidebar for a state, if it is still alive.
---@param state postmanlady.ui.State
local function refresh_sidebar(state)
  if alive(state) then
    sidebar.render(state)
  end
end

--- Send the request currently in the editor.
---@param state postmanlady.ui.State
function M.send(state)
  if not alive(state) then
    return
  end
  if state.inflight then
    pcall(function()
      state.inflight.close()
    end)
    state.inflight = nil
  end

  local request = editor.current(state)
  if vim.trim(request.url) == '' then
    vim.notify('postmanlady: request has no URL', vim.log.levels.WARN)
    return
  end
  -- A non-standard method is flagged inline in the editor (see editor lint);
  -- it is still sent, since curl accepts custom verbs.

  local spec, missing = request:resolve()
  if #missing > 0 then
    vim.notify(
      'postmanlady: unresolved variables: ' .. table.concat(missing, ', '),
      vim.log.levels.WARN
    )
  end

  response.render_loading(state)

  state.inflight = http.request(spec, function(err, resp)
    state.inflight = nil
    if not alive(state) then
      return
    end
    if err then
      response.render_error(state, err)
      storage.record(HistoryEntry.new(request, { error = err }, os.time()))
    else
      state.last_response = resp
      response.render(state, resp)
      storage.record(
        HistoryEntry.new(
          request,
          { status = resp.status, time_ms = resp.time_ms, size = resp.size },
          os.time()
        )
      )
    end
    refresh_sidebar(state)
  end)
end

--- Create a new, empty collection, prompting for its name.
---@param state postmanlady.ui.State
function M.new_collection(state)
  if not alive(state) then
    return
  end
  vim.ui.input({ prompt = 'New collection name: ' }, function(name)
    if not name or vim.trim(name) == '' then
      return
    end
    name = vim.trim(name)
    if storage.find_collection(name) then
      vim.notify(('postmanlady: collection %q already exists'):format(name), vim.log.levels.WARN)
    else
      storage.ensure_collection(name)
      vim.notify(('postmanlady: created collection %q'):format(name), vim.log.levels.INFO)
    end
    state.sidebar.expanded[name] = true
    refresh_sidebar(state)
  end)
end

--- Write the editor's request into a named collection, prompting for the
--- request name, then persist and refresh.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
---@param collection_name string
local function save_into(state, request, collection_name)
  vim.ui.input({ prompt = 'Request name: ', default = request.name or '' }, function(request_name)
    if not request_name or vim.trim(request_name) == '' then
      return
    end
    request.name = vim.trim(request_name)
    storage.upsert_request(collection_name, request)
    state.current_collection = collection_name
    state.sidebar.expanded[collection_name] = true
    editor.load(state, request)
    refresh_sidebar(state)
    vim.notify(
      ('postmanlady: saved %q to %q'):format(request.name, collection_name),
      vim.log.levels.INFO
    )
  end)
end

--- Save the editor's request into a collection. Presents a select menu of
--- existing collections (plus an option to create a new one); with no
--- collections yet, prompts to create one inline.
---@param state postmanlady.ui.State
function M.save_request(state)
  if not alive(state) then
    return
  end
  local request = editor.current(state)
  local collections = storage.collections()

  local new_label = '＋ New collection…'

  local function prompt_new()
    vim.ui.input({ prompt = 'New collection name: ' }, function(name)
      if not name or vim.trim(name) == '' then
        return
      end
      save_into(state, request, vim.trim(name))
    end)
  end

  if #collections == 0 then
    prompt_new()
    return
  end

  local choices = {}
  for _, collection in ipairs(collections) do
    table.insert(choices, collection.name)
  end
  table.insert(choices, new_label)

  vim.ui.select(choices, {
    prompt = 'Save request to collection:',
    format_item = function(item)
      return item
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice == new_label then
      prompt_new()
    else
      save_into(state, request, choice)
    end
  end)
end

--- Load a request into the editor and focus it.
---@param state postmanlady.ui.State
---@param request postmanlady.Request
---@param collection? string
local function open_request(state, request, collection)
  state.current_collection = collection
  editor.load(state, request)
  vim.api.nvim_set_current_win(state.wins.editor)
end

--- Open the sidebar item under the cursor.
---@param state postmanlady.ui.State
function M.sidebar_select(state)
  if not alive(state) then
    return
  end
  local line = vim.api.nvim_win_get_cursor(state.wins.sidebar)[1]
  local item = sidebar.item_at(state, line)
  if not item then
    return
  end

  if item.kind == 'collection' then
    sidebar.toggle_collection(state, item.collection)
    sidebar.render(state)
  elseif item.kind == 'request' then
    open_request(state, item.request, item.collection)
  elseif item.kind == 'history' then
    -- History requests are loaded as scratch (not bound to a collection).
    open_request(state, Request.from_table(item.entry.request), nil)
  end
end

--- Toggle the collection under the cursor.
---@param state postmanlady.ui.State
function M.sidebar_toggle(state)
  if not alive(state) then
    return
  end
  local line = vim.api.nvim_win_get_cursor(state.wins.sidebar)[1]
  local item = sidebar.item_at(state, line)
  if item and item.kind == 'collection' then
    sidebar.toggle_collection(state, item.collection)
    sidebar.render(state)
  end
end

--- Start a new, unsaved request. If the cursor is on a collection or one of its
--- requests, the new request is associated with that collection.
---@param state postmanlady.ui.State
function M.new_request(state)
  if not alive(state) then
    return
  end
  local line = vim.api.nvim_win_get_cursor(state.wins.sidebar)[1]
  local item = sidebar.item_at(state, line)
  local collection = item and item.collection or state.current_collection

  local request = Request.new({
    method = 'GET',
    url = 'https://',
    headers = { { name = 'Accept', value = 'application/json' } },
  })
  open_request(state, request, collection)
  vim.cmd('startinsert')
end

--- Delete the collection or request under the cursor, after confirmation.
---@param state postmanlady.ui.State
function M.sidebar_delete(state)
  if not alive(state) then
    return
  end
  local line = vim.api.nvim_win_get_cursor(state.wins.sidebar)[1]
  local item = sidebar.item_at(state, line)
  if not item then
    return
  end

  if item.kind == 'request' then
    if storage.remove_request(item.collection, item.index) then
      refresh_sidebar(state)
    end
  elseif item.kind == 'collection' then
    local choice = vim.fn.confirm(
      ('Delete collection %q and all its requests?'):format(item.collection),
      '&Yes\n&No',
      2
    )
    if choice == 1 then
      storage.remove_collection(item.collection)
      refresh_sidebar(state)
    end
  elseif item.kind == 'history' then
    storage.remove_history(item.index)
    refresh_sidebar(state)
  end
end

--- Cycle focus between panes.
---@param state postmanlady.ui.State
---@param direction 1|-1
function M.focus(state, direction)
  if not alive(state) then
    return
  end
  local order = { state.wins.sidebar, state.wins.editor, state.wins.response }
  local current = vim.api.nvim_get_current_win()
  for index, win in ipairs(order) do
    if win == current then
      local next_index = ((index - 1 + direction) % #order) + 1
      vim.api.nvim_set_current_win(order[next_index])
      return
    end
  end
  vim.api.nvim_set_current_win(order[1])
end

--- Bind a buffer-local keymap unless the mapping is disabled (false).
---@param buf integer
---@param mode string|string[]
---@param lhs string|false
---@param rhs function
---@param desc string
local function bufmap(buf, mode, lhs, rhs, desc)
  if lhs == false or lhs == nil then
    return
  end
  vim.keymap.set(mode, lhs, rhs, {
    buffer = buf,
    nowait = true,
    silent = true,
    desc = 'PostmanLady: ' .. desc,
  })
end

--- Attach all buffer-local keymaps for a freshly-built UI state.
---@param state postmanlady.ui.State
function M.attach(state)
  local km = config.get().keymaps

  local function close()
    require('postmanlady.ui').close()
  end

  -- Global maps are bound on every pane, including the editor. They use control
  -- chords so they never shadow editing keys.
  for _, buf in pairs(state.bufs) do
    bufmap(buf, { 'n', 'i' }, km.global.send, function()
      M.send(state)
    end, 'Send request')
    bufmap(buf, 'n', km.global.close, close, 'Close UI')
    bufmap(buf, 'n', km.global.focus_left, function()
      vim.cmd('wincmd h')
    end, 'Focus left pane')
    bufmap(buf, 'n', km.global.focus_right, function()
      vim.cmd('wincmd l')
    end, 'Focus right pane')
    bufmap(buf, 'n', km.global.next_pane, function()
      M.focus(state, 1)
    end, 'Focus next pane')
    bufmap(buf, 'n', km.global.prev_pane, function()
      M.focus(state, -1)
    end, 'Focus previous pane')
    bufmap(buf, 'n', km.global.help, function()
      require('postmanlady.ui.help').toggle()
    end, 'Toggle help')
  end

  -- Single-letter convenience keys are safe on the read-only panes only.
  for _, buf in ipairs({ state.bufs.sidebar, state.bufs.response }) do
    bufmap(buf, 'n', km.readonly.close, close, 'Close UI')
  end

  -- Editor.
  bufmap(state.bufs.editor, 'n', km.editor.send, function()
    M.send(state)
  end, 'Send request')
  bufmap(state.bufs.editor, { 'n', 'i' }, km.editor.save, function()
    M.save_request(state)
  end, 'Save request')
  bufmap(state.bufs.editor, 'n', km.editor.next_section, function()
    editor.jump_section(state, 1)
  end, 'Next section')
  bufmap(state.bufs.editor, 'n', km.editor.prev_section, function()
    editor.jump_section(state, -1)
  end, 'Previous section')
  bufmap(state.bufs.editor, 'n', km.editor.add_row, function()
    editor.add_row(state, false)
  end, 'Add row below')
  bufmap(state.bufs.editor, 'n', km.editor.add_row_above, function()
    editor.add_row(state, true)
  end, 'Add row above')
  bufmap(state.bufs.editor, 'i', km.editor.field, function()
    editor.field_next(state)
  end, 'Jump to value')

  -- Sidebar.
  bufmap(state.bufs.sidebar, 'n', km.sidebar.select, function()
    M.sidebar_select(state)
  end, 'Open item')
  bufmap(state.bufs.sidebar, 'n', km.sidebar.toggle, function()
    M.sidebar_toggle(state)
  end, 'Toggle collection')
  bufmap(state.bufs.sidebar, 'n', km.sidebar.new_collection, function()
    M.new_collection(state)
  end, 'New collection')
  bufmap(state.bufs.sidebar, 'n', km.sidebar.new_request, function()
    M.new_request(state)
  end, 'New request')
  bufmap(state.bufs.sidebar, 'n', km.sidebar.delete, function()
    M.sidebar_delete(state)
  end, 'Delete item')
end

return M
