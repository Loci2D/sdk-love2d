# ADR 0004: Public API, Authoritative Local Identity, and Compatibility Policy

[Português](../pt/0004-api-publica-identidade-autoritativa-e-compatibilidade.md)

## Status

- **Status:** Accepted (Phase 7, Block 2 — implementation pending)
- **Date:** 2026-12-27 (decision baseline: 2026-12-26)
- **Relates to:** [ADR 0001](0001-client-side-prediction-and-snapshot-interpolation.md), [ADR 0002](0002-netcode-packet-loss-resilience-and-auto-reconnect.md), [ADR 0003](0003-uplink-intent-reliability-and-wifi-horizon-calibration.md), `loci2d` ADR-0022

## Context

Server `v0.7.1` returns `ServerResponse.entity_id` on successful `joined` and `resumed` handshakes so clients can identify their own avatar unambiguously. In SDK `v0.6.9`, the client selects the first entity whose display name matches the requested name, which lets a namesake inherit another player's avatar, camera, HUD, and local prediction.

At the same time, multi-room servers require room routing and optional invite codes (`access_token`) separate from opaque session credentials (`session_token`). Because different server releases share `SCHEMA_VERSION = 1` and valid negotiations may yield feature mask zero or omit zero fields on the wire, a client cannot reliably infer server version or downgrade compatibility from a single response or timeout.

## Decision

- **Per-operation parameters:** Preserve the existing positional `connect(host, port, player_name, base_path, tick_rate, session_token)` and `resume(host, port, player_name, session_token, base_path, tick_rate)` signatures, including their differing token positions. Add `connect_with(options)` and `resume_with(options)` to carry room selection, invite codes, and compatibility options without lengthening positional calls. All entry points capture immutable parameters before dispatch and share one admission path; the synchronous boolean return reports only local startup, not session readiness.
- **Strict identity by default:** Default to `strict` compatibility, where only a validated `ServerResponse.entity_id` establishes local player ownership. Selecting `legacy` requires an explicit opt-in before dispatch and allows an exact unique `PLAYER` name match only when that profile lacks authoritative identity. A namesake can never inherit ownership, and timeouts, missing fields, or schema errors can never downgrade policy.
- **Credential separation and room scoping:** Keep admission invites (`access_token`) separate from opaque session tokens (`session_token`), scoped to the intended destination. Expose the confirmed room ID via `get_room_id()`. Keep `get_session_token()` scoped to the active confirmed binding (or pre-staged credential when disconnected), and restrict `set_session_token(token)` to staging credentials for the next explicit operation without mutating an active session or an in-flight attempt.
- **SDK-owned capability negotiation:** Keep capability masks internal to the SDK and separate identity, transport scope, and optional compression so a scoped connection retains movement acknowledgments and correlated `Pong` handling even when feature mask bits are zero.

## Alternatives Considered

- **Extending positional signatures or overloading the first argument:** Rejected because `connect` and `resume` already have incompatible token positions and optional parameters would become error-prone for consumers.
- **Storing credentials or compatibility policy in global configuration:** Rejected because a replacement attempt could overwrite credentials or policy used by an active session.
- **Auto-detecting server version or silently falling back to name matching:** Rejected because shared schema versions, omitted protobuf defaults, and timeouts make implicit detection unreliable and would mask real server or descriptor mismatches.

## Consequences

- **Positive:** Existing games keep working without signature changes while new integrations gain room IDs, invite codes, and unambiguous identity even when player names collide.
- **Positive:** Explicit compatibility policy prevents silent downgrades against misconfigured servers or stale protobuf descriptors.
- **Negative / Trade-offs:** Games connecting to older servers that do not emit `ServerResponse.entity_id` must explicitly opt into `legacy` mode before dispatch.

## References

- [Session lifecycle specification — Public API](../../specs/session-lifecycle-spec.md#d1-public-api)
- [Session lifecycle specification — Compatibility profiles](../../specs/session-lifecycle-spec.md#r-03-compatibility-profiles)
- [Phase 7, Block 2 delivery plan](../../specs/phase7-block2-sdk-wan-plan.md)
- [`loci2d` ADR-0022 (v0.7.1)](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md)
- [`loci2d` authoritative entity ID handoff plan](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/roadmap-specs/phase7-b2-01-authoritative-entity-id-plan.md#3-client-handoff-for-sdk-block-2)
