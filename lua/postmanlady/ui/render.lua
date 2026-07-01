--- Buffer rendering helper for postmanlady.nvim.
---
--- A Canvas accumulates highlighted lines, each built from a sequence of
--- `{ text, hl }` chunks, and flushes them to a buffer in one pass using
--- extmarks. Panes render through a Canvas so highlighting stays declarative
--- and line indices are known as content is built.
---
--- Chunk highlight names are postmanlady short names (e.g. "Method"); they are
--- resolved to the real `PostmanLady`-prefixed groups on flush.

local highlight = require('postmanlady.highlight')

---@alias postmanlady.ui.Chunk { [1]: string, [2]?: string } Text and optional highlight name.

---@class postmanlady.ui.Canvas
---@field lines string[]
---@field _marks { line: integer, col: integer, end_col: integer, hl: string }[]
local Canvas = {}
Canvas.__index = Canvas

--- Create an empty canvas.
---@return postmanlady.ui.Canvas
function Canvas.new()
  return setmetatable({ lines = {}, _marks = {} }, Canvas)
end

--- Append a line composed of highlighted chunks.
---@param chunks postmanlady.ui.Chunk[]
---@return integer line 0-based index of the appended line.
function Canvas:line(chunks)
  local text = {}
  local col = 0
  local line_index = #self.lines
  for _, chunk in ipairs(chunks) do
    local str = chunk[1]
    local hl = chunk[2]
    if hl and str ~= '' then
      table.insert(self._marks, { line = line_index, col = col, end_col = col + #str, hl = hl })
    end
    table.insert(text, str)
    col = col + #str
  end
  table.insert(self.lines, table.concat(text))
  return line_index
end

--- Append a plain, unhighlighted line.
---@param str? string
---@return integer line 0-based index.
function Canvas:raw(str)
  local line_index = #self.lines
  table.insert(self.lines, str or '')
  return line_index
end

--- Append a blank line.
---@return integer line
function Canvas:blank()
  return self:raw('')
end

--- Number of lines accumulated so far.
---@return integer
function Canvas:count()
  return #self.lines
end

--- Flush the canvas into a buffer, replacing its contents and applying
--- highlights. The buffer is left non-modifiable unless `modifiable` is true.
---@param buf integer
---@param ns integer Extmark namespace.
---@param opts? { modifiable?: boolean }
function Canvas:flush(buf, ns, opts)
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, self.lines)
  for _, mark in ipairs(self._marks) do
    pcall(vim.api.nvim_buf_set_extmark, buf, ns, mark.line, mark.col, {
      end_col = mark.end_col,
      hl_group = highlight.group(mark.hl),
    })
  end
  vim.bo[buf].modifiable = opts.modifiable == true
end

return Canvas
