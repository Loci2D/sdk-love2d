-- Scoped prediction. Send evidence lives in network.sequence. Only intervals
-- own model data. Physical coordinates never come from the rendered entity.
local name = ... or "loci.netcode.motion"
local prefix = name:match("^(.-)netcode%.motion$") or "loci."
local ids = require(prefix .. "uint64")
local entity = require(prefix .. "entity")
local prediction = require(prefix .. "netcode.prediction")
local reconciler = require(prefix .. "netcode.reconciler")
local context = require(prefix .. "netcode.context")
local model = require(prefix .. "netcode.model")
local timeline = require(prefix .. "netcode.timeline")
local geometry = require(prefix .. "network.geometry")
local sequence = require(prefix .. "network.sequence")
local observe = require(prefix .. "telemetry.observe")
local motion = {}
local continuation = {kind="continue"}

local function distance(x,y)
    return math.sqrt(x*x+y*y)
end

local function mode(a)
    local m = a.ctx._model
    if not m.enabled then return "disabled" end
    if m.isolated then return "isolated" end
    if a.decision and a.decision.input.kind == "destination" and not m.predict_destination then
        return "destination"
    end
    return m.mode
end

local function diagnostic(a, reason)
    a.last_diagnostic = reason
    observe(a,"diagnostic",{cause=reason,gap=a.movement.gap,generation=a.ctx._generation})
end

local function release(a,step,loss)
    local p = a.physics
    if loss then
        p.missing = math.max(p.missing or step.finish,step.finish)
        local d = step.decision
        if d then
            d.lost = true
            sequence.loss(a,d.sequence,loss)
        end
    end
    geometry.release(a.geometry,step)
end

local function clear(a,reason)
    local p = a.physics
    p.epoch = p.epoch+1
    for _,s in ipairs(p.steps) do release(a,s,reason) end
    p.steps = {}
end

function motion.reset(a,previous)
    local p = previous and previous.physics
    if p then
        -- Transfer interval claims together with their single byte ledger.
        a.geometry.bytes,previous.geometry.bytes = previous.geometry.bytes,0
        previous.physics = nil
        p.state,p.active,p.ox,p.oy = nil,false,0,0
        p.transferred = true
        a.mapping = previous.mapping
    end
    a.physics = p or {steps={},epoch=0,index=0,ox=0,oy=0}
end

function motion.discard(a)
    if a.physics then clear(a) end
    a.physics = nil
end

local function present(a,s)
    local p,e = a.physics,a.ctx.entities[a.id]
    if not e then return end
    p.x,p.y = s.x+p.ox,s.y+p.oy
    e.x,e.y = p.x,p.y
    e.vx,e.vy = s.vx/p.anchor.rate,s.vy/p.anchor.rate
end

-- Preserve concurrent blockers. Only genuine history loss changes D4.
local function blockers(a,reason)
    local p,g = a.physics,a.geometry
    local causes = {[reason]=true}
    if a.movement.gap then causes.gap = true end
    if not a.revision then causes.suspended = true end
    if not p.anchor.time then causes.timing = true end
    if p.missing and (not p.anchor.time or p.anchor.time<p.missing) then causes.history_lost=true end
    if g.pending or not g.applicable then
        for _,s in ipairs(p.steps) do
            if s.dependent then causes.geometry_pending=true break end
        end
    end
    local keys = {}
    for k in pairs(causes) do keys[#keys+1]=k end
    table.sort(keys)
    return table.concat(keys,":")
end

local function fallback(a,reason)
    local p = a.physics
    if not p or not p.anchor then return end
    local causes = blockers(a,reason)
    if p.causes ~= causes then
        p.causes = causes
        observe(a,"fallback",{cause=reason,causes=causes,gap=a.movement.gap,missing=p.missing})
    end
    p.reason,p.active,p.state,p.ox,p.oy = reason,false,nil,0,0
    present(a,p.anchor.state)
end

function motion.invalidate(a,reason)
    if not a.physics then return end
    clear(a,reason)
    sequence.loss(a,a.movement.last,reason)
    diagnostic(a,reason)
    fallback(a,reason)
end

function motion.suspend(a)
    if a.physics then
        a.physics.epoch = a.physics.epoch+1
        fallback(a,"suspended")
    end
end

local function effective(a,d)
    if not d or d.refused or d.canceled or (d.dropped and not d.sequence) then return continuation end
    if d.sequence and not ids.compare_ids(a.movement.confirmed or 0,d.sequence) then return continuation end
    return d.input
end

-- Retain one opportunity per effective live interval, even during a gap.
local function capture(a,e,dt,id)
    local ctx,p,m = a.ctx,a.physics,a.ctx._model
    local d = a.decision
    local input = effective(a,d)
    local step = {start=p.target-dt,finish=p.target,dt=dt,decision=d,rate=p.anchor.rate,
        generation=id.generation,index=p.index,radius=entity.get_radius(e,ctx.netcode.default_entity_radius)}
    local g = a.geometry
    local resource = not g.pending and g.applicable or nil
    local scope = context.scope(a.codec,resource)
    local data,reason = {}
    if m.capture_context then
        data,reason = model.invoke(id,scope,"capture",m.capture_context,
            context.view(a,scope),context.copy(input),dt)
        if not model.valid(id) then return nil,"invalidated" end
    elseif scope.close then scope.close() end
    if data == nil then return nil,reason or "invalid_context" end
    step.collision = m.collision_mode == "sdk" or
        (m.mode=="default" and ctx.netcode.obstacle_collision_prediction ~= false)
    if m.mode=="default" then
        data = {speed=tonumber(e:get("move_speed") or e:get("speed")) or ctx.netcode.default_move_speed,
            restricted=prediction.is_incapacitated(e,p.anchor.tick),
            dash=ids.compare_ids(p.anchor.tick,ids.normalize(e:get("dashing_until")) or 0)}
    end
    local frozen,bytes,dependent = context.freeze(data,scope.handle,step.collision or scope.read)
    if not frozen then return nil,bytes end
    step.data,step.dependent = frozen,dependent
    if dependent and not resource then return nil,"geometry_history_lost" end
    if dependent and (g.pending or g.applicable~=resource) then return nil,"geometry_alignment_unavailable" end
    if not geometry.claim(g,step,dependent and resource or nil,bytes) then return nil,"context_capacity" end
    observe(a,"capture",{interval=step.index,dt=dt,decision=d and d.id,input=input.kind,
        bytes=bytes,version=dependent and resource.version or nil,generation=id.generation})
    return step
end

local function compatible(a,s)
    if s.generation ~= a.ctx._generation or s.rate ~= a.physics.anchor.rate then return "generation" end
    if s.decision and s.decision.input.kind=="destination" and not a.ctx._model.predict_destination then
        return "destination"
    end
    if not s.dependent then return end
    local g = a.geometry
    if not s.resource then return "geometry_history_lost" end
    if g.pending or not g.applicable then return "geometry_pending" end
    if s.resource ~= g.applicable or s.resource.identity ~= g.anchor.identity then
        return "geometry_alignment_unavailable"
    end
end

local function uniform(s,input,dt,data,rate)
    if data.restricted then
        s.vx,s.vy = 0,0
    elseif not data.dash then
        if input.kind == "direction" then
            local speed = data.speed*rate/distance(input.dx,input.dy)
            s.vx,s.vy = input.dx*speed,input.dy*speed
        elseif input.kind == "stop" then
            s.vx,s.vy = 0,0
        end
    end
    s.x,s.y = s.x+s.vx*dt,s.y+s.vy*dt
    return s
end

local function integrate(id,s,step,replay,offset)
    local a = id.owner
    local ctx,m = a.ctx,a.ctx._model
    if not model.valid(id) or ctx._in_model then return nil,"invalidated" end
    local reason = compatible(a,step)
    if reason then return nil,reason end
    if offset then
        if m.mode=="custom" and not m.align then return nil,"alignment_missing" end
        if m.mode=="default" then
            local e = ctx.entities[a.id]
            local tick = id.anchor.tick
            if step.data.restricted ~= prediction.is_incapacitated(e,tick)
                or step.data.dash ~= ids.compare_ids(tick,ids.normalize(e:get("dashing_until")) or 0) then
                return nil,"alignment_restriction"
            end
        end
    end
    if replay then
        if ctx._replay_work >= 1024 then return nil,"work" end
        ctx._replay_work = ctx._replay_work+1
    end
    local dt = offset or step.dt
    local input = offset and continuation or effective(a,step.decision)
    local phase = offset and "align" or "simulate"
    observe(a,"integration",{phase=phase,interval=step.index,input=input.kind,
        dt=dt,work=ctx._replay_work,replay=replay})
    local out
    if m.mode == "default" then
        out = uniform(s,input,dt,step.data,step.rate)
    else
        local scope = context.scope(a.codec,step.resource)
        local args = context.copy(step.data,scope.handle)
        local command = context.copy(input)
        if offset then
            out,reason = model.invoke(id,scope,phase,m.align,s,dt,args)
        else
            out,reason = model.invoke(id,scope,phase,m.simulate,s,command,dt,args)
        end
        if not model.valid(id) then return nil,"invalidated" end
        if reason=="align_unavailable" then return nil,reason end
        if rawequal(out,s) or rawequal(out,args) or rawequal(out,command) or not model.kinematics(out) then
            model.fault(a,"invalid_"..phase)
            return nil,"invalidated"
        end
        out = context.copy(out)
    end
    reason = compatible(a,step)
    if reason then return nil,reason end
    if step.collision and not (m.mode=="default" and step.data.restricted) then
        if id.resource~=step.resource then
            id.resource=step.resource
            id.obstacles=context.obstacles(a.codec,step.resource)
        end
        prediction.resolve_obstacle_collisions(out,id.obstacles,step.radius)
    end
    if not model.kinematics(out) then return nil,"invalid_kinematics" end
    observe(a,"integrated",{interval=step.index,phase=phase,replay=replay,collision=step.collision})
    return out
end

local function publish(a,s,compare)
    local ctx,p = a.ctx,a.physics
    local before,anchor = p.state,p.anchor
    if compare and before and p.active and not anchor.measured then
        local error = distance(before.x-s.x,before.y-s.y)
        local limit = ctx.netcode.snap_threshold
        local cause
        if error > limit or anchor.discontinuity then
            cause = anchor.discontinuity or "distance"
        elseif error > ctx.netcode.reconciliation_threshold then
            p.ox,p.oy = p.x-s.x,p.y-s.y
            if distance(p.ox,p.oy) > limit then cause="accumulated" end
        end
        if cause then
            p.ox,p.oy = 0,0
            observe(a,"snap",{cause=cause,tick=anchor.tick})
        end
        anchor.measured,anchor.error = true,error
        observe(a,"comparison",{tick=anchor.tick,target=p.target,estimate=anchor.time,
            before_x=before.x,before_y=before.y,x=s.x,y=s.y,error=error,
            offset=distance(p.ox,p.oy),visual_x=s.x+p.ox,visual_y=s.y+p.oy},"telemetry")
    end
    if p.reason then observe(a,"restored",{cause=p.reason,tick=anchor.tick}) end
    p.active,p.state,p.reason,p.causes = true,s,nil,nil
    present(a,s)
end

local function rebuild(a,compare)
    local p,ctx = a.physics,a.ctx
    local id = model.identity(a)
    if not model.valid(id) then return end
    p.attempt = (p.attempt or 0)+1
    local first,offset = timeline.select(p)
    local reason = not first and offset or nil
    if a.movement.gap then reason="gap" end
    if ctx._in_model then reason="invalidated" end
    if ctx._model.enabled==false or ctx._model.isolated then reason="disabled" end
    if reason then return fallback(a,reason) end
    -- Preflight the entire selection before spending any model work.
    local dependent = false
    local selected = a.geometry.applicable
    for i=first,#p.steps do
        dependent = dependent or p.steps[i].dependent
        reason = compatible(a,p.steps[i])
        if reason then return fallback(a,reason) end
    end
    observe(a,"selection",{tick=p.anchor.tick,estimate=p.anchor.time,target=p.target,
        offset=offset,interval=p.steps[first] and p.steps[first].index,generation=id.generation})
    local s = context.copy(p.anchor.state)
    for i=first,#p.steps do
        s,reason = integrate(id,s,p.steps[i],true,i==first and offset>0 and offset or nil)
        if not model.valid(id) then return end
        if dependent and (a.geometry.pending or selected ~= a.geometry.applicable) then
            return fallback(a,a.geometry.pending and "geometry_pending" or "geometry_alignment_unavailable")
        end
        if not s then
            diagnostic(a,reason)
            return fallback(a,reason)
        end
    end
    if model.valid(id) and not a.movement.gap then
        observe(a,"publication",{tick=p.anchor.tick,attempt=p.attempt,target=p.target})
        publish(a,s,compare)
    end
end

local function prune(a,adding)
    local p = a.physics
    while p.steps[1] do
        local s = p.steps[1]
        if p.anchor.time and s.finish <= p.anchor.time+timeline.epsilon(p.target) then
            release(a,table.remove(p.steps,1))
        elseif p.target-s.start > 2 or adding and #p.steps >= 512 then
            release(a,table.remove(p.steps,1),"interval_capacity")
            diagnostic(a,"interval_capacity")
            fallback(a,"history_lost")
        else break end
    end
end

function motion.commit(a,e,tick)
    local ctx,p = a.ctx,a.physics
    model.sync(ctx)
    local rate,old = ctx.server_tick_rate,p.anchor
    local t,quality = timeline.estimate(a,tick,rate,a.received)
    local state = {x=e.server_x or 0,y=e.server_y or 0,
        vx=(e.server_vx or 0)*rate,vy=(e.server_vy or 0)*rate}
    local props = context.copy(e.properties)
    local anchor = {tick=tick,time=t,rate=rate,state=state,properties=props,
        version=a.geometry.anchor.version}
    if old and (props.teleport_id ~= old.properties.teleport_id or
        props.respawn_id ~= old.properties.respawn_id or
        (old.properties.is_dead and not props.is_dead)) then anchor.discontinuity="forced" end
    p.anchor = anchor
    local restored = p.revision ~= a.revision
    p.revision = a.revision
    observe(a,"anchor",{tick=tick,estimate=t,receipt=a.received,rate=rate,quality=quality,
        x=state.x,y=state.y,vx=state.vx,vy=state.vy,version=anchor.version})
    if not a.revision then return fallback(a,"suspended") end
    local current = mode(a)
    if current ~= "default" and current ~= "custom" then
        p.target = a.received
        if current=="legacy" then return end
        return fallback(a,current)
    end
    local transferred = p.transferred
    p.transferred = nil
    if transferred and old and old.rate==rate and not anchor.discontinuity
        and t and p.target and t<=p.target and a.profile~="LEGACY_UNSCOPED" then
        prune(a)
        return rebuild(a,false)
    end
    if not old or restored or old.rate ~= rate or anchor.discontinuity then
        if anchor.discontinuity then observe(a,"snap",{tick=tick,cause="forced"}) end
        clear(a)
        p.target,p.missing,p.ox,p.oy = a.received,nil,0,0
        if a.movement.gap then return fallback(a,"gap") end
        return publish(a,state,false)
    end
    if a.profile=="LEGACY_UNSCOPED" then
        -- Positional correction only, without a timeline or an ACK queue.
        if p.active then
            local dx,dy = p.state.x-state.x,p.state.y-state.y
            local error = distance(dx,dy)
            if error > ctx.netcode.snap_threshold then p.ox,p.oy=0,0
            elseif error > ctx.netcode.reconciliation_threshold then
                p.ox,p.oy=p.x-state.x,p.y-state.y
                if distance(p.ox,p.oy)>ctx.netcode.snap_threshold then p.ox,p.oy=0,0 end
            end
        end
        return publish(a,state,false)
    end
    if not t or t > p.target+timeline.epsilon(p.target) then
        -- A pause or a frame clock behind the server has no common target.
        -- Rebase subsequent steps, never score the skipped comparison.
        if t and t-p.target > .05 then
            p.target = a.received
            p.missing = p.target
        end
        return fallback(a,"timing")
    end
    prune(a)
    rebuild(a,true)
end

function motion.refuse(a,item)
    local d = item.decision
    if not d or item.sequence ~= d.sequence or effective(a,d)==continuation then return end
    d.refused = true
    local p = a.physics
    p.epoch = p.epoch+1
    if not a.revision then return end
    p.ox,p.oy = 0,0
    local current = mode(a)
    if a.profile ~= "LEGACY_UNSCOPED" and (current=="default" or current=="custom") then
        rebuild(a,false)
    else
        fallback(a,"refused")
    end
end

function motion.prune(a,now)
    local p = a.physics
    while p.steps[1] and now>p.steps[1].start+2 do
        release(a,table.remove(p.steps,1),"interval_age")
        fallback(a,"history_lost")
    end
end

function motion.live(a,e,dt,starved)
    local ctx,p = a.ctx,a.physics
    if not p or not p.anchor or ctx._in_model then return end
    model.sync(ctx)
    local current = mode(a)
    if current == "legacy" then
        if geometry.blocked(a) then return fallback(a,"geometry_pending") end
        local id = model.identity(a)
        ctx._in_model = true
        local ok = prediction.predict_local_player(e,ctx,dt,ctx.server_tick_rate,starved)
        ctx._in_model = nil
        model.sync(ctx)
        if ok ~= false and model.valid(id) then
            reconciler.decay_error(e,dt,ctx.netcode.error_decay_rate)
        end
        return
    end
    if current ~= "custom" and current ~= "default" then
        p.target = (p.target or a.received)+dt
        p.missing = p.target
        return fallback(a,current)
    end
    local scoped = a.profile ~= "LEGACY_UNSCOPED"
    if not p.target then p.target=a.received end
    if starved then
        p.target=p.target+dt
        p.missing=p.target
        e.vx,e.vy = 0,0
        return
    end
    if ctx.server_tick_rate ~= p.anchor.rate then return fallback(a,"rate_change") end
    if p.active and p.anchor.time and p.target+dt-p.anchor.time > .5+timeline.epsilon(p.target) then
        fallback(a,"horizon")
    end
    if scoped and (p.reason=="work" or p.reason=="geometry_pending") then
        local id = model.identity(a)
        rebuild(a,false)
        if not model.valid(id) then return end
    end
    if a ~= ctx._active or not a.revision or dt==0 then return end
    if dt>2 then
        p.target=p.target+dt
        p.missing=p.target
        return fallback(a,"interval_age")
    end
    p.target,p.index = p.target+dt,p.index+1
    local decay = math.exp(-ctx.netcode.error_decay_rate*dt)
    p.ox,p.oy = p.ox*decay,p.oy*decay
    prune(a,true)
    local id = model.identity(a)
    local step,reason = capture(a,e,dt,id)
    if not model.valid(id) then
        if a.physics==p and p.anchor==id.anchor and a.revision==id.revision then
            release(a,step or {finish=id.target,decision=id.decision},"invalidated")
            fallback(a,"invalidated")
        end
        return
    end
    if not step then
        release(a,{finish=p.target,decision=a.decision},reason)
        diagnostic(a,reason)
        return fallback(a,reason)
    end
    if step.decision then step.decision.captured=true end
    if scoped then p.steps[#p.steps+1] = step end
    p.peak = math.max(p.peak or 0,#p.steps)
    p.peak_bytes = math.max(p.peak_bytes or 0,a.geometry.bytes)
    if scoped and not p.active and not a.movement.gap and (p.reason=="model_change" or p.reason=="destination" or p.reason=="timing") then
        rebuild(a,false)
    elseif p.active and not a.movement.gap then
        local result
        result,reason = integrate(id,context.copy(p.state),step,false)
        if model.valid(id) then
            if result then publish(a,result,false) else fallback(a,reason) end
        end
    elseif a.movement.gap then fallback(a,"gap") end
    if not scoped then release(a,step) end
end

motion.authoritative = fallback
function motion.cancel(a,d)
    d.canceled = true
    if a.physics then
        a.physics.epoch=a.physics.epoch+1
        if d.captured then fallback(a,"canceled") end
        observe(a,"canceled",{decision=d.id})
    end
end
return motion
