--- On-disk persistence for postmanlady.nvim.
---
--- Owns the in-memory registries of collections and history and reads/writes
--- them, along with environments, as JSON files under the configured storage
--- directory. Corrupt files are skipped with a warning rather than aborting.

local config = require('postmanlady.config')
local Collection = require('postmanlady.collection')
local HistoryEntry = require('postmanlady.history')
local environment = require('postmanlady.environment')

local M = {
  ---@type postmanlady.Collection[]
  _collections = {},
  ---@type postmanlady.HistoryEntry[]
  _history = {},
}

--- Absolute path to a storage file.
---@param name string File name.
---@return string
local function path(name)
  return vim.fs.joinpath(config.get().storage_dir, name)
end

--- Read and JSON-decode a storage file, returning nil if it is absent or
--- unreadable and logging a warning if it is present but corrupt.
---@param name string
---@return any?
local function read_json(name)
  local file = path(name)
  if vim.fn.filereadable(file) ~= 1 then
    return nil
  end
  local content = table.concat(vim.fn.readfile(file), '\n')
  local ok, decoded = pcall(vim.json.decode, content, { luanil = { object = true, array = true } })
  if not ok then
    vim.notify(
      ('postmanlady: ignoring corrupt storage file %s: %s'):format(name, decoded),
      vim.log.levels.WARN
    )
    return nil
  end
  return decoded
end

--- JSON-encode a value and write it to a storage file, creating the storage
--- directory if necessary.
---@param name string
---@param value any
local function write_json(name, value)
  local dir = config.get().storage_dir
  if vim.fn.isdirectory(dir) ~= 1 then
    vim.fn.mkdir(dir, 'p')
  end
  vim.fn.writefile({ vim.json.encode(value) }, path(name))
end

--- Load all persisted state into memory. Safe to call on every setup.
function M.load()
  local collections = read_json('collections.json')
  M._collections = {}
  if type(collections) == 'table' then
    for _, tbl in ipairs(collections) do
      table.insert(M._collections, Collection.from_table(tbl))
    end
  end

  local history = read_json('history.json')
  M._history = {}
  if type(history) == 'table' then
    for _, tbl in ipairs(history) do
      table.insert(M._history, HistoryEntry.from_table(tbl))
    end
  end

  local envs = read_json('environments.json')
  if type(envs) == 'table' then
    local list = {}
    for _, tbl in ipairs(envs.environments or {}) do
      table.insert(list, environment.Environment.new(tbl.name, tbl.variables or {}))
    end
    environment.load(list, envs.active)
  end
end

--- Persist collections to disk.
function M.save_collections()
  write_json(
    'collections.json',
    vim.tbl_map(function(collection)
      return collection:to_table()
    end, M._collections)
  )
end

--- Persist history to disk.
function M.save_history()
  write_json(
    'history.json',
    vim.tbl_map(function(entry)
      return entry:to_table()
    end, M._history)
  )
end

--- Persist environments to disk.
function M.save_environments()
  local active = environment.active()
  write_json('environments.json', {
    active = active and active.name or nil,
    environments = vim.tbl_map(function(env)
      return { name = env.name, variables = env.variables }
    end, environment.list()),
  })
end

--- Return all collections.
---@return postmanlady.Collection[]
function M.collections()
  return M._collections
end

--- Find a collection by name.
---@param name string
---@return postmanlady.Collection?
function M.find_collection(name)
  for _, collection in ipairs(M._collections) do
    if collection.name == name then
      return collection
    end
  end
  return nil
end

--- Return an existing collection with the given name or create and register a
--- new one. The registry is not persisted until |storage.save_collections| is
--- called.
---@param name string
---@return postmanlady.Collection
function M.ensure_collection(name)
  local existing = M.find_collection(name)
  if existing then
    return existing
  end
  local collection = Collection.new(name)
  table.insert(M._collections, collection)
  return collection
end

--- Remove a collection by name.
---@param name string
---@return boolean removed
function M.remove_collection(name)
  for index, collection in ipairs(M._collections) do
    if collection.name == name then
      table.remove(M._collections, index)
      return true
    end
  end
  return false
end

--- Return the history entries, most recent last.
---@return postmanlady.HistoryEntry[]
function M.history()
  return M._history
end

--- Append a history entry, trimming to the configured limit, and persist.
---@param entry postmanlady.HistoryEntry
function M.record(entry)
  table.insert(M._history, entry)
  local limit = config.get().history_limit
  while #M._history > limit do
    table.remove(M._history, 1)
  end
  M.save_history()
end

--- Remove the history entry at the given index and persist.
---@param index integer
---@return boolean removed
function M.remove_history(index)
  if index >= 1 and index <= #M._history then
    table.remove(M._history, index)
    M.save_history()
    return true
  end
  return false
end

--- Clear all history and persist.
function M.clear_history()
  M._history = {}
  M.save_history()
end

return M
