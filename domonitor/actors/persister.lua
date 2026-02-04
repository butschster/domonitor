-- Persister Actor
-- Persists data to database and memory store
-- Receives costs_calculated and droplets_fetched messages

local sql = require("sql")
local store = require("store")
local logger = require("logger")
local json = require("json")

local function main()
    logger:info("persister actor starting")

    -- Register for discovery
    local ok, reg_err = process.registry.register("do_persister")
    if reg_err then
        logger:error("failed to register", {error = tostring(reg_err)})
        return 1
    end

    -- Get database connection
    local db, db_err = sql.get("app:db")
    if db_err then
        logger:error("failed to connect to database", {error = tostring(db_err)})
        return 1
    end

    -- Create table if not exists
    local _, create_err = db:execute([[
        CREATE TABLE IF NOT EXISTS cost_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp INTEGER NOT NULL,
            total_monthly REAL NOT NULL,
            total_daily REAL NOT NULL,
            total_hourly REAL NOT NULL,
            droplet_count INTEGER NOT NULL,
            breakdown TEXT NOT NULL,
            created_at INTEGER DEFAULT (strftime('%s', 'now'))
        )
    ]])

    if create_err then
        logger:error("failed to create table", {error = tostring(create_err)})
        db:release()
        return 1
    end

    -- Create index
    db:execute([[
        CREATE INDEX IF NOT EXISTS idx_cost_history_timestamp
        ON cost_history(timestamp DESC)
    ]])

    logger:info("database connected, table ready")

    -- Get memory store
    local mem_store, store_err = store.get("app:state_store")
    if store_err then
        logger:error("failed to get memory store", {error = tostring(store_err)})
        db:release()
        return 1
    end

    logger:info("memory store connected")

    local inbox_ch = process.inbox()
    local events_ch = process.events()

    while true do
        local result = channel.select {
            inbox_ch:case_receive(),
            events_ch:case_receive()
        }

        if result.channel == events_ch then
            local event = result.value

            if event.kind == process.event.CANCEL then
                logger:info("received cancellation, shutting down")
                db:release()
                return 0
            end

        elseif result.channel == inbox_ch then
            local msg = result.value

            if msg:topic() == "costs_calculated" then
                local costs = msg:payload():data()

                logger:info("persisting costs", {
                    timestamp = costs.timestamp,
                    monthly = costs.total_monthly
                })

                -- Insert into database
                local _, insert_err = db:execute([[
                    INSERT INTO cost_history 
                    (timestamp, total_monthly, total_daily, total_hourly, 
                     droplet_count, breakdown)
                    VALUES (?, ?, ?, ?, ?, ?)
                ]], {
                    costs.timestamp,
                    costs.total_monthly,
                    costs.total_daily,
                    costs.total_hourly,
                    costs.droplet_count,
                    json.encode(costs.breakdown)
                })

                if insert_err then
                    logger:error("failed to insert into database", {
                        error = tostring(insert_err)
                    })
                else
                    logger:info("costs persisted to database")
                end

                -- Update current state in memory store
                local encoded_costs = json.encode(costs)
                logger:info("writing to memory store", {key = "current_costs", size = #encoded_costs})

                local set_ok, set_err = mem_store:set("current_costs", encoded_costs)

                logger:info("memory store set result", {
                    set_ok = tostring(set_ok),
                    set_err = tostring(set_err),
                    has_err = set_err ~= nil
                })

                if set_err then
                    logger:error("failed to update memory store", {
                        error = tostring(set_err)
                    })
                else
                    logger:info("current costs updated in memory")
                end

            elseif msg:topic() == "droplets_fetched" then
                -- Store raw droplet data for debugging/archival
                local data = msg:payload():data()

                local set_ok, set_err = mem_store:set(
                    "latest_droplets",
                    json.encode(data),
                    3600  -- TTL: 1 hour
                )

                if set_err then
                    logger:error("failed to store droplet data", {
                        error = tostring(set_err)
                    })
                end
            end
        end
    end
end

return { main = main }
