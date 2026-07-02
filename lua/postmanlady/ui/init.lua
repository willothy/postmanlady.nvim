--- UI orchestrator for postmanlady.nvim.
---
--- Builds and tears down the dedicated tabpage layout (sidebar | editor |
--- response), owns the shared UI state, and renders each pane through its
--- module. Selection, sending and keymaps are layered on in
--- |postmanlady.ui.actions|.

local config = require('postmanlady.config')
local highlight = require('postmanlady.highlight')
local editor = require('postmanlady.ui.editor')
local sidebar = require('postmanlady.ui.sidebar')
local response = require('postmanlady.ui.response')
local Request = require('postmanlady.request')

local M = {}

--- Shared UI state for the single active postmanlady tabpage.
---@class postmanlady.ui.State
---@field tabpage integer
---@field wins { sidebar: integer, editor: integer, response: integer }
---@field bufs { sidebar: integer, editor: integer, response: integer }
---@field current_request postmanlady.Request
---@field current_collection? string
---@field last_response? postmanlady.http.Response
---@field inflight? { close: fun() }
---@field spinner? uv.uv_timer_t
---@field editor_sections? { key: string, title: string, verbatim?: boolean, mark: integer }[]
---@field sidebar? { expanded: table<string, boolean>, index: table<integer, postmanlady.ui.SidebarItem> }

---@type postmanlady.ui.State?
M._state = nil

--- Whether the UI is currently open.
---@return boolean
function M.is_open()
  return M._state ~= nil and vim.api.nvim_tabpage_is_valid(M._state.tabpage)
end

--- Return the active UI state, or nil if the UI is closed.
---@return postmanlady.ui.State?
function M.state()
  if M.is_open() then
    return M._state
  end
  return nil
end

--- Create a scratch buffer for a pane.
---@param role string Pane role, used for the filetype.
---@param modifiable boolean
---@return integer buf
local function make_buf(role, modifiable)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = 'postmanlady-' .. role
  vim.bo[buf].modifiable = modifiable
  vim.b[buf].postmanlady_role = role
  return buf
end

--- Apply common window options for a pane.
---@param win integer
---@param opts { wrap?: boolean, fixwidth?: boolean, cursorline?: boolean, panel?: boolean }
local function setup_win(win, opts)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = 'no'
  vim.wo[win].foldcolumn = '0'
  vim.wo[win].cursorline = opts.cursorline == true
  vim.wo[win].wrap = opts.wrap == true
  vim.wo[win].list = false
  vim.wo[win].fillchars = 'eob: '
  if opts.fixwidth then
    vim.wo[win].winfixwidth = true
  end

  -- Read-only panes read as side panels; the editor keeps the normal
  -- background so it remains the focal, editable surface.
  local groups = {
    'CursorLine:' .. highlight.group('CursorLine'),
    'WinBar:' .. highlight.group('Panel'),
    'WinBarNC:' .. highlight.group('Panel'),
  }
  if opts.panel then
    table.insert(groups, 'Normal:' .. highlight.group('Panel'))
    table.insert(groups, 'EndOfBuffer:' .. highlight.group('Panel'))
  end
  vim.wo[win].winhighlight = table.concat(groups, ',')
end

--- Build the tabpage layout and return the populated state.
---@return postmanlady.ui.State
local function build_layout()
  local cfg = config.get()

  vim.cmd('tabnew')
  local tabpage = vim.api.nvim_get_current_tabpage()

  -- The initial window of the new tab becomes the editor.
  local editor_win = vim.api.nvim_get_current_win()
  local editor_buf = make_buf('editor', true)
  vim.api.nvim_win_set_buf(editor_win, editor_buf)

  -- Sidebar spans the full height on the far left.
  vim.cmd('topleft vsplit')
  local sidebar_win = vim.api.nvim_get_current_win()
  local sidebar_buf = make_buf('sidebar', false)
  vim.api.nvim_win_set_buf(sidebar_win, sidebar_buf)
  vim.api.nvim_win_set_width(sidebar_win, cfg.ui.sidebar_width)

  -- Response sits to the right of the editor.
  vim.api.nvim_set_current_win(editor_win)
  vim.cmd('rightbelow vsplit')
  local response_win = vim.api.nvim_get_current_win()
  local response_buf = make_buf('response', false)
  vim.api.nvim_win_set_buf(response_win, response_buf)

  setup_win(sidebar_win, { fixwidth = true, panel = true, cursorline = true })
  setup_win(editor_win, { wrap = false })
  setup_win(response_win, { wrap = true, panel = true })

  -- Split the space right of the sidebar between editor and response.
  local remaining = vim.o.columns - cfg.ui.sidebar_width
  local editor_width = math.floor(remaining * cfg.ui.editor_ratio)
  vim.api.nvim_win_set_width(editor_win, math.max(editor_width, 20))

  ---@type postmanlady.ui.State
  return {
    tabpage = tabpage,
    wins = { sidebar = sidebar_win, editor = editor_win, response = response_win },
    bufs = { sidebar = sidebar_buf, editor = editor_buf, response = response_buf },
    current_request = Request.new({
      method = 'GET',
      url = 'https://postman-echo.com/get',
      headers = { { name = 'Accept', value = 'application/json' } },
    }),
    current_collection = nil,
    sidebar = { expanded = {}, index = {} },
  }
end

--- Open the UI, focusing it if it is already open.
function M.open()
  if M.is_open() then
    vim.api.nvim_set_current_tabpage(M._state.tabpage)
    return
  end

  M._state = build_layout()
  editor.load(M._state, M._state.current_request)
  sidebar.render(M._state)
  response.render_welcome(M._state)

  require('postmanlady.ui.actions').attach(M._state)

  vim.api.nvim_set_current_win(M._state.wins.editor)
end

--- Close the UI if it is open, cancelling any in-flight request.
function M.close()
  local state = M._state
  M._state = nil
  if not state then
    return
  end
  response.stop_spinner(state)
  if state.inflight then
    pcall(function()
      state.inflight.close()
    end)
  end
  if vim.api.nvim_tabpage_is_valid(state.tabpage) then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(state.tabpage)) do
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  for _, buf in pairs(state.bufs) do
    if vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

--- Toggle the UI.
function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

return M
