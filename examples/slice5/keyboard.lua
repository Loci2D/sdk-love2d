-- Call after loci.update(dt), including when no keys are down.
local loci=require("loci")
local previous,x,y
return function()
    local revision=loci.get_input_revision()
    if not revision then return end
    local down=love.keyboard.isDown
    local dx=(down("d") and 1 or 0)-(down("a") and 1 or 0)
    local dy=(down("s") and 1 or 0)-(down("w") and 1 or 0)
    if revision~=previous or dx~=x or dy~=y then
        loci.send_move(dx,dy)
        previous,x,y=revision,dx,dy
    end
end
