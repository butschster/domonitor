local sql = require("sql")
local logger = require("logger")

local function main()
    local db, err = sql.get("app:db")
    if err then
        logger:error("failed to connect to database", {error = tostring(err)})
        return 1
    end

    -- Create cost history table
    local _, exec_err = db:execute([[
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

    if exec_err then
        db:release()
        logger:error("failed to create cost_history table", {error = tostring(exec_err)})
        return 1
    end

    logger:info("created cost_history table")

    -- Create index for time-based queries
    local _, idx_err = db:execute([[
        CREATE INDEX IF NOT EXISTS idx_cost_history_timestamp 
        ON cost_history(timestamp DESC)
    ]])

    if idx_err then
        db:release()
        logger:error("failed to create index", {error = tostring(idx_err)})
        return 1
    end

    logger:info("created timestamp index")

    db:release()
    logger:info("migration completed successfully")
    return 0
end

return { main = main }
