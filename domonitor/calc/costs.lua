-- Cost Calculation Functions
-- Implements: calculate_monthly_cost, calculate_daily_cost
-- Pure business logic for cost computation

-- DigitalOcean droplet pricing (monthly USD)
-- Source: https://www.digitalocean.com/pricing/droplets
local PRICING_TABLE = {
    -- Basic droplets
    ["s-1vcpu-512mb-10gb"] = 4.00,
    ["s-1vcpu-1gb"] = 6.00,
    ["s-1vcpu-2gb"] = 12.00,
    ["s-2vcpu-2gb"] = 18.00,
    ["s-2vcpu-4gb"] = 24.00,
    ["s-4vcpu-8gb"] = 48.00,
    ["s-8vcpu-16gb"] = 96.00,

    -- General purpose
    ["g-2vcpu-8gb"] = 63.00,
    ["g-4vcpu-16gb"] = 126.00,
    ["g-8vcpu-32gb"] = 252.00,

    -- CPU-optimized
    ["c-2"] = 42.00,
    ["c-4"] = 84.00,
    ["c-8"] = 168.00,

    -- Memory-optimized
    ["m-2vcpu-16gb"] = 90.00,
    ["m-4vcpu-32gb"] = 180.00,
    ["m-8vcpu-64gb"] = 360.00,
}

-- Default price for unknown sizes (estimate)
local DEFAULT_PRICE = 10.00

-- Helper: Get price for droplet size
local function get_droplet_price(size_slug)
    return PRICING_TABLE[size_slug] or DEFAULT_PRICE
end

-- Helper: Extract size slug from droplet object
local function extract_size_slug(droplet)
    -- Handle both formats: droplet.size_slug or droplet.size.slug
    if type(droplet.size) == "table" and droplet.size.slug then
        return droplet.size.slug
    elseif droplet.size_slug then
        return droplet.size_slug
    end
    return nil
end

-- Public API: Calculate monthly costs from droplet array
-- Args: droplets (array of droplet objects)
-- Returns: {
--   total_monthly: number,
--   droplet_count: number,
--   breakdown: array of {id, name, size, status, monthly_cost, is_estimate}
-- }, error
local function calculate_monthly_cost(droplets)
    -- Validate input
    if type(droplets) ~= "table" then
        return nil, errors.new(errors.INVALID, "droplets must be a table")
    end

    local total = 0.0
    local breakdown = {}

    for _, droplet in ipairs(droplets) do
        -- Extract droplet info
        local id = droplet.id
        local name = droplet.name or "unnamed"
        local status = droplet.status or "unknown"
        local size_slug = extract_size_slug(droplet)

        if not size_slug then
            -- Skip droplets without size info but log warning
            table.insert(breakdown, {
                id = id,
                name = name,
                size = "unknown",
                status = status,
                monthly_cost = 0.0,
                is_estimate = false,
                error = "missing size information"
            })
        else
            -- Get price
            local price = get_droplet_price(size_slug)
            local is_estimate = PRICING_TABLE[size_slug] == nil

            -- Only count active and off droplets in total
            -- (off droplets still cost money on DO)
            if status == "active" or status == "off" then
                total = total + price
            end

            table.insert(breakdown, {
                id = id,
                name = name,
                size = size_slug,
                status = status,
                monthly_cost = price,
                is_estimate = is_estimate
            })
        end
    end

    return {
        total_monthly = total,
        droplet_count = #droplets,
        breakdown = breakdown
    }
end

-- Public API: Calculate daily and hourly costs from monthly
-- Args: monthly_cost (number)
-- Returns: {
--   monthly: number,
--   daily: number,
--   hourly: number
-- }, error
local function calculate_daily_cost(monthly_cost)
    -- Validate input
    if type(monthly_cost) ~= "number" then
        return nil, errors.new(errors.INVALID, "monthly_cost must be a number")
    end

    if monthly_cost < 0 then
        return nil, errors.new(errors.INVALID, "monthly_cost cannot be negative")
    end

    -- Calculate derived costs
    -- Use 30 days as average month for consistency
    local daily = monthly_cost / 30.0
    local hourly = daily / 24.0

    return {
        monthly = monthly_cost,
        daily = daily,
        hourly = hourly
    }
end

-- Export functions
return {
    calculate_monthly_cost = calculate_monthly_cost,
    calculate_daily_cost = calculate_daily_cost,
    -- Export pricing table for testing
    PRICING_TABLE = PRICING_TABLE
}
