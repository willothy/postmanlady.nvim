--- Keymap help overlay for postmanlady.nvim.
---
--- Renders the currently-configured keymaps in a centered floating window so
--- the bindings are discoverable from any pane. The content is built from the
--- live configuration, so it always reflects user overrides.

local Canvas = require('postmanlady.ui.render')
local highlight = require('postmanlady.highlight')
local config = require('postmanlady.config')

local M = {}

local ns = vim.api.nvim_create_namespace('postmanlady.help')

--- A displayable keymap row: the configured key and what it does.
---@alias postmanlady.ui.HelpRow { key: string|false, desc: string }

--- Ordered help sections, each a title and the maps to display.
---@return { title: string, rows: postmanlady.ui.HelpRow[] }[]
local function sections()
  local km = config.get().keymaps
  return {
    {
      title = 'Global (any pane)',
      rows = {
        { key = km.global.send, desc = 'Send the current request' },
        { key = km.global.close, desc = 'Close the UI' },
        { key = km.global.next_pane, desc = 'Cycle to the next pane' },
        { key = km.global.prev_pane, desc = 'Cycle to the previous pane' },
        { key = km.global.focus_left, desc = 'Focus the pane on the left' },
        { key = km.global.focus_right, desc = 'Focus the pane on the right' },
        { key = km.global.help, desc = 'Toggle this help' },
      },
    },
    {
      title = 'Sidebar & response',
      rows = {
        { key = km.readonly.close, desc = 'Close the UI' },
      },
    },
    {
      title = 'Sidebar',
      rows = {
        { key = km.sidebar.select, desc = 'Open / toggle the item' },
        { key = km.sidebar.toggle, desc = 'Toggle a collection' },
        { key = km.sidebar.new_collection, desc = 'New (empty) collection' },
        { key = km.sidebar.new_request, desc = 'New request in the collection' },
        { key = km.sidebar.delete, desc = 'Delete the item' },
      },
    },
    {
      title = 'Editor',
      rows = {
        { key = km.editor.send, desc = 'Send the current request' },
        { key = km.editor.save, desc = 'Save the request to a collection' },
        { key = km.editor.add_row, desc = 'Add a row (pre-filled separator)' },
        { key = km.editor.field, desc = 'Insert mode: jump from key to value' },
        { key = km.editor.next_section, desc = 'Jump to the next section' },
        { key = km.editor.prev_section, desc = 'Jump to the previous section' },
      },
    },
  }
end

--- Build the rendered canvas and its display width.
---@return postmanlady.ui.Canvas canvas
---@return integer width
local function build()
  local canvas = Canvas.new()
  local key_width = 10

  canvas:line({ { '  postmanlady — keymaps', 'Title' } })
  canvas:blank()

  for _, section in ipairs(sections()) do
    canvas:line({ { '  ' .. section.title, 'Header' } })
    for _, row in ipairs(section.rows) do
      if row.key then
        canvas:line({
          { '    ', 'Meta' },
          { ('%-' .. key_width .. 's'):format(row.key), 'Method' },
          { row.desc, 'Meta' },
        })
      end
    end
    canvas:blank()
  end
  canvas:line({ { '  press any key to close', 'Meta' } })

  local width = 0
  for _, line in ipairs(canvas.lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  return canvas, width
end

--- The currently-open help window, if any.
---@type integer?
local help_win = nil

--- Close the help overlay if open.
function M.close()
  if help_win and vim.api.nvim_win_is_valid(help_win) then
    vim.api.nvim_win_close(help_win, true)
  end
  help_win = nil
end

--- Toggle the help overlay.
function M.toggle()
  if help_win and vim.api.nvim_win_is_valid(help_win) then
    M.close()
    return
  end

  local canvas, content_width = build()
  local buf = vim.api.nvim_create_buf(false, true)
  canvas:flush(buf, ns)

  local width = math.min(content_width + 4, vim.o.columns - 4)
  local height = math.min(canvas:count(), vim.o.lines - 4)
  help_win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    style = 'minimal',
    border = config.get().ui.border,
    title = ' Help ',
    title_pos = 'center',
  })
  vim.wo[help_win].winhighlight = 'Normal:Normal,FloatBorder:' .. highlight.group('Meta')
  vim.wo[help_win].cursorline = false

  -- Any key closes the overlay.
  vim.keymap.set('n', '<Esc>', M.close, { buffer = buf, nowait = true })
  vim.keymap.set('n', 'q', M.close, { buffer = buf, nowait = true })
  vim.api.nvim_create_autocmd({ 'BufLeave', 'WinLeave' }, {
    buffer = buf,
    once = true,
    callback = M.close,
  })
end

return M
