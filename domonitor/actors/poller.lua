-- Poller Actor
-- Timer-driven actor that polls DigitalOcean API
-- Sends droplet data to Calculator and Persister

local funcs = require("funcs")
local time = require("time")
local logger = require("logger")
local env = require("env")

-- Configuration
local POLL_INTERVAL = "5m"  -- Poll every 5 minutes
local INITIAL_DELAY = "10s" -- Wait before first poll

local function main()
    logger:info("poller actor starting")

    -- Register for easy discovery
    local ok, reg_err = process.registry.register("do_poller")
    if reg_err then
        logger:error("failed to register", {error = tostring(reg_err)})
        return 1
    end

    -- Verify API token is available
    local token = env.get("DO_API_TOKEN")
    if not token or #token == 0 then
        logger:error("DO_API_TOKEN not configured in environment")
        return 1
    end

    -- Wait for calculator and persister to be ready
    logger:info("waiting for downstream actors", {delay = INITIAL_DELAY})
    time.sleep(INITIAL_DELAY)

    -- Lookup downstream actors
    local calculator_pid, calc_err = process.registry.lookup("do_calculator")
    if calc_err then
        logger:error("calculator not found", {error = tostring(calc_err)})
        return 1
    end

    local persister_pid, pers_err = process.registry.lookup("do_persister")
    if pers_err then
        logger:error("persister not found", {error = tostring(pers_err)})
        return 1
    end

    logger:info("connected to downstream actors", {
        calculator = tostring(calculator_pid),
        persister = tostring(persister_pid)
    })

    -- Create ticker for periodic polling
    local ticker = time.ticker(POLL_INTERVAL)
    local ticker_ch = ticker:channel()
    local events_ch = process.events()

    -- Poll immediately on start, then on ticker
    local should_poll = true

    while true do
        if should_poll then
            -- Fetch droplets from DigitalOcean
            logger:info("fetching droplets from DigitalOcean API")

            local result, err = funcs.new():call("app.domonitor:fetch_droplets")

            if err then
                logger:error("failed to fetch droplets", {error = tostring(err)})
            else
                local droplets = result.droplets or {}
                local timestamp = os.time()

                logger:info("fetched droplets", {
                    count = #droplets,
                    timestamp = timestamp
                })

                -- Send to calculator for cost computation
                process.send(calculator_pid, "droplets_fetched", {
                    droplets = droplets,
                    timestamp = timestamp
                })

                -- Also send raw data to persister for archival
                process.send(persister_pid, "droplets_fetched", {
                    droplets = droplets,
                    timestamp = timestamp
                })
            end

            should_poll = false
        end

        -- Wait for next event
        local result = channel.select {
            ticker_ch:case_receive(),
            events_ch:case_receive()
        }

        if result.channel == ticker_ch then
            -- Time to poll again
            should_poll = true

        elseif result.channel == events_ch then
            local event = result.value

            if event.kind == process.event.CANCEL then
                logger:info("received cancellation, shutting down")
                ticker:stop()
                return 0
            end
        end
    end
end

return { main = main }
