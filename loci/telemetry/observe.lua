-- Internal adapter. Never pass packet tables, errors, handles or user data.
return function(owner, kind, fields, series)
    local ctx = owner.ctx
    if not ctx._observe then return end
    fields = fields or {}
    fields.owner, fields.epoch, fields.incident = owner.ordinal, owner.epoch, owner.incident
    fields.revision = ctx.get_input_revision() and ctx._revision_ordinal or nil
    fields.purpose, fields.state = owner.operation, owner.state
    fields.ready = fields.revision ~= nil
    local ok, result = pcall(ctx._observe, series or "events", kind, fields)
    if not ok or result == false then ctx._capture_failed = true end
end
