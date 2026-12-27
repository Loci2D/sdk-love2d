-- ADR 0009: elapsed seconds only. Headless callers supply a monotonic source.
local clock = {}

function clock.new(source)
    if source == nil then source = love and love.timer and love.timer.getTime end
    assert(type(source) == "function", "monotonic clock source required")
    local previous
    return function()
        local now = source()
        assert(type(now) == "number" and now > -math.huge and now < math.huge,
            "invalid monotonic clock reading")
        assert(not previous or now >= previous, "monotonic clock moved backwards")
        previous = now
        return now
    end
end

return clock
