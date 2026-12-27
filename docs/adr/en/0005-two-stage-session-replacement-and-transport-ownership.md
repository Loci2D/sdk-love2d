# ADR 0005: Two-Stage Session Replacement and Transport Ownership

[Português](../pt/0005-substituicao-de-sessao-em-duas-etapas-e-posse-do-transporte.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27 (decision baseline: 2026-12-26)
- **Amends:** [ADR 0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md)
- **Relates to:** [ADR 0004](0004-public-api-authoritative-identity-and-compatibility.md), [ADR 0006](0006-session-state-machine-synchronization-and-notifications.md)

## Context

In SDK `v0.6.9`, calling `connect` resets client state and closes the existing UDP socket before the server confirms the new attempt. If the replacement is rejected, targets a full or wrong room, or times out, the player loses an otherwise healthy active session.

At the same time, games consume the SDK through a single module-level interface. Replacing a session safely therefore requires separating an in-flight connection attempt from the confirmed active binding without forcing consumers to manage multiple playable client instances.

## Decision

- **Single public instance with two-stage replacement:** Keep one public SDK instance managing at most one confirmed binding (A) and one pending attempt (B), using at most two UDP sockets.
- **Socket ownership and owner isolation:** A same-binding rejoin may borrow the active socket. An independent admission requires its own exclusive candidate socket, even when targeting the same endpoint. Isolate credentials, timers, queues, callbacks, and local generations per owner; a shared socket stays open as long as its valid borrower still needs it.
- **Atomic promotion at confirmation:** A continues eligible play until B receives a fully validated handshake confirmation. At that point, authority transfers atomically to B and world materialization for B follows. A failure after promotion never restores A.
- **Continuity and precedence:** Preserve proven same-address continuity, and reset obsolete state on a new session epoch or independent admission. Explicit user operations take priority over automatic recovery attempts.

## Alternatives Considered

- **Closing A immediately when starting B:** Rejected because a rejected, unauthorized, or timed-out replacement would destroy an active playable session.
- **Holding promotion until B finishes materializing its world:** Rejected because it would require maintaining two concurrent materialized worlds and could not undo a rebind the server had already accepted.
- **Exposing multi-instance client objects with concurrent playable sessions:** Rejected because it increases migration cost for existing games beyond what safe replacement requires.

## Consequences

- **Positive:** Failed or rejected replacements leave the active session untouched and playable as long as it remains remotely valid under its own watchdog (note that a server-accepted rebind whose reply is lost can already have invalidated the old address remotely).
- **Positive:** Existing single-instance game integrations require no structural refactor to benefit from safe session replacement.
- **Negative / Trade-offs:** Internal transport code must track per-owner sockets, credentials, timers, and generations and verify cleanup on replacement, failure, and disconnect.

## References

- [Session lifecycle specification — Transport ownership](../../specs/session-lifecycle-spec.md#d2-transport-ownership)
- [Session lifecycle specification — State machine](../../specs/session-lifecycle-spec.md#session-and-synchronization-model)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)
