-- Calculator Actor
-- Stateless actor that computes costs from droplet data
-- Receives droplets_fetched, sends costs_calculated

local funcs = require("funcs")
local logger = require("logger")
local time = require("time")

local function main()
    logger:info("calculator actor starting")

    -- Register for discovery
    local ok, reg_err = process.registry.register("do_calculator")
    if reg_err then
        logger:error("failed to register", {error = tostring(reg_err)})
        return 1
    end

    -- Wait for downstream actors to be ready
    logger:info("waiting for downstream actors")
    time.sleep("5s")

    -- Lookup persister
    local persister_pid, pers_err = process.registry.lookup("do_persister")
    if pers_err then
        logger:warn("persister not found yet", {error = tostring(pers_err)})
        -- Continue anyway, will fail to send but won't crash
    end

    -- Lookup alerter (will be implemented in Stage 5)
    local alerter_pid, alert_err = process.registry.lookup("do_alerter")
    if alert_err then
        logger:warn("alerter not found yet", {error = tostring(alert_err)})
        -- Continue anyway
    end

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

            if msg:topic() == "droplets_fetched" then
                local data = msg:payload():data()
                local droplets = data.droplets
                local timestamp = data.timestamp

                logger:info("calculating costs", {droplet_count = #droplets})

                -- Calculate monthly costs
                local monthly_result, monthly_err = funcs.new():call(
                    "app.domonitor:calculate_monthly_cost",
                    droplets
                )

                if monthly_err then
                    logger:error("failed to calculate monthly cost", {
                        error = tostring(monthly_err)
                    })
                else
                    -- Calculate daily/hourly
                    local daily_result, daily_err = funcs.new():call(
                        "app.domonitor:calculate_daily_cost",
                        monthly_result.total_monthly
                    )

                    if daily_err then
                        logger:error("failed to calculate daily cost", {
                            error = tostring(daily_err)
                        })
                    else
                        -- Combine results
                        local costs = {
                            timestamp = timestamp,
                            total_monthly = daily_result.monthly,
                            total_daily = daily_result.daily,
                            total_hourly = daily_result.hourly,
                            droplet_count = monthly_result.droplet_count,
                            breakdown = monthly_result.breakdown
                        }

                        logger:info("costs calculated", {
                            monthly = costs.total_monthly,
                            daily = costs.total_daily
                        })

                        -- Send to persister
                        if persister_pid then
                            process.send(persister_pid, "costs_calculated", costs)
                        end

                        -- Send to alerter (will be implemented in Stage 5)
                        if alerter_pid then
                            process.send(alerter_pid, "costs_calculated", costs)
                        end
                    end
                end
            end
        end
    end
end

return { main = main }
