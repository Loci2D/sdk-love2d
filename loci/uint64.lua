-- D4.1: a single representation for protocol values and public table keys.
local ids = {}
local SAFE = 9007199254740991
local SAFE_TEXT = "9007199254740991"
local MAX = "18446744073709551615"

local function decimal_less(a, b)
    if #a ~= #b then return #a < #b end
    return a < b
end

function ids.normalize(value)
    if type(value) == "number" then
        if value >= 0 and value <= SAFE and value == math.floor(value) then
            return value == 0 and 0 or value
        end
    elseif type(value) == "string" and #value <= #MAX
        and (value == "0" or value:match("^[1-9][0-9]*$"))
        and not decimal_less(MAX, value) then
        if decimal_less(SAFE_TEXT, value) then return value end
        return tonumber(value)
    end
    return nil, "invalid uint64"
end

function ids.decimal(value)
    value = assert(ids.normalize(value))
    if type(value) == "string" then return value end
    return string.format("%.0f", value)
end

function ids.equal(a, b)
    return assert(ids.normalize(a)) == assert(ids.normalize(b))
end

-- Strict ascending predicate for table.sort. Only larger values use strings.
function ids.compare_ids(a, b)
    a = assert(ids.normalize(a))
    b = assert(ids.normalize(b))
    if type(a) ~= type(b) then return type(a) == "number" end
    if type(a) == "number" then return a < b end
    return decimal_less(a, b)
end

function ids.increment(value)
    local n, err = ids.normalize(value)
    if not n then return nil, err end
    if n == MAX then return nil, "uint64 overflow" end
    if n == SAFE then return "9007199254740992" end
    if type(n) == "number" then return n + 1 end
    local i = #n
    while i > 0 and n:byte(i) == 57 do i = i - 1 end
    local head = i == 0 and "1" or n:sub(1, i - 1) .. string.char(n:byte(i) + 1)
    return head .. string.rep("0", #n - i)
end

-- Subtract before converting to continuous units. Each limb fits in a double,
-- even when adjacent ticks straddle a carry or the public type boundary.
function ids.delta(newer, older)
    newer = assert(ids.normalize(newer))
    older = assert(ids.normalize(older))
    if type(newer) == "number" and type(older) == "number" then return newer - older end
    local a, b = ids.decimal(newer), ids.decimal(older)
    local hi = tonumber(a:sub(1, -9)) or 0
    local lo = tonumber(a:sub(-8))
    hi = hi - (tonumber(b:sub(1, -9)) or 0)
    lo = lo - tonumber(b:sub(-8))
    if lo < 0 then hi, lo = hi - 1, lo + 100000000 end
    local result = hi * 100000000 + lo
    if math.abs(result) <= SAFE then return result end
    return nil, "uint64 difference exceeds exact numeric range"
end

return ids
