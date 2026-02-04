-- HTTP Handlers for Cost API
-- Provides endpoints to retrieve current and historical cost data

local http = require("http")
local json = require("json")
local logger = require("logger")
local store = require("store")

-- GET /api/v1/costs/current (endpoint handler)
local function handler()
    logger:info("costs handler called")

    local res = http.response()
    res:set_header("Content-Type", "application/json")

    -- Get memory store
    local mem_store, store_err = store.get("app:state_store")
    if not mem_store then
        res:set_status(503)
        res:write(json.encode({
            error = "Service unavailable",
            message = "State store not available: " .. tostring(store_err or "unknown")
        }))
        return
    end

    -- Get costs from store
    local costs_json = mem_store:get("current_costs")

    if not costs_json or costs_json == "" then
        res:set_status(404)
        res:write(json.encode({
            error = "Not found",
            message = "No cost data available yet. Wait for the next polling cycle."
        }))
        return
    end

    local costs, decode_err = json.decode(costs_json)
    if decode_err then
        res:set_status(500)
        res:write(json.encode({
            error = "Internal error",
            message = "Failed to decode cost data: " .. tostring(decode_err)
        }))
        return
    end

    res:set_status(200)
    res:write(json.encode({
        data = costs,
        meta = {
            source = "memory_store",
            cached = true
        }
    }))
end

return {
    handler = handler
}
