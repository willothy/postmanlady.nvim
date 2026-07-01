--- Collection model for postmanlady.nvim.
---
--- A collection is a named, ordered group of saved requests, analogous to a
--- Postman collection. Collections are pure data; persistence is handled by
--- |postmanlady.storage|.

local Request = require('postmanlady.request')

---@class postmanlady.Collection
---@field name string Unique collection name.
---@field requests postmanlady.Request[] Ordered saved requests.
local Collection = {}
Collection.__index = Collection

--- Create a collection.
---@param name string
---@param requests? postmanlady.Request[]
---@return postmanlady.Collection
function Collection.new(name, requests)
  return setmetatable({ name = name, requests = requests or {} }, Collection)
end

--- Append a request to the collection.
---@param request postmanlady.Request
function Collection:add(request)
  table.insert(self.requests, request)
end

--- Insert a request, replacing any existing request with the same non-empty
--- name. Requests without a name are always appended.
---@param request postmanlady.Request
function Collection:upsert(request)
  if request.name and request.name ~= '' then
    for index, existing in ipairs(self.requests) do
      if existing.name == request.name then
        self.requests[index] = request
        return
      end
    end
  end
  table.insert(self.requests, request)
end

--- Remove the request at the given index.
---@param index integer
---@return postmanlady.Request? removed
function Collection:remove_at(index)
  if index >= 1 and index <= #self.requests then
    return table.remove(self.requests, index)
  end
  return nil
end

--- Serialise the collection to a plain table.
---@return table
function Collection:to_table()
  return {
    name = self.name,
    requests = vim.tbl_map(function(request)
      return request:to_table()
    end, self.requests),
  }
end

--- Reconstruct a collection from a serialised table.
---@param tbl table
---@return postmanlady.Collection
function Collection.from_table(tbl)
  local requests = vim.tbl_map(function(request)
    return Request.from_table(request)
  end, tbl.requests or {})
  return Collection.new(tbl.name, requests)
end

return Collection
