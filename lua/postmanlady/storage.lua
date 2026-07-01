--- Persistence facade for postmanlady.nvim.
---
--- Owns the in-memory registries of collections and history and delegates
--- reading/writing to a pluggable storage backend (see |postmanlady.storage.json|).
--- Mutations are expressed as granular operations — upsert or delete a single
--- collection, append or delete a single history entry — so a backend only
--- rewrites the affected data, never the whole store. Backends deal in plain
--- serialisable tables; this facade handles model conversion.

local config = require('postmanlady.config')
local Collection = require('postmanlady.collection')
local HistoryEntry = require('postmanlady.history')
local environment = require('postmanlady.environment')

--- A point-in-time view of everything a backend persists, as plain tables.
---@class postmanlady.storage.Snapshot
---@field collections table[] Serialised collections.
---@field history table[] Serialised history entries.
---@field environments table[] Serialised environments ({ name, variables }).
---@field active_env string? Active environment name.

--- The granular interface every storage backend implements.
---@class postmanlady.storage.Backend
---@field name string
---@field load fun(): postmanlady.storage.Snapshot
---@field put_collection fun(collection: table) Upsert one collection by name.
---@field delete_collection fun(name: string)
---@field append_history fun(entry: table): integer Insert, returning the new id.
---@field delete_history fun(id: integer)
---@field trim_history fun(limit: integer) Drop oldest entries beyond the limit.
---@field clear_history fun()
---@field save_environments fun(active: string?, environments: table[])

local M = {
  ---@type postmanlady.Collection[]
  _collections = {},
  ---@type postmanlady.HistoryEntry[]
  _history = {},
}

--- Whether the missing-sqlite fallback warning has been emitted.
local warned_sqlite = false

--- Resolve the active storage backend from configuration. If the sqlite
--- backend is selected but its dependency is missing, warn once and fall back
--- to json so persistence keeps working.
---@return postmanlady.storage.Backend
local function backend()
  if config.get().storage_backend == 'sqlite' then
    local sqlite = require('postmanlady.storage.sqlite')
    if sqlite.available() then
      return sqlite
    end
    if not warned_sqlite then
      warned_sqlite = true
      vim.notify(
        'postmanlady: sqlite backend unavailable (kkharji/sqlite.lua not found); '
          .. 'falling back to the json backend',
        vim.log.levels.WARN
      )
    end
  end
  return require('postmanlady.storage.json')
end

--- Load all persisted state into memory. Safe to call on every setup.
function M.load()
  local snapshot = backend().load()

  M._collections = {}
  for _, tbl in ipairs(snapshot.collections) do
    table.insert(M._collections, Collection.from_table(tbl))
  end

  M._history = {}
  for _, tbl in ipairs(snapshot.history) do
    table.insert(M._history, HistoryEntry.from_table(tbl))
  end

  local envs = {}
  for _, tbl in ipairs(snapshot.environments) do
    table.insert(envs, environment.Environment.new(tbl.name, tbl.variables or {}))
  end
  environment.load(envs, snapshot.active_env)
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

--- Return an existing collection with the given name, or create, persist, and
--- register a new empty one.
---@param name string
---@return postmanlady.Collection
function M.ensure_collection(name)
  local existing = M.find_collection(name)
  if existing then
    return existing
  end
  local collection = Collection.new(name)
  table.insert(M._collections, collection)
  backend().put_collection(collection:to_table())
  return collection
end

--- Insert or replace a request in a collection (creating the collection if
--- needed) and persist that collection.
---@param collection_name string
---@param request postmanlady.Request
function M.upsert_request(collection_name, request)
  local collection = M.ensure_collection(collection_name)
  collection:upsert(request)
  backend().put_collection(collection:to_table())
end

--- Remove the request at `index` from a collection and persist that collection.
---@param collection_name string
---@param index integer
---@return postmanlady.Request? removed
function M.remove_request(collection_name, index)
  local collection = M.find_collection(collection_name)
  if not collection then
    return nil
  end
  local removed = collection:remove_at(index)
  if removed then
    backend().put_collection(collection:to_table())
  end
  return removed
end

--- Remove a collection by name and persist the deletion.
---@param name string
---@return boolean removed
function M.remove_collection(name)
  for index, collection in ipairs(M._collections) do
    if collection.name == name then
      table.remove(M._collections, index)
      backend().delete_collection(name)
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
  entry.id = backend().append_history(entry:to_table())
  table.insert(M._history, entry)

  local limit = config.get().history_limit
  local trimmed = false
  while #M._history > limit do
    table.remove(M._history, 1)
    trimmed = true
  end
  if trimmed then
    backend().trim_history(limit)
  end
end

--- Remove the history entry at the given index and persist.
---@param index integer
---@return boolean removed
function M.remove_history(index)
  local entry = M._history[index]
  if not entry then
    return false
  end
  table.remove(M._history, index)
  if entry.id then
    backend().delete_history(entry.id)
  end
  return true
end

--- Clear all history and persist.
function M.clear_history()
  M._history = {}
  backend().clear_history()
end

--- Force any pending asynchronous writes to complete synchronously. The json
--- backend flushes on exit automatically; this is for callers that need the
--- on-disk files to be up to date immediately.
function M.flush()
  local b = backend()
  if b.flush then
    b.flush()
  end
end

--- Persist environments and the active selection.
function M.save_environments()
  local active = environment.active()
  backend().save_environments(
    active and active.name or nil,
    vim.tbl_map(function(env)
      return { name = env.name, variables = env.variables }
    end, environment.list())
  )
end

return M
