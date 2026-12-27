# ADR 0006: Session State Machine, Synchronization, and Notifications

[Português](../pt/0006-maquina-de-estados-de-sessao-sincronizacao-e-notificacoes.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27 (decision baseline: 2026-12-26)
- **Amends:** [ADR 0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md)
- **Preserves:** [ADR 0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md)
- **Relates to:** [ADR 0004](0004-public-api-authoritative-identity-and-compatibility.md), [ADR 0005](0005-two-stage-session-replacement-and-transport-ownership.md), [ADR 0007](0007-exact-identifiers-movement-reconciliation-and-prediction-model.md), [ADR 0009](0009-client-determinism-boundary-and-reproducibility.md)

## Context

In SDK `v0.6.9`, player entity availability drives join retries, heartbeat behavior, and watchdog timeouts. Losing the first snapshot after a valid handshake therefore looks identical to losing the connection, causing repeated joins that delay synchronization. Similarly, raw traffic refreshes liveness even before payload validation, and callbacks rely on `resumed` status strings rather than operation intent.

Under WAN loss, reordering, and restart scenarios, the SDK also needs a way to suspend unsafe local control without dropping world observation, notify games of failures through stable codes rather than free text, and let change-only input consumers detect brief interruptions that recover within a single `update(dt)`.

## Decision

- **Explicit per-connection states:** Track `DISCONNECTED`, `JOIN_PENDING`, `AWAITING_STATE`, and `READY` independently per connection. Return `nil` from `get_my_entity()` until a complete valid snapshot containing the confirmed player is committed and any required sequence initialization finishes. Returning from a same-binding stall never emits a reconnection event.
- **Separate transport activity from world progress:** Validated control traffic (such as correlated `Pong` replies) sustains transport liveness, whereas only an atomic commit of a newer applicable snapshot advances world progress. Never repeat admission solely because snapshots or the local player are missing. Enforce bounded fragment assembly, validate delta baselines with explicit keyframe recovery, and preserve the last complete obstacle geometry across replacement.
- **Unsafe control suspension:** When a movement sequence contradiction is confirmed, suspend local player control before any gameplay effects while keeping world observation and eligible control traffic active. Do not emit an unsafe stop using the compromised sequence.
- **Opaque input revision for continuity:** Expose `get_input_revision()`, returning `nil` whenever local control is unavailable (including exceptional recovery). Publish the entity and a fresh revision atomically upon entering playable `READY`, before eligible callbacks. Reading the revision does not consume it, allowing change-only input consumers to resample held input even when suspension and recovery happen in the same update.
- **Independent monotonic deadlines:** Drive handshake, transport silence, and world synchronization with separate finite deadlines on one monotonic clock. After an application pause, the earliest applicable absolute deadline wins, ties break deterministically, and a packet processed at expiry cannot revive expired work. Recheck ownership after returning from game callbacks. Local limits remain independent of server-side inactivity and grace settings.
- **Deterministic notifications:** Emit one notification per transition. Preserve gameplay rejection, connection loss, and `on_reconnected`, and add `on_connection_failed` with stable terminal codes and sanitized trailing context distinguishing failed replacements from active-session loss. Explicit resume fires `on_reconnected` only on proven continuity; automatic recovery fires when playability returns (even via fresh admission); a lost initial response never turns a first join into a reconnection. Exceptional sequence recovery keeps its own internal purpose and emits `on_reconnected` only if it survived actual connection loss, reporting ongoing recovery via `retrying`.

## Alternatives Considered

- **Deriving connection state from `my_entity_id ~= nil`:** Rejected because it conflates missing snapshots with lost connections and triggers unnecessary join retries.
- **Treating any UDP packet or `Pong` as world progress:** Rejected because a live control channel could mask a permanently stalled or missing world state indefinitely.
- **Auto-resending cached gameplay inputs or parsing free-text errors:** Rejected because cached inputs can be stale after a pause or recovery and localized UIs should not depend on human-readable error strings.

## Consequences

- **Positive:** Handshake confirmation, transport liveness, world synchronization, and gameplay control have unambiguous boundaries and bounded recovery.
- **Positive:** Games can localize failure messages from stable codes and reliably resample held inputs without extra callbacks or unintended automatic sends.
- **Negative / Trade-offs:** Change-only input consumers that ignore `get_input_revision()` can miss a suspension and recovery contained inside a single `update(dt)`.
- **Negative / Trade-offs:** Maintaining separate deadlines, fragment buffers, and transition guards adds internal state complexity that must be covered by controlled-time tests.

## References

- [Session lifecycle specification — Deadlines and capacity](../../specs/session-lifecycle-spec.md#d3-deadlines-and-capacity)
- [Session lifecycle specification — World progress](../../specs/session-lifecycle-spec.md#r-01-world-progress)
- [Session lifecycle specification — Input revision](../../specs/session-lifecycle-spec.md#sl-02-input-revision)
- [Session lifecycle specification — Notifications and failures](../../specs/session-lifecycle-spec.md#r-04-notifications-and-failures)
- [Session lifecycle specification — Deadline precedence](../../specs/session-lifecycle-spec.md#rf-02-deadline-precedence)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)
