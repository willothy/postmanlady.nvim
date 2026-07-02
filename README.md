# postmanlady.nvim

A Neovim-native HTTP client with a full Postman-style UI, built on Neovim
nightly's HTTP API.

> The name is a nod to *Silicon Valley*: the first woman Dinesh shook hands with
> was the "postman-lady".

postmanlady opens a dedicated tabpage split into three panes — a
**collections/history sidebar**, an **editable request buffer**, and a
**response viewer** — so you can compose, send, and inspect HTTP requests
without leaving your editor.

```
┌──────────────────┬───────────────────────────┬───────────────────────────┐
│  environment      │ POST https://…/users      │ 201 Created  · 43 ms · 25 B │
│  backend: curl    │ Content-Type: application… │ Headers                    │
│                   │ Authorization: Bearer {{t}}│   content-type: applicatio…│
│ Collections       │                           │ Body                       │
│  ▾  APIs      (2) │ {                         │ {                          │
│      GET   /ping  │   "name": "{{name}}"      │   "ok": true               │
│      POST  /users │ }                         │ }                          │
│  History          │                           │                            │
│   200 GET  /ping  │                           │                            │
└──────────────────┴───────────────────────────┴───────────────────────────┘
```

## Requirements

- **Neovim nightly** with the `vim.net.request` HTTP API (0.13-dev or newer).
- **curl** on your `PATH` (used by both backends).

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'willothy/postmanlady.nvim',
  cmd = 'PostmanLady',
  opts = {},
}
```

`opts = {}` (or an explicit `require('postmanlady').setup{}`) is required so the
plugin can load persisted collections and apply highlights.

## Usage

Open the UI with `:PostmanLady` (toggles) or `:PostmanLady open`. The command
also accepts `close`, `toggle`, and `send`.

### The request editor

Requests are edited as a **structured form** — a method/URL line followed by
sections introduced by `─ Title ─` delimiter lines:

```
POST  https://api.example.com/users
─ Query Params ────────────────────
  active = true
─ Headers ─────────────────────────
  Content-Type  : application/json
─ Auth ────────────────────────────
  Type: bearer
  Token: {{token}}
─ Body  (json) ────────────────────
{
  "name": "{{name}}"
}
```

- The first line is the **request line**: `METHOD URL` (method optional,
  defaults to `GET`).
- **Query Params** — `key = value` rows, kept in sync with the URL's query
  string (percent-encoded automatically).
- **Headers** — `Key: Value` rows.
- **Auth** — `Type: none | bearer | basic` plus fields; generates the
  `Authorization` header. An existing Bearer/Basic auth header is surfaced here.
- **Body** — everything under the `─ Body ─` delimiter, verbatim.

Form ergonomics:

- The `─ … ─` delimiter lines are **non-editable** — the cursor snaps off them,
  and because they're real lines, content can never leak into the wrong section.
- `o` / `O` **add a row** pre-filled with the section's separator (`Key: ` for
  headers, `key = ` for params) and drop you at the key; `<Tab>` jumps from the
  key to the value.
- Leaving insert mode **re-aligns and normalises** the section columns.
- Malformed rows (missing separator or key) are **flagged inline**.
- `]]` / `[[` jump between sections.

### Variables and environments

`{{name}}` references are expanded from the active environment when a request is
sent — in the URL, header values, and body. Unresolved references are left
verbatim and reported as a warning so nothing is silently dropped.

### Keymaps

Keymaps are buffer-local per pane and fully configurable. Defaults:

| Pane              | Key                | Action                           |
| ----------------- | ------------------ | -------------------------------- |
| all (incl. editor)| `<C-CR>`           | Send the request                 |
| all (incl. editor)| `<C-c>`            | Close the UI                     |
| all (incl. editor)| `<Tab>` / `<S-Tab>`| Cycle focus between panes         |
| all (incl. editor)| `<C-h>` / `<C-l>`  | Focus the pane left / right      |
| all (incl. editor)| `g?`               | Toggle the keymap help overlay   |
| editor            | `<CR>`             | Send the request                 |
| editor            | `<C-s>`            | Save the request to a collection |
| editor            | `o` / `O`          | Add a row (pre-filled separator) |
| editor (insert)   | `<Tab>`            | Jump from the key to the value   |
| editor            | `]]` / `[[`        | Jump to next / previous section  |
| sidebar           | `<CR>`             | Open / toggle the item           |
| sidebar           | `<Space>`          | Toggle a collection              |
| sidebar           | `a`                | New (empty) collection           |
| sidebar           | `n`                | New request in the collection    |
| sidebar           | `d`                | Delete the item                  |
| sidebar, response | `q`                | Close the UI                     |

The global maps work everywhere — including the editor. `<Tab>`/`<S-Tab>` cycle
panes in normal mode; the control-chord maps never shadow editing keys.
Single-letter keys like `q` are bound only on the read-only panes. Press `g?`
in any pane for a live keymap overlay.

### Collections and history

Create a collection ahead of time with `a` in the sidebar. Saving a request
(`<C-s>`) shows a menu of your collections — or an option to create a new one —
then asks for a request name and persists it. Every send is recorded in the
history list.

Persistence goes through a pluggable storage backend, selected with
`storage_backend`:

- **`json`** (default) — one JSON file per data set under
  `stdpath('data')/postmanlady`. No dependencies; human-readable and
  git-friendly.
- **`sqlite`** — a single SQLite database (`postmanlady.db`). Requires
  [kkharji/sqlite.lua](https://github.com/kkharji/sqlite.lua) and libsqlite3;
  if it isn't available, postmanlady warns once and falls back to `json`.

Both write incrementally — only the changed collection or history entry is
persisted, not the whole store. The json backend writes asynchronously
(`vim.uv`) so saves never block the editor, and flushes any pending writes on
exit.

## Backends

postmanlady ships two transport backends:

- **`curl`** (default) — drives curl through `vim.system` and captures the full
  response: status, headers, timing, and transfer size. This is what powers the
  response viewer.
- **`net`** — Neovim's native `vim.net.request`. It is body-only: that API
  exposes no status code or headers and passes curl's `--fail`, so error
  responses arrive as errors. Select it with `backend = 'net'` if you prefer the
  native transport and only need the body.

## Configuration

Defaults (pass overrides to `setup`):

```lua
require('postmanlady').setup({
  backend = 'curl',            -- 'curl' | 'net'
  timeout = 30000,             -- request timeout (ms)
  follow_redirects = true,
  verify_ssl = true,
  storage_dir = vim.fs.joinpath(vim.fn.stdpath('data'), 'postmanlady'),
  storage_backend = 'json',    -- 'json' | 'sqlite' (sqlite needs sqlite.lua)
  history_limit = 200,
  ui = {
    sidebar_width = 36,
    editor_ratio = 0.5,        -- editor's share of the space beside the sidebar
    border = 'rounded',
    pretty_print = true,       -- pretty-print JSON response bodies
  },
  keymaps = {
    -- see :help postmanlady-keymaps
  },
})
```

See `:help postmanlady` for the full reference.

## License

MIT
