-- A wall-dependent speed limit. The SDK owns the physical collision pass.
-- No live map read, even when an authoritative update replaces the walls.
local function advance(s,dt)
    return {x=s.x+s.vx*dt,y=s.y+s.vy*dt,vx=s.vx,vy=s.vy}
end
return {
    version=1, collision_mode="sdk",
    capture_context=function(view,input,dt)
        if not view.geometry then return nil,"unavailable" end
        return {map=view.geometry,speed=90}
    end,
    simulate=function(s,input,dt,c)
        if input.kind=="direction" then
            local speed=c.speed
            for i=1,c.map:count() do
                local wall=c.map:get(i)
                if wall.is_solid and (s.x-wall.x)^2+(s.y-wall.y)^2 < 100 then
                    speed=speed/2
                    break
                end
            end
            local scale=speed/math.sqrt(input.dx^2+input.dy^2)
            s.vx,s.vy=input.dx*scale,input.dy*scale
        elseif input.kind=="stop" then
            s.vx,s.vy=0,0
        end
        return advance(s,dt)
    end,
    align=function(s,dt,c)
        if not c.map:count() then return nil,"unavailable" end
        return advance(s,dt)
    end,
}
