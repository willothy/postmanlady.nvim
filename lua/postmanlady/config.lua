--- Configuration handling for postmanlady.nvim.
---
--- Holds the default configuration and merges user-supplied overrides into it.
--- The resolved configuration is stored on the module and accessed through
--- |postmanlady.config.get|.

local M = {}

--- Icons used throughout the UI. All glyphs are Nerd Font codepoints, built from
--- their code points via |nr2char()| so the source stays ASCII and the
--- multibyte glyphs cannot be lost in transit. Users without a patched font
--- should override these with plain-text equivalents. The chosen code points
--- are all in the classic Font Awesome range shipped by every Nerd Font.
---@param cp integer
---@return string
local function glyph(cp)
  return vim.fn.nr2char(cp)
end

---@class postmanlady.Config.Icons
local default_icons = {
  collection = glyph(0xF1B3), -- nf-fa-cubes
  request = glyph(0xF15C), -- nf-fa-file_text
  folder_closed = glyph(0xF07B), -- nf-fa-folder
  folder_open = glyph(0xF07C), -- nf-fa-folder_open
  history = glyph(0xF1DA), -- nf-fa-history
  environment = glyph(0xF0AC), -- nf-fa-globe
  method = glyph(0xF0E7), -- nf-fa-bolt
  send = glyph(0xF1D8), -- nf-fa-paper_plane
  chevron_closed = glyph(0xF0DA), -- nf-fa-caret_right
  chevron_open = glyph(0xF0D7), -- nf-fa-caret_down
}

--- Highlight-group configuration. Values map postmanlady groups to either an
--- existing highlight group (string) or an explicit highlight definition
--- (table, passed verbatim to |nvim_set_hl()|).
---@class postmanlady.Config.Highlights
local default_highlights = {
  Title = { link = 'Title' },
  Method = { link = 'Function' },
  Url = { link = 'Underlined' },
  Header = { link = 'Identifier' },
  StatusOk = { link = 'DiagnosticOk' },
  StatusRedirect = { link = 'DiagnosticInfo' },
  StatusClientError = { link = 'DiagnosticWarn' },
  StatusServerError = { link = 'DiagnosticError' },
  Meta = { link = 'Comment' },
  Selection = { link = 'Visual' },
  Icon = { link = 'Special' },
  Warn = { link = 'DiagnosticWarn' },

  -- Per-method colours (used as coloured text and as filled badges).
  MethodGet = { link = 'DiagnosticOk' },
  MethodPost = { link = 'DiagnosticInfo' },
  MethodPut = { link = 'DiagnosticWarn' },
  MethodPatch = { link = 'DiagnosticWarn' },
  MethodDelete = { link = 'DiagnosticError' },
  MethodHead = { link = 'Comment' },
  MethodOptions = { link = 'Comment' },

  -- Pane chrome.
  Panel = { link = 'NormalFloat' },
  CursorLine = { link = 'CursorLine' },
  Separator = { link = 'WinSeparator' },
  Accent = { link = 'Special' },
}

---@class postmanlady.Config
local defaults = {
  --- Which HTTP transport backend to use.
  ---   * "curl" — full metadata (status, headers, timing, size) via `vim.system`.
  ---   * "net"  — Neovim's native `vim.net.request`; body only, no status/headers.
  ---@type "curl"|"net"
  backend = 'curl',

  --- Request timeout in milliseconds. Applies to the curl backend.
  ---@type integer
  timeout = 30000,

  --- Whether to follow HTTP redirects.
  ---@type boolean
  follow_redirects = true,

  --- Whether to verify TLS certificates. Disable only for local development.
  ---@type boolean
  verify_ssl = true,

  --- Directory used to persist collections, environments and history.
  --- Defaults to `stdpath('data')/postmanlady`.
  ---@type string
  storage_dir = vim.fs.joinpath(vim.fn.stdpath('data') --[[@as string]], 'postmanlady'),

  --- Which storage backend to persist with.
  ---   * "json"   — one JSON file per data set (no dependencies).
  ---   * "sqlite" — a single SQLite database; requires kkharji/sqlite.lua.
  ---@type "json"|"sqlite"
  storage_backend = 'json',

  --- Maximum number of entries kept in the request history.
  ---@type integer
  history_limit = 200,

  ui = {
    --- Width of the collections/history sidebar in columns.
    ---@type integer
    sidebar_width = 36,

    --- Fraction of the remaining width given to the request editor; the
    --- response viewer receives the rest. Range (0, 1).
    ---@type number
    editor_ratio = 0.5,

    --- Window border style used for any floating helpers.
    ---@type string|string[]
    border = 'rounded',

    --- Whether to pretty-print JSON response bodies.
    ---@type boolean
    pretty_print = true,

    icons = default_icons,
  },

  highlights = default_highlights,

  --- Buffer-local keymaps, grouped by the pane they apply to. Set any mapping
  --- to `false` to disable it.
  keymaps = {
    --- Mappings active in every postmanlady pane, including the editor. These
    --- use control chords so they never shadow editing keys.
    global = {
      --- Send the current request (normal and insert mode).
      send = '<C-CR>',
      --- Close the whole postmanlady UI.
      close = '<C-c>',
      --- Focus the pane to the left / right.
      focus_left = '<C-h>',
      focus_right = '<C-l>',
      --- Cycle focus between panes (normal mode, every pane).
      next_pane = '<Tab>',
      prev_pane = '<S-Tab>',
      --- Show the keymap help overlay.
      help = 'g?',
    },
    --- Extra convenience keys bound only on the read-only panes (sidebar and
    --- response), where single-letter maps are safe.
    readonly = {
      --- Close the UI.
      close = 'q',
    },
    sidebar = {
      --- Open the item under the cursor.
      select = '<CR>',
      --- Create a new (empty) collection.
      new_collection = 'a',
      --- Start a new request in the collection under the cursor.
      new_request = 'n',
      --- Delete the item under the cursor.
      delete = 'd',
      --- Toggle expansion of the tree node under the cursor.
      toggle = '<Space>',
    },
    editor = {
      --- Send the current request.
      send = '<CR>',
      --- Save the current request into the active collection.
      save = '<C-s>',
      --- Jump the cursor to the next / previous form section.
      next_section = ']]',
      prev_section = '[[',
      --- Add a new row below / above in the current section, pre-filled with
      --- the section's key/value separator.
      add_row = 'o',
      add_row_above = 'O',
      --- (Insert mode) jump from the key to the value on the current row.
      field = '<Tab>',
    },
  },
}

---@type postmanlady.Config
local config = vim.deepcopy(defaults)

--- Merge user options over the defaults and store the result.
---@param opts? postmanlady.Config
---@return postmanlady.Config
function M.setup(opts)
  config = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  return config
end

--- Return the resolved configuration.
---@return postmanlady.Config
function M.get()
  return config
end

--- Return a copy of the default configuration.
---@return postmanlady.Config
function M.defaults()
  return vim.deepcopy(defaults)
end

return M
