--- SQLite storage backend for postmanlady.nvim.
---
--- Implements the granular storage backend interface on top of
--- [kkharji/sqlite.lua](https://github.com/kkharji/sqlite.lua), which binds
--- libsqlite3 through LuaJIT's FFI. Each operation is a targeted SQL statement,
--- so only the affected rows are written. The dependency is optional and loaded
--- lazily; selecting this backend without it installed raises a clear error.
---
--- Schema: collections and their requests are normalised into two tables;
--- history and environments keep their nested data (request snapshot, header
--- list, variable map) as JSON columns.

local config = require('postmanlady.config')

local M = {}

M.name = 'sqlite'

--- Whether the sqlite.lua dependency is importable.
---@return boolean
function M.available()
  return (pcall(require, 'sqlite'))
end

--- Lazily require sqlite.lua, raising a helpful error if it is not installed.
---@return table
local function load_sqlite()
  local ok, sqlite = pcall(require, 'sqlite')
  if not ok then
    error(
      "postmanlady: the 'sqlite' storage backend requires kkharji/sqlite.lua "
        .. '(https://github.com/kkharji/sqlite.lua) and libsqlite3. Install it, '
        .. "or set backend/storage to 'json'.",
      0
    )
  end
  return sqlite
end

--- Cached connection, keyed by database path so a changed storage_dir reopens.
local conn = { db = nil, path = nil }

--- Schema statements, run on every open (idempotent).
local schema = {
  [[CREATE TABLE IF NOT EXISTS collections (
      name TEXT PRIMARY KEY,
      position INTEGER
    )]],
  [[CREATE TABLE IF NOT EXISTS requests (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      collection TEXT NOT NULL,
      position INTEGER,
      name TEXT,
      method TEXT,
      url TEXT,
      headers TEXT,
      body TEXT
    )]],
  [[CREATE INDEX IF NOT EXISTS idx_requests_collection ON requests(collection)]],
  [[CREATE TABLE IF NOT EXISTS history (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      timestamp INTEGER,
      request TEXT,
      status INTEGER,
      time_ms REAL,
      size INTEGER,
      error TEXT
    )]],
  [[CREATE TABLE IF NOT EXISTS environments (
      name TEXT PRIMARY KEY,
      variables TEXT
    )]],
  [[CREATE TABLE IF NOT EXISTS meta (
      key TEXT PRIMARY KEY,
      value TEXT
    )]],
}

--- Open (or reuse) the database connection, ensuring the directory and schema.
---@return table db
local function db()
  local dir = config.get().storage_dir
  local dbpath = vim.fs.joinpath(dir, 'postmanlady.db')
  if conn.db and conn.path == dbpath then
    return conn.db
  end
  if conn.db then
    pcall(function()
      conn.db:close()
    end)
  end
  if vim.fn.isdirectory(dir) ~= 1 then
    vim.fn.mkdir(dir, 'p')
  end
  local sqlite = load_sqlite()
  conn.db = sqlite:open(dbpath)
  conn.path = dbpath
  for _, stmt in ipairs(schema) do
    conn.db:eval(stmt)
  end
  return conn.db
end

--- Run a query, always returning a list of rows (sqlite.lua yields `true` for
--- an empty result set).
---@param d table
---@param stmt string
---@param params? table
---@return table[]
local function query(d, stmt, params)
  local rows = d:eval(stmt, params)
  if type(rows) ~= 'table' then
    return {}
  end
  return rows
end

--- Run `fn` inside a transaction, rolling back on error.
---@param d table
---@param fn fun()
local function transact(d, fn)
  d:eval('BEGIN')
  local ok, err = pcall(fn)
  if ok then
    d:eval('COMMIT')
  else
    pcall(function()
      d:eval('ROLLBACK')
    end)
    error(err)
  end
end

--- Load all persisted data.
---@return postmanlady.storage.Snapshot
function M.load()
  local d = db()

  local collections = {}
  for _, crow in ipairs(query(d, 'SELECT name FROM collections ORDER BY position, name')) do
    local requests = {}
    for _, rrow in
      ipairs(
        query(
          d,
          'SELECT name, method, url, headers, body FROM requests WHERE collection = :c ORDER BY position, id',
          { c = crow.name }
        )
      )
    do
      table.insert(requests, {
        name = rrow.name,
        method = rrow.method,
        url = rrow.url,
        headers = rrow.headers and vim.json.decode(rrow.headers) or {},
        body = rrow.body or '',
      })
    end
    table.insert(collections, { name = crow.name, requests = requests })
  end

  local history = {}
  for _, hrow in ipairs(query(d, 'SELECT * FROM history ORDER BY id')) do
    table.insert(history, {
      id = hrow.id,
      timestamp = hrow.timestamp,
      request = hrow.request and vim.json.decode(hrow.request) or {},
      status = hrow.status,
      time_ms = hrow.time_ms,
      size = hrow.size,
      error = hrow.error,
    })
  end

  local environments = {}
  for _, erow in ipairs(query(d, 'SELECT name, variables FROM environments ORDER BY name')) do
    table.insert(environments, {
      name = erow.name,
      variables = erow.variables and vim.json.decode(erow.variables) or {},
    })
  end

  local active = query(d, "SELECT value FROM meta WHERE key = 'active_env'")
  return {
    collections = collections,
    history = history,
    environments = environments,
    active_env = active[1] and active[1].value or nil,
  }
end

--- Insert or replace a single collection and its requests.
---@param collection table Serialised collection ({ name, requests }).
function M.put_collection(collection)
  local d = db()
  transact(d, function()
    local existing =
      query(d, 'SELECT position FROM collections WHERE name = :n', { n = collection.name })
    local position
    if existing[1] then
      position = existing[1].position
    else
      local max = query(d, 'SELECT COALESCE(MAX(position), 0) + 1 AS p FROM collections')
      position = max[1] and max[1].p or 1
    end
    d:eval(
      'INSERT OR REPLACE INTO collections (name, position) VALUES (:n, :p)',
      { n = collection.name, p = position }
    )
    d:eval('DELETE FROM requests WHERE collection = :c', { c = collection.name })
    for index, request in ipairs(collection.requests or {}) do
      d:eval(
        [[INSERT INTO requests (collection, position, name, method, url, headers, body)
          VALUES (:collection, :position, :name, :method, :url, :headers, :body)]],
        {
          collection = collection.name,
          position = index,
          name = request.name,
          method = request.method,
          url = request.url,
          headers = vim.json.encode(request.headers or {}),
          body = request.body or '',
        }
      )
    end
  end)
end

--- Delete a collection and its requests by name.
---@param name string
function M.delete_collection(name)
  local d = db()
  transact(d, function()
    d:eval('DELETE FROM requests WHERE collection = :c', { c = name })
    d:eval('DELETE FROM collections WHERE name = :n', { n = name })
  end)
end

--- Append a history entry, returning its id.
---@param entry table
---@return integer id
function M.append_history(entry)
  local d = db()
  d:eval(
    [[INSERT INTO history (timestamp, request, status, time_ms, size, error)
      VALUES (:timestamp, :request, :status, :time_ms, :size, :error)]],
    {
      timestamp = entry.timestamp,
      request = vim.json.encode(entry.request or {}),
      status = entry.status,
      time_ms = entry.time_ms,
      size = entry.size,
      error = entry.error,
    }
  )
  local row = query(d, 'SELECT last_insert_rowid() AS id')
  return row[1].id
end

--- Delete a history entry by id.
---@param id integer
function M.delete_history(id)
  db():eval('DELETE FROM history WHERE id = :id', { id = id })
end

--- Drop the oldest history entries beyond the given limit.
---@param limit integer
function M.trim_history(limit)
  db():eval(
    'DELETE FROM history WHERE id NOT IN (SELECT id FROM history ORDER BY id DESC LIMIT :limit)',
    { limit = limit }
  )
end

--- Remove all history.
function M.clear_history()
  db():eval('DELETE FROM history')
end

--- Persist environments and the active selection (small, bulk-managed set).
---@param active string?
---@param environments table[]
function M.save_environments(active, environments)
  local d = db()
  transact(d, function()
    d:eval('DELETE FROM environments')
    for _, env in ipairs(environments) do
      d:eval('INSERT INTO environments (name, variables) VALUES (:n, :v)', {
        n = env.name,
        v = vim.json.encode(env.variables or {}),
      })
    end
    if active then
      d:eval("INSERT OR REPLACE INTO meta (key, value) VALUES ('active_env', :v)", { v = active })
    else
      d:eval("DELETE FROM meta WHERE key = 'active_env'")
    end
  end)
end

return M
