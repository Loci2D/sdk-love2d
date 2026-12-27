-- Register with loci.set_prediction_model(require("examples.slice5.acceleration")).
-- Acceleration belongs only to a direction, braking only to an explicit stop.
local function coast(s,dt)
    return {x=s.x+s.vx*dt,y=s.y+s.vy*dt,vx=s.vx,vy=s.vy}
end
local function approach(v,target,step)
    return v+math.max(-step,math.min(step,target-v))
end
return {
    version=1, collision_mode="sdk",
    capture_context=function(view,input,dt)
        if view.properties.physics_pending then return nil,"unavailable" end
        return {acceleration=600,braking=900,speed=120}
    end,
    align=function(s,dt,c) return coast(s,dt) end,
    simulate=function(s,input,dt,c)
        if input.kind=="direction" then
            local speed=c.speed/math.sqrt(input.dx^2+input.dy^2)
            s.vx=approach(s.vx,input.dx*speed,c.acceleration*dt)
            s.vy=approach(s.vy,input.dy*speed,c.acceleration*dt)
        elseif input.kind=="stop" then
            s.vx=approach(s.vx,0,c.braking*dt)
            s.vy=approach(s.vy,0,c.braking*dt)
        end
        return coast(s,dt)
    end,
}
