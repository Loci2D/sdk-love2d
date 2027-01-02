-- ============================================================================
-- Loci2D - Telemetry & Statistics Module
-- Zero-GC CircularBuffer, RFC 3550 EWMA Jitter, RTT Tracking, and Loss %
-- ============================================================================

local current_module = ... or "loci.telemetry.stats"
local prefix = current_module:match("^(.-)stats$") or ""
local ids = require(prefix:gsub("telemetry%.$", "") .. "uint64")
local exporter = require(prefix .. "exporter")

local CircularBuffer = {}
CircularBuffer.__index = CircularBuffer

function CircularBuffer.new(capacity)
    local self = setmetatable({}, CircularBuffer)
    self.capacity = capacity or 120
    self.data = {}
    for i = 1, self.capacity do
        self.data[i] = 0
    end
    self.index = 1
    self.count = 0
    return self
end

function CircularBuffer:push(val)
    self.data[self.index] = tonumber(val) or 0
    self.index = (self.index % self.capacity) + 1
    if self.count < self.capacity then
        self.count = self.count + 1
    end
end

function CircularBuffer:get_stats()
    if self.count == 0 then
        return 0, 0, 0
    end
    local sum = 0
    local min_val = self.data[1]
    local max_val = self.data[1]
    for i = 1, self.count do
        local v = self.data[i]
        sum = sum + v
        if v < min_val then min_val = v end
        if v > max_val then max_val = v end
    end
    local avg = sum / self.count
    return avg, min_val, max_val
end

function CircularBuffer:clear()
    for i = 1, self.capacity do
        self.data[i] = 0
    end
    self.index = 1
    self.count = 0
end

-- ============================================================================
-- NetworkStats Manager
-- ============================================================================
local NetworkStats = {}
NetworkStats.__index = NetworkStats
NetworkStats.CircularBuffer = CircularBuffer

local DEFAULT_MAX_CSV_ROWS = 18000 -- 10 minutes at 30 Hz / 5 minutes at 60 Hz
local DEFAULT_MAX_CONNECTION_EVENTS = 256
NetworkStats.DEFAULT_MAX_CSV_ROWS = DEFAULT_MAX_CSV_ROWS
NetworkStats.DEFAULT_MAX_CONNECTION_EVENTS = DEFAULT_MAX_CONNECTION_EVENTS

local function valid_row_limit(n)
    return type(n) == "number" and n >= 1 and n < math.huge and n == math.floor(n)
end

function NetworkStats.new(opts)
    opts = opts or {}
    local self = setmetatable({}, NetworkStats)

    local capacity = opts.capacity or 120
    self.capacity = capacity
    self.clock = opts.clock or (love and love.timer and love.timer.getTime)
    self.rtt_buffer = CircularBuffer.new(capacity)
    self.delta_snapshot_buffer = CircularBuffer.new(capacity)

    -- RTT metrics (ms)
    self.rtt = 0
    self.rtt_avg = 0
    self.rtt_min = 0
    self.rtt_max = 0

    -- Jitter RFC 3550 (EWMA filter with alpha = 1/16 = 0.0625)
    self.jitter = 0
    self.last_rtt = nil

    -- Snapshot & Frequency metrics
    self.last_snapshot_time = nil
    self.delta_snapshot_ms = 0
    self.tick_hz = 0

    -- Packet Loss & Reordering metrics (evaluated from server_tick)
    self.last_server_tick = nil
    self.total_packets_received = 0
    self.total_packets_expected = 0
    self.out_of_order_count = 0
    self.loss_pct = 0.0

    -- Bounded circular pool for CSV telemetry rows (allocated lazily up to max_csv_rows)
    self.max_csv_rows = valid_row_limit(opts.max_csv_rows) and opts.max_csv_rows or DEFAULT_MAX_CSV_ROWS
    self.csv_rows = {}
    self.csv_index = 1
    self.csv_count = 0
    self.csv_dirty = false
    self.csv_dropped = 0

    -- Bounded circular pool for sanitized connection lifecycle events (Card #175 / Issue #46)
    self.max_connection_events = valid_row_limit(opts.max_connection_events)
        and opts.max_connection_events or DEFAULT_MAX_CONNECTION_EVENTS
    self.connection_events = {}
    self.connection_events_index = 1
    self.connection_events_count = 0
    self.connection_events_dropped = 0
    self.events_dirty = false
    self._outage_episode = nil
    self.last_snapshot_gap_ms = nil
    self.last_recovery_ms = nil

    return self
end

local function push_connection_event(self, ev)
    local row = self.connection_events[self.connection_events_index]
    if not row then
        row = {}
        self.connection_events[self.connection_events_index] = row
    end
    local now = ev.now or (self.clock and self.clock()) or 0
    row.client_time_ms = math.floor(now * 1000)
    row.event = tostring(ev.event or "")
    row.operation = tostring(ev.operation or "")
    row.code = tostring(ev.code or "")
    row.room_id = ev.room_id ~= nil and assert(ids.normalize(ev.room_id)) or 0
    row.session_epoch = tonumber(ev.session_epoch) or 0
    row.entity_id = ev.entity_id ~= nil and assert(ids.normalize(ev.entity_id)) or nil
    row.same_entity = ev.same_entity
    row.last_server_tick = ev.last_server_tick ~= nil and assert(ids.normalize(ev.last_server_tick)) or nil
    row.resumed_server_tick = ev.resumed_server_tick ~= nil and assert(ids.normalize(ev.resumed_server_tick)) or nil
    row.snapshot_gap_ms = ev.snapshot_gap_ms
    row.recovery_ms = ev.recovery_ms

    if self.connection_events_count == self.max_connection_events then
        self.connection_events_dropped = self.connection_events_dropped + 1
    else
        self.connection_events_count = self.connection_events_count + 1
    end
    self.connection_events_index = (self.connection_events_index % self.max_connection_events) + 1
    self.events_dirty = true
end

function NetworkStats:clear_csv()
    self.csv_index = 1
    self.csv_count = 0
    self.csv_dirty = false
    self.csv_dropped = 0
end

function NetworkStats:clear_connection_events()
    self.connection_events_index = 1
    self.connection_events_count = 0
    self.connection_events_dropped = 0
    self.events_dirty = false
    self._outage_episode = nil
    self.last_snapshot_gap_ms = nil
    self.last_recovery_ms = nil
end

function NetworkStats:has_unexported_events()
    return self.events_dirty == true and self.connection_events_count > 0
end

function NetworkStats:has_unexported_csv()
    return (self.csv_dirty == true and self.csv_count > 0)
        or (self.events_dirty == true and self.connection_events_count > 0)
end

function NetworkStats:record_connection_loss(info)
    info = info or {}
    local now = info.now or (self.clock and self.clock()) or 0
    local last_snap_time = info.last_snapshot_time or self.last_snapshot_time
    local last_tick = info.last_server_tick ~= nil and info.last_server_tick or self.last_server_tick
    local gap_ms = last_snap_time ~= nil and math.max(0, (now - last_snap_time) * 1000.0) or nil
    self._outage_episode = {
        detected_at = now,
        recovery_started_at = nil,
        last_snapshot_time = last_snap_time,
        last_server_tick = last_tick,
        room_id = info.room_id,
        session_epoch = info.session_epoch,
        entity_id = info.entity_id,
        operation = info.operation,
    }
    push_connection_event(self, {
        now = now,
        event = "loss_detected",
        operation = info.operation,
        room_id = info.room_id,
        session_epoch = info.session_epoch,
        entity_id = info.entity_id,
        last_server_tick = last_tick,
        snapshot_gap_ms = gap_ms,
    })
end

function NetworkStats:record_recovery_started(info)
    info = info or {}
    local now = info.now or (self.clock and self.clock()) or 0
    local ep = self._outage_episode
    if ep then
        ep.recovery_started_at = ep.recovery_started_at or now
        ep.operation = info.operation or ep.operation
    else
        ep = {
            detected_at = nil,
            recovery_started_at = now,
            last_snapshot_time = info.last_snapshot_time or self.last_snapshot_time,
            last_server_tick = info.last_server_tick ~= nil and info.last_server_tick or self.last_server_tick,
            room_id = info.room_id,
            session_epoch = info.session_epoch,
            entity_id = info.entity_id,
            operation = info.operation,
        }
        self._outage_episode = ep
    end
    local gap_ms = ep.last_snapshot_time ~= nil and math.max(0, (now - ep.last_snapshot_time) * 1000.0) or nil
    push_connection_event(self, {
        now = now,
        event = "recovery_started",
        operation = info.operation,
        room_id = info.room_id,
        session_epoch = info.session_epoch,
        entity_id = info.entity_id,
        last_server_tick = ep.last_server_tick,
        snapshot_gap_ms = gap_ms,
    })
end

function NetworkStats:record_playable_restored(info)
    info = info or {}
    local ep = self._outage_episode
    if not ep and not info.force then return false end
    local now = info.now or (self.clock and self.clock()) or 0
    local last_snap_time = ep and ep.last_snapshot_time or info.last_snapshot_time
    local last_tick = ep and ep.last_server_tick or info.last_server_tick
    local gap_ms = last_snap_time ~= nil and math.max(0, (now - last_snap_time) * 1000.0) or nil
    local ref_t = ep and (ep.detected_at or ep.recovery_started_at) or info.started_at
    local recovery_ms = ref_t ~= nil and math.max(0, (now - ref_t) * 1000.0) or nil
    local same_entity = nil
    if ep and ep.entity_id ~= nil and info.entity_id ~= nil then
        same_entity = (ep.entity_id == info.entity_id)
    end
    self.last_snapshot_gap_ms = gap_ms
    self.last_recovery_ms = recovery_ms
    self._outage_episode = nil
    push_connection_event(self, {
        now = now,
        event = "playable_restored",
        operation = info.operation or (ep and ep.operation),
        room_id = info.room_id,
        session_epoch = info.session_epoch,
        entity_id = info.entity_id,
        same_entity = same_entity,
        last_server_tick = last_tick,
        resumed_server_tick = info.server_tick,
        snapshot_gap_ms = gap_ms,
        recovery_ms = recovery_ms,
    })
    return true
end

function NetworkStats:record_terminal_failure(info)
    info = info or {}
    local now = info.now or (self.clock and self.clock()) or 0
    local ep = self._outage_episode
    local last_snap_time = (ep and ep.last_snapshot_time) or info.last_snapshot_time or self.last_snapshot_time
    local last_tick = (ep and ep.last_server_tick)
        or (info.last_server_tick ~= nil and info.last_server_tick)
        or self.last_server_tick
    local gap_ms = last_snap_time ~= nil and math.max(0, (now - last_snap_time) * 1000.0) or nil
    local ref_t = ep and (ep.detected_at or ep.recovery_started_at) or nil
    local recovery_ms = ref_t ~= nil and math.max(0, (now - ref_t) * 1000.0) or nil
    self._outage_episode = nil
    push_connection_event(self, {
        now = now,
        event = "terminal_failure",
        operation = info.operation or (ep and ep.operation),
        code = info.code,
        room_id = info.room_id or (ep and ep.room_id),
        session_epoch = info.session_epoch or (ep and ep.session_epoch),
        entity_id = info.entity_id or (ep and ep.entity_id),
        last_server_tick = last_tick,
        snapshot_gap_ms = gap_ms,
        recovery_ms = recovery_ms,
    })
end

function NetworkStats:get_connection_events()
    local out = {}
    local count = self.connection_events_count
    if count == 0 then return out end
    local start = count == self.max_connection_events and self.connection_events_index or 1
    for i = 0, count - 1 do
        local src = self.connection_events[(start - 1 + i) % self.max_connection_events + 1]
        out[i + 1] = {
            client_time_ms = src.client_time_ms,
            event = src.event,
            operation = src.operation,
            code = src.code,
            room_id = src.room_id,
            session_epoch = src.session_epoch,
            entity_id = src.entity_id,
            same_entity = src.same_entity,
            last_server_tick = src.last_server_tick,
            resumed_server_tick = src.resumed_server_tick,
            snapshot_gap_ms = src.snapshot_gap_ms,
            recovery_ms = src.recovery_ms,
        }
    end
    return out
end

function NetworkStats:set_max_csv_rows(limit)
    if not valid_row_limit(limit) then return false, "invalid_max_csv_rows" end
    if limit == self.max_csv_rows then return true end
    local kept = math.min(self.csv_count, limit)
    local rows = {}
    if kept > 0 then
        local start = self.csv_count == self.max_csv_rows and self.csv_index or 1
        local skip = self.csv_count - kept
        for i = 0, kept - 1 do
            rows[i + 1] = self.csv_rows[(start - 1 + skip + i) % self.max_csv_rows + 1]
        end
        self.csv_dropped = self.csv_dropped + skip
    end
    self.csv_rows = rows
    self.max_csv_rows = limit
    self.csv_count = kept
    self.csv_index = (kept % limit) + 1
    return true
end

function NetworkStats:begin_session(elapsed, reset_csv)
    self.admission_ms = elapsed*1000
    self.rtt_buffer:clear()
    self.delta_snapshot_buffer:clear()
    self.last_rtt,self.last_snapshot_time,self.last_server_tick = nil,nil,nil
    self.rtt,self.rtt_avg,self.rtt_min,self.rtt_max,self.jitter = 0,0,0,0,0
    self.total_packets_received,self.total_packets_expected,self.out_of_order_count = 0,0,0
    self.loss_pct,self.tick_hz,self.delta_snapshot_ms = 0,0,0
    self.keyframe_recovery_ms,self.geometry_recovery_ms,self.correction_error,self.diagnostic=nil,nil,nil,nil
    if reset_csv then
        self:clear_csv()
        self:clear_connection_events()
    end
end

function NetworkStats:record_rtt(rtt_ms)
    if type(rtt_ms) ~= "number" or not (rtt_ms >= 0 and rtt_ms < math.huge) then return false end
    self.rtt = rtt_ms
    self.rtt_buffer:push(rtt_ms)
    self.rtt_avg, self.rtt_min, self.rtt_max = self.rtt_buffer:get_stats()

    -- RFC 3550 EWMA Jitter Formula:
    -- D_i = |RTT_i - RTT_{i-1}|
    -- J_i = J_{i-1} + (D_i - J_{i-1}) / 16
    if self.last_rtt ~= nil then
        local d = math.abs(rtt_ms - self.last_rtt)
        self.jitter = self.jitter + (d - self.jitter) / 16.0
    else
        self.jitter = 0.0
    end
    self.last_rtt = rtt_ms
end

function NetworkStats:record_snapshot(server_tick, client_time_sec)
    if client_time_sec == nil then
        assert(type(self.clock) == "function", "monotonic clock source required")
        client_time_sec = self.clock()
    end
    server_tick = server_tick ~= nil and assert(ids.normalize(server_tick)) or nil

    -- 1. Delta snapshot arrival and received frequency (Hz)
    if self.last_snapshot_time ~= nil then
        local dt_ms = (client_time_sec - self.last_snapshot_time) * 1000.0
        if dt_ms > 0 then
            self.delta_snapshot_ms = dt_ms
            self.delta_snapshot_buffer:push(dt_ms)
            local avg_dt, _, _ = self.delta_snapshot_buffer:get_stats()
            if avg_dt > 0 then
                self.tick_hz = 1000.0 / avg_dt
            else
                self.tick_hz = 1000.0 / dt_ms
            end
        end
    end
    self.last_snapshot_time = client_time_sec

    -- 2. Loss & Reorder evaluation from server_tick delta
    if server_tick ~= nil then
        if self.last_server_tick == nil then
            self.last_server_tick = server_tick
            self.total_packets_received = 1
            self.total_packets_expected = 1
            self.loss_pct = 0.0
        else
            if ids.compare_ids(self.last_server_tick, server_tick) then
                local dtick = ids.delta(server_tick, self.last_server_tick)
                if not dtick then
                    -- An unrepresentable gap cannot supply a numeric loss sample.
                    self.last_server_tick = server_tick
                    return
                end
                self.total_packets_received = self.total_packets_received + 1
                self.total_packets_expected = self.total_packets_expected + dtick
                self.last_server_tick = server_tick
            else
                -- dtick <= 0: Out-of-order or duplicate packet
                self.out_of_order_count = self.out_of_order_count + 1
            end

            if self.total_packets_expected > 0 then
                self.loss_pct = (1.0 - (self.total_packets_received / self.total_packets_expected)) * 100.0
                if self.loss_pct < 0 then self.loss_pct = 0.0 end
            end
        end
    end
end

function NetworkStats:record_telemetry_row(client_time_ms, server_tick, fps)
    local row = self.csv_rows[self.csv_index]
    if not row then
        row = {}
        self.csv_rows[self.csv_index] = row
    end
    row.client_time_ms = client_time_ms or 0
    row.server_tick = server_tick ~= nil and assert(ids.normalize(server_tick)) or (self.last_server_tick or 0)
    row.rtt_ms = self.last_rtt
    row.jitter_ms = self.last_rtt and self.jitter
    row.delta_snapshot_ms = self.delta_snapshot_ms
    row.loss_pct = self.loss_pct
    row.fps = fps or 60.0

    if self.csv_count == self.max_csv_rows then
        self.csv_dropped = self.csv_dropped + 1
    else
        self.csv_count = self.csv_count + 1
    end
    self.csv_index = (self.csv_index % self.max_csv_rows) + 1
    self.csv_dirty = true
end

function NetworkStats:get_summary_string()
    if not self.last_rtt then return string.format("[REDE] Ping: -- | Jitter: -- | Loss: %.1f%% | Tick: %.1f Hz",self.loss_pct,self.tick_hz) end
    return string.format(
        "[REDE] Ping: %.0fms (min: %.0f | max: %.0f) | Jitter: %.1fms | Loss: %.1f%% | Tick: %.1f Hz",
        self.rtt,
        self.rtt_min,
        self.rtt_max,
        self.jitter,
        self.loss_pct,
        self.tick_hz
    )
end

function NetworkStats:get_stats()
    return {
        rtt_available = self.last_rtt ~= nil,
        admission_ms = self.admission_ms,
        correction_error = self.correction_error,
        diagnostic = self.diagnostic,
        keyframe_recovery_ms = self.keyframe_recovery_ms,
        geometry_recovery_ms = self.geometry_recovery_ms,
        rtt = self.rtt,
        rtt_avg = self.rtt_avg,
        rtt_min = self.rtt_min,
        rtt_max = self.rtt_max,
        jitter = self.jitter,
        loss_pct = self.loss_pct,
        tick_hz = self.tick_hz,
        delta_snapshot_ms = self.delta_snapshot_ms,
        total_packets_received = self.total_packets_received,
        total_packets_expected = self.total_packets_expected,
        out_of_order_count = self.out_of_order_count,
        last_server_tick = self.last_server_tick or 0,
        csv_count = self.csv_count,
        max_csv_rows = self.max_csv_rows,
        csv_dropped = self.csv_dropped,
        csv_dirty = self.csv_dirty,
        connection_events_count = self.connection_events_count,
        connection_events_dropped = self.connection_events_dropped,
        last_snapshot_gap_ms = self.last_snapshot_gap_ms,
        last_recovery_ms = self.last_recovery_ms,
    }
end

function NetworkStats:export_events_csv(filepath)
    return exporter.export_events_csv(self, filepath)
end

function NetworkStats:export_csv(filepath)
    return exporter.export_csv(self, filepath)
end

return NetworkStats
