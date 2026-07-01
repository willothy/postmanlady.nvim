--- JSON file storage backend for postmanlady.nvim.
---
--- Implements the granular storage backend interface over JSON files. To keep
--- persistence off the editor's hot path, the backend holds an in-memory cache
--- (populated on load, mutated by each granular operation) and writes it back
--- with asynchronous, coalesced |vim.uv| I/O — never blocking the UI. The cache
--- is the authoritative working copy, so reads never touch disk and cannot race
--- an in-flight write. Any unflushed changes are written synchronously on exit.
---
--- A backend deals only in plain serialisable tables; the facade in
--- |postmanlady.storage| owns model conversion. Corrupt files are skipped with
--- a warning rather than aborting.

local config = require('postmanlady.config')

local M = {}

M.name = 'json'

--- Data-set keys mapped to their file names.
local files = {
  collections = 'collections.json',
  history = 'history.json',
  environments = 'environments.json',
}

--- Authoritative in-memory copy of the persisted data.
local cache = {
  ---@type table[]
  collections = {},
  ---@type table[]
  history = {},
  active_env = nil, ---@type string?
  ---@type table[]
  environments = {},
  loaded = false,
}

--- Per-key write state for coalescing asynchronous writes.
local dirty = {} ---@type table<string, boolean>
local writing = {} ---@type table<string, boolean>
local exit_hooked = false

--- Absolute path to a storage file.
---@param name string
---@return string
local function path(name)
  return vim.fs.joinpath(config.get().storage_dir, name)
end

--- Ensure the storage directory exists, creating parents as needed (libuv,
--- synchronous but only does work the first time the tree is missing).
local function ensure_dir()
  local function mk(p)
    if vim.uv.fs_stat(p) then
      return
    end
    mk(vim.fs.dirname(p))
    vim.uv.fs_mkdir(p, 493) -- 0755
  end
  mk(config.get().storage_dir)
end

--- Read a file's bytes with libuv, or nil if it does not exist.
---@param file string
---@return string?
local function read_file(file)
  local fd = vim.uv.fs_open(file, 'r', 420)
  if not fd then
    return nil
  end
  local stat = vim.uv.fs_fstat(fd)
  local data = (stat and stat.size > 0) and vim.uv.fs_read(fd, stat.size, 0) or ''
  vim.uv.fs_close(fd)
  return data
end

--- Read and JSON-decode a storage file, warning if it is present but corrupt.
---@param name string
---@return any?
local function read_json(name)
  local content = read_file(path(name))
  if content == nil then
    return nil
  end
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

--- Encode the current cache for a data-set key.
---@param key string
---@return string
local function encode(key)
  if key == 'collections' then
    return vim.json.encode(cache.collections)
  elseif key == 'history' then
    return vim.json.encode(cache.history)
  end
  return vim.json.encode({ active = cache.active_env, environments = cache.environments })
end

--- Write bytes to a path synchronously via libuv.
---@param file string
---@param data string
local function write_sync(file, data)
  ensure_dir()
  local fd = vim.uv.fs_open(file, 'w', 420) -- 0644
  if not fd then
    return
  end
  vim.uv.fs_write(fd, data, 0)
  vim.uv.fs_close(fd)
end

--- Flush every dirty data set synchronously (used on exit).
local function flush_all_sync()
  for key in pairs(files) do
    if dirty[key] or writing[key] then
      dirty[key] = nil
      write_sync(path(files[key]), encode(key))
    end
  end
end

--- Register a one-time hook to flush pending writes when Neovim exits.
local function hook_exit()
  if exit_hooked then
    return
  end
  exit_hooked = true
  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = vim.api.nvim_create_augroup('PostmanLadyJsonFlush', { clear = true }),
    callback = flush_all_sync,
  })
end

--- Asynchronously write the current cache for a key, coalescing bursts: if the
--- key is re-dirtied while a write is in flight, it is written again on
--- completion so the final state always lands.
---@param key string
local function flush(key)
  if writing[key] or not dirty[key] then
    return
  end
  writing[key] = true
  dirty[key] = nil
  local data = encode(key)
  local file = path(files[key])
  ensure_dir()

  vim.uv.fs_open(file, 'w', 420, function(open_err, fd)
    local function finish(err)
      writing[key] = false
      if err then
        dirty[key] = true
        vim.schedule(function()
          vim.notify(
            ('postmanlady: failed to write %s: %s'):format(files[key], err),
            vim.log.levels.ERROR
          )
        end)
      end
      if dirty[key] then
        flush(key)
      end
    end

    if open_err or not fd then
      finish(open_err or 'could not open file')
      return
    end
    vim.uv.fs_write(fd, data, function(write_err)
      vim.uv.fs_close(fd, function()
        finish(write_err)
      end)
    end)
  end)
end

--- Mark a data set dirty and schedule an asynchronous flush.
---@param key string
local function mark_dirty(key)
  hook_exit()
  dirty[key] = true
  flush(key)
end

--- Load all persisted data into the cache and return it.
---@return postmanlady.storage.Snapshot
function M.load()
  local collections = read_json('collections.json')
  local history = read_json('history.json')
  local envs = read_json('environments.json')

  cache.collections = type(collections) == 'table' and collections or {}
  cache.history = type(history) == 'table' and history or {}
  cache.environments = (type(envs) == 'table' and type(envs.environments) == 'table')
      and envs.environments
    or {}
  cache.active_env = type(envs) == 'table' and envs.active or nil
  cache.loaded = true

  return {
    collections = cache.collections,
    history = cache.history,
    environments = cache.environments,
    active_env = cache.active_env,
  }
end

--- Ensure the cache has been populated before a mutation.
local function ensure_loaded()
  if not cache.loaded then
    M.load()
  end
end

--- Insert or replace a single collection (identified by name).
---@param collection table
function M.put_collection(collection)
  ensure_loaded()
  for index, existing in ipairs(cache.collections) do
    if existing.name == collection.name then
      cache.collections[index] = collection
      mark_dirty('collections')
      return
    end
  end
  table.insert(cache.collections, collection)
  mark_dirty('collections')
end

--- Delete a collection by name.
---@param name string
function M.delete_collection(name)
  ensure_loaded()
  local kept = {}
  for _, collection in ipairs(cache.collections) do
    if collection.name ~= name then
      table.insert(kept, collection)
    end
  end
  cache.collections = kept
  mark_dirty('collections')
end

--- Next available history id (max existing + 1).
---@return integer
local function next_history_id()
  local max = 0
  for _, entry in ipairs(cache.history) do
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
  ensure_loaded()
  entry.id = next_history_id()
  table.insert(cache.history, entry)
  mark_dirty('history')
  return entry.id
end

--- Delete a history entry by id.
---@param id integer
function M.delete_history(id)
  ensure_loaded()
  local kept = {}
  for _, entry in ipairs(cache.history) do
    if entry.id ~= id then
      table.insert(kept, entry)
    end
  end
  cache.history = kept
  mark_dirty('history')
end

--- Drop the oldest history entries beyond the given limit.
---@param limit integer
function M.trim_history(limit)
  ensure_loaded()
  while #cache.history > limit do
    table.remove(cache.history, 1)
  end
  mark_dirty('history')
end

--- Remove all history.
function M.clear_history()
  ensure_loaded()
  cache.history = {}
  mark_dirty('history')
end

--- Persist environments and the active selection.
---@param active string?
---@param environments table[]
function M.save_environments(active, environments)
  ensure_loaded()
  cache.active_env = active
  cache.environments = environments
  mark_dirty('environments')
end

--- Synchronously flush any pending writes. Used on exit and by tests that need
--- to observe the files immediately.
function M.flush()
  flush_all_sync()
end

return M
