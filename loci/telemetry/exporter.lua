-- ============================================================================
-- Loci2D - Telemetry CSV Exporter Module
-- Formats and writes chronological network performance logs to disk.
-- ============================================================================

local modname = ... or "loci.telemetry.exporter"
local prefix = modname:match("^(.-)telemetry%.exporter$") or "loci."
local ids = require(prefix .. "uint64")
local exporter_module = {}

local function ensure_logs_dir()
    pcall(function()
        if love and love.filesystem and love.filesystem.createDirectory then
            love.filesystem.createDirectory("logs")
        elseif os.execute then
            os.execute("mkdir -p logs 2>/dev/null")
        end
    end)
end

local function write_lines(filepath, emit)
    local ok, file = pcall(function() return io.open(filepath, "w") end)
    if ok and file then
        local written = pcall(function()
            emit(function(line) assert(file:write(line)) end)
            assert(file:flush())
        end)
        local closed, result = pcall(function() return file:close() end)
        return written and closed and result
    elseif love and love.filesystem and love.filesystem.write then
        local saved, result = pcall(function()
            local lines = {}
            emit(function(line) lines[#lines + 1] = line end)
            return love.filesystem.write(filepath, table.concat(lines))
        end)
        return saved and result
    end
    return false
end

function exporter_module.events_filepath(filepath)
    if not filepath or filepath == "" then
        local ts = os.date("%Y%m%d_%H%M%S")
        return "logs/network_stats_" .. tostring(ts) .. "_events.csv"
    end
    if filepath:match("%.[cC][sS][vV]$") then
        return (filepath:gsub("%.[cC][sS][vV]$", "_events.csv"))
    end
    return filepath .. "_events.csv"
end

function exporter_module.export_events_csv(stats, filepath)
    if not stats then return nil, "No telemetry stats available" end
    if not filepath or filepath == "" then
        filepath = exporter_module.events_filepath(nil)
    end
    ensure_logs_dir()

    local count = stats.connection_events_count or 0
    local max_events = stats.max_connection_events or 1
    local function rows(put)
        put("client_time_ms,event,operation,code,room_id,session_epoch,entity_id,same_entity,last_server_tick,resumed_server_tick,snapshot_gap_ms,recovery_ms\n")
        local start = count == max_events and stats.connection_events_index or 1
        for i = 0, count - 1 do
            local row = stats.connection_events[(start - 1 + i) % max_events + 1]
            put(string.format("%.0f,%s,%s,%s,%s,%d,%s,%s,%s,%s,%s,%s\n",
                row.client_time_ms or 0,
                tostring(row.event or ""),
                tostring(row.operation or ""),
                tostring(row.code or ""),
                ids.decimal(row.room_id or 0),
                row.session_epoch or 0,
                row.entity_id ~= nil and ids.decimal(row.entity_id) or "",
                row.same_entity == true and "true" or row.same_entity == false and "false" or "",
                row.last_server_tick ~= nil and ids.decimal(row.last_server_tick) or "",
                row.resumed_server_tick ~= nil and ids.decimal(row.resumed_server_tick) or "",
                row.snapshot_gap_ms ~= nil and string.format("%.2f", row.snapshot_gap_ms) or "",
                row.recovery_ms ~= nil and string.format("%.2f", row.recovery_ms) or ""))
        end
    end

    if write_lines(filepath, rows) then
        stats.events_dirty = false
        return filepath, count
    end
    return nil, "telemetry_write_failed"
end

function exporter_module.export_csv(stats, filepath)
    if not stats then return nil, "No telemetry stats available" end

    if not filepath or filepath == "" then
        local ts = os.date("%Y%m%d_%H%M%S")
        filepath = "logs/network_stats_" .. tostring(ts) .. ".csv"
    end

    ensure_logs_dir()

    local function rows(put)
        put("client_time_ms,server_tick,rtt_ms,jitter_ms,delta_snapshot_ms,loss_pct,fps\n")
        local start = stats.csv_count == stats.max_csv_rows and stats.csv_index or 1
        for i=0,stats.csv_count-1 do
            local row = stats.csv_rows[(start-1+i)%stats.max_csv_rows+1]
            put(string.format("%.0f,%s,%s,%s,%.2f,%.2f,%.1f\n",
                row.client_time_ms,ids.decimal(row.server_tick),
                row.rtt_ms and string.format("%.2f",row.rtt_ms) or "",
                row.jitter_ms and string.format("%.2f",row.jitter_ms) or "",
                row.delta_snapshot_ms,row.loss_pct,row.fps))
        end
    end
    if not write_lines(filepath, rows) then
        return nil, "telemetry_write_failed"
    end
    if (stats.connection_events_count or 0) > 0 then
        local ev_path = exporter_module.events_filepath(filepath)
        local ok_ev, ev_count = exporter_module.export_events_csv(stats, ev_path)
        if not ok_ev then
            return nil, "telemetry_write_failed"
        end
        stats.csv_dirty = false
        return filepath, stats.csv_count, ev_path, ev_count
    end
    stats.csv_dirty = false
    return filepath, stats.csv_count
end

return exporter_module
