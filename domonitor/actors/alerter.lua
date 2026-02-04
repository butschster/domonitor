-- Alerter Actor
-- Monitors costs and logs alerts when threshold exceeded
-- Simple logging-based alerting (no external webhooks)

local store = require("store")
local json = require("json")
local logger = require("logger")
local time = require("time")
local env = require("env")

-- Configuration
local DEFAULT_MONTHLY_THRESHOLD = 100.00  -- Alert if over $100/month
local ALERT_COOLDOWN = 3600               -- 1 hour between alerts

local function main()
    logger:info("alerter actor starting")

    -- Register for discovery
    local ok, reg_err = process.registry.register("do_alerter")
    if reg_err then
        logger:error("failed to register", {error = tostring(reg_err)})
        return 1
    end

    -- Get threshold from environment or use default
    local threshold_str = env.get("DO_COST_THRESHOLD")

    local threshold = DEFAULT_MONTHLY_THRESHOLD
    if threshold_str and #threshold_str > 0 then
        threshold = tonumber(threshold_str) or DEFAULT_MONTHLY_THRESHOLD
    end

    -- Get memory store for cooldown tracking
    local mem_store, store_err = store.get("app:state_store")
    if store_err then
        logger:error("failed to get memory store", {error = tostring(store_err)})
        return 1
    end

    logger:info("alerter ready", {
        threshold = threshold,
        cooldown_seconds = ALERT_COOLDOWN
    })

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
                return 0
            end

        elseif result.channel == inbox_ch then
            local msg = result.value

            if msg:topic() == "costs_calculated" then
                local costs = msg:payload():data()

                logger:info("checking cost threshold", {
                    monthly = costs.total_monthly,
                    threshold = threshold
                })

                -- Check if threshold exceeded
                if costs.total_monthly > threshold then
                    -- Check cooldown
                    local last_alert_json = mem_store:get("last_alert_time")
                    local last_alert = 0

                    if last_alert_json then
                        last_alert = tonumber(last_alert_json) or 0
                    end

                    local now = os.time()
                    local time_since_alert = now - last_alert

                    if time_since_alert >= ALERT_COOLDOWN then
                        -- Build breakdown summary
                        local top_droplets = {}
                        for i, item in ipairs(costs.breakdown or {}) do
                            if i <= 5 then
                                table.insert(top_droplets, string.format(
                                    "%s (%s): $%.2f",
                                    item.name,
                                    item.size,
                                    item.monthly_cost
                                ))
                            end
                        end

                        -- Log the alert
                        logger:warn("COST_ALERT: Monthly cost threshold exceeded", {
                            alert_type = "cost_threshold_exceeded",
                            total_monthly = costs.total_monthly,
                            threshold = threshold,
                            excess = costs.total_monthly - threshold,
                            total_daily = costs.total_daily,
                            total_hourly = costs.total_hourly,
                            droplet_count = costs.droplet_count,
                            top_droplets = table.concat(top_droplets, "; "),
                            timestamp = costs.timestamp
                        })

                        -- Update cooldown
                        mem_store:set("last_alert_time", tostring(now))

                        logger:info("alert logged, cooldown started", {
                            next_alert_after = now + ALERT_COOLDOWN
                        })
                    else
                        logger:info("alert suppressed by cooldown", {
                            time_since_last = time_since_alert,
                            cooldown = ALERT_COOLDOWN,
                            remaining = ALERT_COOLDOWN - time_since_alert
                        })
                    end
                else
                    logger:info("cost within threshold", {
                        monthly = costs.total_monthly,
                        threshold = threshold,
                        headroom = threshold - costs.total_monthly
                    })
                end
            end
        end
    end
end

return { main = main }
