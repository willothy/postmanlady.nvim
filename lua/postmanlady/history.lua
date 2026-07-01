--- Request history model for postmanlady.nvim.
---
--- Each entry records a sent request together with a summary of its outcome
--- (status, timing, size, or an error). Entries are pure data; the bounded
--- in-memory list and persistence live in |postmanlady.storage|.

---@class postmanlady.HistoryEntry
---@field id? integer Stable identity assigned by the storage backend on insert.
---@field timestamp integer Unix time the request completed.
---@field request table Serialised |postmanlady.Request|.
---@field status integer HTTP status code (0 if unknown or errored).
---@field time_ms number Total request time in milliseconds.
---@field size integer Response body size in bytes.
---@field error? string Error message when the request failed.
local HistoryEntry = {}
HistoryEntry.__index = HistoryEntry

--- Create a history entry for a completed request. The `id` is left unset until
--- the entry is recorded through |postmanlady.storage|.
---@param request postmanlady.Request The request that was sent.
---@param outcome { status?: integer, time_ms?: number, size?: integer, error?: string }
---@param timestamp integer Unix time (seconds).
---@return postmanlady.HistoryEntry
function HistoryEntry.new(request, outcome, timestamp)
  return setmetatable({
    timestamp = timestamp,
    request = request:to_table(),
    status = outcome.status or 0,
    time_ms = outcome.time_ms or 0,
    size = outcome.size or 0,
    error = outcome.error,
  }, HistoryEntry)
end

--- Serialise the entry to a plain table.
---@return table
function HistoryEntry:to_table()
  return {
    id = self.id,
    timestamp = self.timestamp,
    request = self.request,
    status = self.status,
    time_ms = self.time_ms,
    size = self.size,
    error = self.error,
  }
end

--- Reconstruct an entry from a serialised table.
---@param tbl table
---@return postmanlady.HistoryEntry
function HistoryEntry.from_table(tbl)
  return setmetatable({
    id = tbl.id,
    timestamp = tbl.timestamp or 0,
    request = tbl.request or {},
    status = tbl.status or 0,
    time_ms = tbl.time_ms or 0,
    size = tbl.size or 0,
    error = tbl.error,
  }, HistoryEntry)
end

return HistoryEntry
