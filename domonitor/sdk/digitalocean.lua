-- DigitalOcean SDK Functions
-- Implements: fetch_droplets, fetch_droplet
-- API client for DigitalOcean droplet monitoring

local http_client = require("http_client")
local json = require("json")
local env = require("env")

-- Constants
local DO_API_BASE = "https://api.digitalocean.com/v2"
local DEFAULT_TIMEOUT = "30s"

-- Helper: Get API token from environment
local function get_api_token()
    local token = env.get("DO_API_TOKEN")
    if not token or #token == 0 then
        return nil, errors.new(errors.INVALID, "DO_API_TOKEN not configured in environment")
    end
    return token
end

-- Helper: Make authenticated request to DO API
local function do_request(method, path, options)
    local token, err = get_api_token()
    if err then
        return nil, err
    end

    local url = DO_API_BASE .. path

    local opts = options or {}
    opts.headers = opts.headers or {}
    opts.headers["Authorization"] = "Bearer " .. token
    opts.headers["Content-Type"] = "application/json"
    opts.timeout = opts.timeout or DEFAULT_TIMEOUT

    local resp, req_err = http_client.request(method, url, opts)
    if req_err then
        return nil, errors.new(errors.INTERNAL, "API request failed: " .. tostring(req_err))
    end

    -- Check HTTP status
    if resp.status_code < 200 or resp.status_code >= 300 then
        local msg = string.format("API returned status %d: %s", resp.status_code, resp.body)
        return nil, errors.new(errors.INTERNAL, msg)
    end

    -- Parse JSON response
    local data, parse_err = json.decode(resp.body)
    if parse_err then
        return nil, errors.new(errors.INTERNAL, "Failed to parse JSON: " .. tostring(parse_err))
    end

    return data
end

-- Public API: Fetch all droplets
-- Returns: {droplets = [...], meta = {...}}, error
local function fetch_droplets()
    local data, err = do_request("GET", "/droplets")
    if err then
        return nil, err
    end

    -- Validate response structure
    if not data.droplets then
        return nil, errors.new(errors.INTERNAL, "Invalid response: missing droplets field")
    end

    return {
        droplets = data.droplets,
        meta = data.meta or {},
        links = data.links or {}
    }
end

-- Public API: Fetch single droplet by ID
-- Args: droplet_id (number or string)
-- Returns: {droplet = {...}}, error
local function fetch_droplet(droplet_id)
    if not droplet_id then
        return nil, errors.new(errors.INVALID, "droplet_id is required")
    end

    local path = "/droplets/" .. tostring(droplet_id)
    local data, err = do_request("GET", path)
    if err then
        return nil, err
    end

    -- Validate response structure
    if not data.droplet then
        return nil, errors.new(errors.INTERNAL, "Invalid response: missing droplet field")
    end

    return {
        droplet = data.droplet
    }
end

-- Export functions
return {
    fetch_droplets = fetch_droplets,
    fetch_droplet = fetch_droplet
}
