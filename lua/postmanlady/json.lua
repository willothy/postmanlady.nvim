--- JSON pretty-printing for postmanlady.nvim.
---
--- Reflows a JSON document's whitespace with a hand-written scanner rather than
--- decoding and re-encoding, so key order and exact value formatting (number
--- representation, string escapes) are preserved. Only structurally valid JSON
--- is reformatted; anything else is returned unchanged.

local M = {}

--- Return the index of the next non-whitespace character at or after `i`,
--- along with the character itself.
---@param s string
---@param i integer
---@return integer index
---@return string char
local function next_nonws(s, i)
  local n = #s
  while i <= n do
    local c = s:sub(i, i)
    if c ~= ' ' and c ~= '\t' and c ~= '\n' and c ~= '\r' then
      return i, c
    end
    i = i + 1
  end
  return i, ''
end

--- Consume a JSON string token starting at the opening quote `i`, returning the
--- token text and the index just past the closing quote.
---@param s string
---@param i integer
---@return string token
---@return integer next_index
local function read_string(s, i)
  local n = #s
  local j = i + 1
  while j <= n do
    local c = s:sub(j, j)
    if c == '\\' then
      j = j + 2
    elseif c == '"' then
      break
    else
      j = j + 1
    end
  end
  return s:sub(i, j), j + 1
end

--- Pretty-print a JSON document. Returns the input unchanged if it is not valid
--- JSON.
---@param input string
---@param indent_unit? string Indentation per level (default two spaces).
---@return string
function M.prettify(input, indent_unit)
  indent_unit = indent_unit or '  '
  local ok = pcall(vim.json.decode, input)
  if not ok then
    return input
  end

  local out = {}
  local depth = 0
  local i = 1
  local n = #input

  local function indent()
    return indent_unit:rep(depth)
  end

  while i <= n do
    local c = input:sub(i, i)

    if c == '"' then
      local token, nxt = read_string(input, i)
      table.insert(out, token)
      i = nxt
    elseif c == '{' or c == '[' then
      local close = c == '{' and '}' or ']'
      local peek_i, peek_c = next_nonws(input, i + 1)
      if peek_c == close then
        -- Empty container stays compact.
        table.insert(out, c .. close)
        i = peek_i + 1
      else
        depth = depth + 1
        table.insert(out, c .. '\n' .. indent())
        i = i + 1
      end
    elseif c == '}' or c == ']' then
      depth = depth - 1
      table.insert(out, '\n' .. indent() .. c)
      i = i + 1
    elseif c == ',' then
      table.insert(out, ',\n' .. indent())
      i = i + 1
    elseif c == ':' then
      table.insert(out, ': ')
      i = i + 1
    elseif c == ' ' or c == '\t' or c == '\n' or c == '\r' then
      -- Collapse existing structural whitespace.
      i = i + 1
    else
      table.insert(out, c)
      i = i + 1
    end
  end

  return table.concat(out)
end

return M
