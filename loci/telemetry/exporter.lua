-- ============================================================================
-- Loci2D - Telemetry CSV Exporter Module
-- Formats and writes chronological network performance logs to disk.
-- ============================================================================

local modname = ... or "loci.telemetry.exporter"
local prefix = modname:match("^(.-)telemetry%.exporter$") or "loci."
local ids = require(prefix .. "uint64")
local exporter_module = {}

function exporter_module.export_csv(stats, filepath)
    if not stats then return nil, "No telemetry stats available" end

    if not filepath or filepath == "" then
        local ts = os.date("%Y%m%d_%H%M%S")
        filepath = "logs/network_stats_" .. tostring(ts) .. ".csv"
    end

    -- Ensure directory exists cross-platform
    pcall(function()
        if love and love.filesystem and love.filesystem.createDirectory then
            love.filesystem.createDirectory("logs")
        elseif os.execute then
            os.execute("mkdir -p logs 2>/dev/null")
        end
    end)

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
    local ok,file = pcall(function() return io.open(filepath,"w") end)
    if ok and file then
        local written = pcall(function()
            rows(function(line) assert(file:write(line)) end)
            assert(file:flush())
        end)
        local closed,result = pcall(function() return file:close() end)
        if written and closed and result then
            stats.csv_dirty = false
            return filepath, stats.csv_count
        end
    elseif love and love.filesystem and love.filesystem.write then
        local saved,result = pcall(function()
            local lines = {}
            rows(function(line) lines[#lines+1]=line end)
            return love.filesystem.write(filepath,table.concat(lines))
        end)
        if saved and result then
            stats.csv_dirty = false
            return filepath, stats.csv_count
        end
    end
    return nil,"telemetry_write_failed"
end

return exporter_module
