-- Supply a fresh click for one update only. A later keyboard change takes
-- ownership. A held key or idle frame must not cancel the click.
local loci=require("loci")
local previous,x,y
return function(dx,dy,click)
    local revision=loci.get_input_revision()
    if not revision then return end
    if click then
        local ok,code=loci.send_move_to_position(click.x,click.y)
        if ok then previous,x,y=revision,dx,dy end
        return ok,code
    end
    if previous~=revision or dx~=x or dy~=y then
        loci.send_move(dx,dy)
        previous,x,y=revision,dx,dy
    end
end
