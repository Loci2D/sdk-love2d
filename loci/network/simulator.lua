-- Development impairments only. The Park-Miller product is exact in binary64.
local simulator = {}

function simulator.generator(seed)
    assert(seed > 0 and seed < 2147483647 and seed == math.floor(seed))
    return function()
        seed = seed * 16807 % 2147483647
        return (seed - 1) / 2147483646
    end
end

local function sample(config)
    if not config._random then config._random = simulator.generator(1) end
    return config._random()
end

function simulator.delay(config)
    local latency = math.max(0, config.simulate_latency or 0)
    local jitter = math.max(0, config.simulate_jitter or 0)
    if jitter == 0 then return latency end
    return math.max(0, latency + (sample(config) * 2 - 1) * jitter)
end

function simulator.drop(config)
    local loss = config.simulate_packet_loss or 0
    return loss >= 1 or (loss > 0 and sample(config) < loss)
end

-- D3.7 ceilings are shared by the two owners, including a borrowed socket.
local limits = {inbound = {1024, 2097152}, outbound = {256, 524288}}

function simulator.enqueue(ctx, owner, direction, item)
    local limit = limits[direction]
    local queue = owner[direction]
    local other = ctx._active
    if other == owner then other = ctx._candidate end
    local sibling = other and other[direction]
    if #queue + (sibling and #sibling or 0) >= limit[1] then return false end
    local bytes = (queue.bytes or 0) + #item.data
    if bytes + (sibling and sibling.bytes or 0) > limit[2] then return false end
    queue.bytes = bytes
    queue[#queue+1] = item
    return true
end

function simulator.filter(queue, keep)
    local result = {}
    for _, item in ipairs(queue) do
        if keep(item) then
            result[#result+1] = item
            result.bytes = (result.bytes or 0) + #item.data
        end
    end
    return result
end

function simulator.sort(queue)
    for index, item in ipairs(queue) do item.order = index end
    table.sort(queue, function(a, b)
        if a.deliver_at == b.deliver_at then return a.order < b.order end
        return a.deliver_at < b.deliver_at
    end)
end

function simulator.pop(queue, now)
    local item = queue[1]
    if item and item.deliver_at <= now then
        table.remove(queue, 1)
        queue.bytes = (queue.bytes or #item.data) - #item.data
        return item
    end
end

return simulator
