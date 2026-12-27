-- Call once per click, after converting screen coordinates to world units.
local loci=require("loci")
return function(world_x,world_y)
    return loci.send_move_to_position(world_x,world_y)
end
