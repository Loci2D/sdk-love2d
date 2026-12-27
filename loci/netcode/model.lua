-- PR-04 / RF-01. Snapshot the closed v1 configuration. A consumer call is
-- a transaction boundary, including a throw after a reentrant registration.
local name = ... or "loci.netcode.model"
local prefix = name:match("^(.-)netcode%.model$") or "loci."
local context = require(prefix .. "netcode.context")
local observe = require(prefix .. "telemetry.observe")
local model = {}
local fields = {version="number", simulate="function", align="function",
    capture_context="function", collision_mode="string", predict_destination="boolean"}

local function validate(t)
    if type(t) ~= "table" or getmetatable(t) ~= nil or t.version ~= 1
        or type(t.simulate) ~= "function" then return end
    local copy = {mode="custom",collision_mode="model",predict_destination=false}
    for k,v in next,t do
        if fields[k] ~= type(v) then return end
        copy[k] = v
    end
    local collision = copy.collision_mode
    if collision == "model" or collision == "sdk" or collision == "none" then return copy end
end

local function equal(a,b)
    if a.mode ~= b.mode or a.handler ~= b.handler then return false end
    for k in pairs(fields) do if a[k] ~= b[k] then return false end end
    return true
end

function model.sync(ctx)
    if ctx._in_model then return end
    local current = ctx._model
    local next_model = ctx._next_model or current
    local enabled = ctx.netcode.prediction_enabled == true
    local changed = not equal(current,next_model) or (current.isolated and ctx._next_model)
    if changed or current.enabled ~= enabled then
        if not changed then next_model = current end
        next_model.enabled = enabled
        ctx._generation = ctx._generation + 1
        ctx._model, ctx._prediction_handler = next_model, next_model.handler
        if ctx._active then ctx._invalidate_model(ctx._active,"model_change") end
    end
    ctx._next_model = nil
    if ctx._next_policy ~= nil then
        ctx._policy,ctx._next_policy = ctx._next_policy or nil,nil
    end
end

function model.install(ctx)
    ctx._generation, ctx._model = 1, {mode="default",enabled=true}
    function ctx.set_prediction_model(t)
        local new = t == nil and {mode="default"} or validate(t)
        if not new then return false,"invalid_model" end
        ctx._next_model = new
        model.sync(ctx)
        return true
    end
    function ctx.set_prediction_handler(fn)
        if fn ~= nil and type(fn) ~= "function" then return end
        ctx._next_model = fn and {mode="legacy",handler=fn} or {mode="default"}
        model.sync(ctx)
    end
    function ctx.set_movement_policy(fn)
        if fn ~= nil and type(fn) ~= "function" then return false,"invalid_policy" end
        ctx._next_policy = fn or false
        model.sync(ctx)
        return true
    end
end

function model.identity(a)
    local ctx,p = a.ctx,a.physics
    return {owner=a, revision=a.revision, generation=ctx._generation, anchor=p.anchor,
        epoch=p.epoch, target=p.target, decision=a.decision, rate=ctx.server_tick_rate}
end

function model.valid(id)
    local a = id.owner
    local ctx,p = a.ctx,a.physics
    return ctx._active == a and id.revision and id.revision == a.revision
        and id.generation == ctx._generation and p and id.anchor == p.anchor
        and id.epoch == p.epoch and id.target == p.target and id.decision == a.decision
        and id.rate == ctx.server_tick_rate and ctx.get_input_revision() == id.revision
end

function model.fault(a, cause)
    local ctx = a.ctx
    ctx._model.isolated = true
    ctx._generation = ctx._generation + 1
    ctx._invalidate_model(a,cause)
end

-- A model must return a fresh state each time. Weak membership does not
-- prolong the lifetime of consumer objects.
local returned = setmetatable({}, {__mode="k"})
local function pack(...)
    return {n=select("#",...),...}
end

function model.invoke(id,scope,phase,fn,...)
    local a = id.owner
    local ctx = a.ctx
    if ctx._in_model or not model.valid(id) then
        if scope.close then scope.close() end
        return nil,"invalidated"
    end
    ctx._in_model = true
    local result = pack(pcall(fn,...))
    if scope.close then scope.close() end
    ctx._in_model = nil
    model.sync(ctx)
    ctx._settle()
    if not model.valid(id) then
        observe(a,"invalidated",{phase=phase})
        return nil,"invalidated"
    end
    if not result[1] then
        if phase ~= "policy" then model.fault(a,phase.."_error") end
        return nil,phase.."_error"
    end
    if phase ~= "simulate" and result.n == 3 and result[2] == nil and result[3] == "unavailable" then
        return nil,phase.."_unavailable"
    end
    if result.n ~= 2 then return nil,"invalid_"..phase end
    if (phase=="align" or phase=="simulate") and type(result[2])=="table" then
        if returned[result[2]] then return nil,"invalid_"..phase end
        returned[result[2]] = true
    end
    return result[2]
end

function model.allowed(a,input)
    local ctx = a.ctx
    model.sync(ctx)
    if not ctx._policy then return true end
    local policy = ctx._policy
    local scope = context.scope(a.codec,not a.geometry.pending and a.geometry.applicable or nil)
    local result,reason = model.invoke(model.identity(a),scope,"policy",policy,
        context.view(a,scope),context.copy(input))
    local ok = result == true and ctx._policy == policy
    if not ok then
        a.last_diagnostic = reason or (result == false and "policy_denied" or "invalid_policy_result")
    end
    observe(a,"policy",{input=input.kind,cause=ok and "allowed" or a.last_diagnostic})
    return ok
end

function model.kinematics(t)
    if type(t) ~= "table" or getmetatable(t) ~= nil then return end
    for k in next,t do
        if k ~= "x" and k ~= "y" and k ~= "vx" and k ~= "vy" then return end
    end
    return context.finite(t.x) and context.finite(t.y) and context.finite(t.vx) and context.finite(t.vy)
end

return model
