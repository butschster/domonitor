-- Supervisor Actor
-- Root supervisor that monitors and restarts child actors
-- Implements "let it crash" philosophy with automatic restart

local logger = require("logger")
local time = require("time")

-- Configuration
local HEALTH_CHECK_INTERVAL = "30s"
local MAX_RESTART_DELAY = 60  -- Max backoff in seconds

local function main()
    logger:info("supervisor actor starting")

    -- Register for easy access
    local ok, reg_err = process.registry.register("do_supervisor")
    if reg_err then
        logger:error("failed to register", {error = tostring(reg_err)})
        return 1
    end

    -- Child specifications (order matters: dependencies first)
    local child_specs = {
        {
            name = "persister",
            entry = "app.domonitor:persister",
            host = "app:processes"
        },
        {
            name = "calculator",
            entry = "app.domonitor:calculator",
            host = "app:processes"
        },
        {
            name = "alerter",
            entry = "app.domonitor:alerter",
            host = "app:processes"
        },
        {
            name = "poller",
            entry = "app.domonitor:poller",
            host = "app:processes"
        }
    }

    -- State tracking
    local children = {}         -- pid → child_info
    local restart_counts = {}   -- name → count
    local last_restart = {}     -- name → timestamp

    -- Spawn a child with monitoring
    local function spawn_child(spec)
        local name = spec.name
        local entry = spec.entry
        local host = spec.host

        -- Calculate backoff delay
        local count = restart_counts[name] or 0
        local delay = 0

        if count > 0 then
            -- Exponential backoff: 2^(count-1) seconds, max 60s
            delay = math.min(2 ^ (count - 1), MAX_RESTART_DELAY)

            -- Check if we're restarting too quickly
            local last = last_restart[name]
            if last and (os.time() - last) < 5 then
                delay = delay * 2  -- Double delay if restarting within 5 seconds
            end

            if delay > 0 then
                logger:info("applying restart backoff", {
                    name = name,
                    delay = delay,
                    restart_count = count
                })
                time.sleep(tostring(delay) .. "s")
            end
        end

        -- Spawn with monitoring
        local pid, err = process.spawn_monitored(entry, host)

        if err then
            logger:error("failed to spawn child", {
                name = name,
                error = tostring(err)
            })
            return nil
        end

        -- Track child
        children[pid] = {
            name = name,
            entry = entry,
            host = host,
            started_at = os.time()
        }

        restart_counts[name] = count + 1
        last_restart[name] = os.time()

        logger:info("spawned child", {
            name = name,
            pid = tostring(pid),
            restarts = restart_counts[name]
        })

        return pid
    end

    -- Initial spawn of all children
    logger:info("spawning child actors", {count = #child_specs})
    for _, spec in ipairs(child_specs) do
        spawn_child(spec)
        -- Small delay between spawns to ensure ordering
        time.sleep("2s")
    end

    -- Set up event channels
    local events_ch = process.events()
    local inbox_ch = process.inbox()
    local health_ticker = time.ticker(HEALTH_CHECK_INTERVAL)
    local health_ch = health_ticker:channel()

    logger:info("supervisor ready, monitoring children")

    while true do
        local result = channel.select {
            events_ch:case_receive(),
            inbox_ch:case_receive(),
            health_ch:case_receive()
        }

        if result.channel == events_ch then
            local event = result.value

            if event.kind == process.event.EXIT then
                local child = children[event.pid]

                if child then
                    local uptime = os.time() - child.started_at

                    if event.result and event.result.error then
                        logger:warn("child exited with error", {
                            name = child.name,
                            pid = tostring(event.pid),
                            uptime = uptime,
                            error = tostring(event.result.error)
                        })
                    else
                        logger:info("child exited", {
                            name = child.name,
                            pid = tostring(event.pid),
                            uptime = uptime
                        })
                    end

                    -- Remove from tracking
                    children[event.pid] = nil

                    -- Find spec and restart the child
                    for _, spec in ipairs(child_specs) do
                        if spec.name == child.name then
                            spawn_child(spec)
                            break
                        end
                    end
                end

            elseif event.kind == process.event.CANCEL then
                logger:info("supervisor received cancellation")
                health_ticker:stop()

                -- Terminate all children gracefully
                for pid, child in pairs(children) do
                    logger:info("terminating child", {name = child.name})
                    process.cancel(pid, "5s")
                end

                return 0
            end

        elseif result.channel == inbox_ch then
            local msg = result.value

            if msg:topic() == "get_status" then
                -- Build status report
                local status = {
                    children = {},
                    restart_counts = restart_counts
                }

                for pid, child in pairs(children) do
                    table.insert(status.children, {
                        name = child.name,
                        pid = tostring(pid),
                        uptime = os.time() - child.started_at
                    })
                end

                -- Send response
                process.send(msg:from(), "status_response", status)

            elseif msg:topic() == "restart_child" then
                local data = msg:payload():data()
                local child_name = data.name

                -- Find and terminate the child (will auto-restart via EXIT event)
                for pid, child in pairs(children) do
                    if child.name == child_name then
                        logger:info("manually restarting child", {name = child_name})
                        process.terminate(pid)
                        break
                    end
                end
            end

        elseif result.channel == health_ch then
            -- Health check
            local count = 0
            local names = {}
            for _, child in pairs(children) do
                count = count + 1
                table.insert(names, child.name)
            end

            logger:info("health check", {
                active_children = count,
                expected = #child_specs,
                children = table.concat(names, ", ")
            })

            -- Alert if children are missing
            if count < #child_specs then
                logger:warn("missing children detected", {
                    active = count,
                    expected = #child_specs
                })
            end
        end
    end
end

return { main = main }
