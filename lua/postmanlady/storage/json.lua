--- JSON file storage backend for postmanlady.nvim.
---
--- Persists the data as JSON files under the configured storage directory and
--- implements the granular backend interface: each operation touches only the
--- affected collection or history entry (read-modify-write of the relevant
--- file) rather than rewriting everything. A backend deals only in plain
--- serialisable tables; the facade in |postmanlady.storage| owns model
--- conversion. Corrupt files are skipped with a warning rather than aborting.

local config = require('postmanlady.config')

local M = {}

M.name = 'json'

--- Absolute path to a storage file.
---@param name string
---@return string
local function path(name)
  return vim.fs.joinpath(config.get().storage_dir, name)
end

--- Read and JSON-decode a storage file, returning nil if it is absent or
--- unreadable and warning if it is present but corrupt.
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

--- Read a storage file expected to hold a list, defaulting to an empty list.
---@param name string
---@return table[]
local function read_list(name)
  local value = read_json(name)
  return type(value) == 'table' and value or {}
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

--- Load all persisted data.
---@return postmanlady.storage.Snapshot
function M.load()
  local envs = read_json('environments.json')
  return {
    collections = read_list('collections.json'),
    history = read_list('history.json'),
    environments = (type(envs) == 'table' and type(envs.environments) == 'table')
        and envs.environments
      or {},
    active_env = type(envs) == 'table' and envs.active or nil,
  }
end

--- Insert or replace a single collection (identified by name), preserving the
--- order of the others.
---@param collection table Serialised collection ({ name, requests }).
function M.put_collection(collection)
  local collections = read_list('collections.json')
  for index, existing in ipairs(collections) do
    if existing.name == collection.name then
      collections[index] = collection
      write_json('collections.json', collections)
      return
    end
  end
  table.insert(collections, collection)
  write_json('collections.json', collections)
end

--- Delete a collection by name.
---@param name string
function M.delete_collection(name)
  local collections = read_list('collections.json')
  local kept = {}
  for _, collection in ipairs(collections) do
    if collection.name ~= name then
      table.insert(kept, collection)
    end
  end
  write_json('collections.json', kept)
end

--- Next available history id (max existing + 1).
---@param entries table[]
---@return integer
local function next_history_id(entries)
  local max = 0
  for _, entry in ipairs(entries) do
    if type(entry.id) == 'number' and entry.id > max then
      max = entry.id
    end
  end
  return max + 1
end

--- Append a history entry, assigning and returning its id.
---@param entry table
---@return integer id
function M.append_history(entry)
  local entries = read_list('history.json')
  entry.id = next_history_id(entries)
  table.insert(entries, entry)
  write_json('history.json', entries)
  return entry.id
end

--- Delete a history entry by id.
---@param id integer
function M.delete_history(id)
  local entries = read_list('history.json')
  local kept = {}
  for _, entry in ipairs(entries) do
    if entry.id ~= id then
      table.insert(kept, entry)
    end
  end
  write_json('history.json', kept)
end

--- Drop the oldest history entries beyond the given limit.
---@param limit integer
function M.trim_history(limit)
  local entries = read_list('history.json')
  if #entries <= limit then
    return
  end
  local kept = {}
  for i = #entries - limit + 1, #entries do
    table.insert(kept, entries[i])
  end
  write_json('history.json', kept)
end

--- Remove all history.
function M.clear_history()
  write_json('history.json', {})
end

--- Persist environments and the active selection. Environments are a small,
--- bulk-managed set with no per-entity mutation path, so they are written whole.
---@param active string?
---@param environments table[]
function M.save_environments(active, environments)
  write_json('environments.json', { active = active, environments = environments })
end

return M
