# Sync Mode Specification (`sync_mode = "wan" | "full"`)

**Issue:** [`Loci2D/sdk-love2d#51`](https://github.com/Loci2D/sdk-love2d/issues/51)  
**Trello Card:** [`#184`](https://trello.com/c/gyHmeGKk)  
**Companion Server Issue:** [`Loci2D/loci2d#103`](https://github.com/Loci2D/loci2d/issues/103)  
**Status:** Proposed  
**Reference ADRs:** [ADR 0004](../adr/en/0004-public-api-authoritative-identity-and-compatibility.md) · [ADR 0005](../adr/en/0005-two-stage-session-replacement-and-transport-ownership.md) · [ADR 0006](../adr/en/0006-session-state-machine-synchronization-and-notifications.md) · [ADR 0007](../adr/en/0007-exact-identifiers-movement-reconciliation-and-prediction-model.md) · [`loci2d` ADR-0022](https://github.com/Loci2D/loci2d/blob/v0.7.1/docs/adr/en/0022-v07-unified-protocol-multi-room-and-wan-sync.md)

---

## 1. Overview & Motivation

`sdk-love2d` already implements and tests all four `JoinIntent.client_capabilities` masks (`0, 1, 2, 3`). However, in `loci/network/session.lua`, the public API currently forces `mask = 3` whenever `compatibility = "strict"` (the default), leaving `compatibility = "legacy"` as the only public way to negotiate `mask = 0`.

That couples two independent concerns:
- **Identity / compatibility policy** (`compatibility = "strict" | "legacy"`): how local player ownership (`ServerResponse.entity_id` vs unique name) is enforced.
- **Snapshot synchronization mode** (`sync_mode = "wan" | "full"`): whether the server sends compact delta snapshots + chunked obstacles (`mask = 3`) or full unfragmented snapshots (`mask = 0`).

This specification exposes `options.sync_mode` in `loci.connect_with(options)` and `loci.resume_with(options)` so developers can use **Level 1 Full Snapshot (`mask = 0`)** for fast prototyping, LAN play, or debugging while keeping strict authoritative identity and session scoping.

---

## 2. Public API Contract (`options.sync_mode`)

No positional signatures change (`loci.connect` and `loci.resume` remain untouched and default to `strict` + `"wan"`).

### Compatibility × Sync Mode Matrix

| `options.compatibility` | `options.sync_mode` | Resolved `client_capabilities` | Result |
| :--- | :--- | :---: | :--- |
| `"strict"` *(default)* | `nil` *(default)* | `ctx._capabilities or 3` *(default `3`)* | Accepted (`"wan"` behavior; preserves internal test hook) |
| `"strict"` | `"wan"` | `3` (`CAP_VERSIONED_OBSTACLES \| CAP_DELTA_STATE`) | Accepted |
| `"strict"` | `"full"` | `0` (Full Snapshot, single unfragmented datagram) | Accepted (`SCOPED_ID`, `room_id`, `session_epoch`, `ack_movement_sequence_id` preserved) |
| `"legacy"` | `nil` | `0` | Accepted (`"full"` behavior) |
| `"legacy"` | `"full"` | `0` | Accepted |
| `"legacy"` | `"wan"` | — | Rejected (`return false, "invalid_options"`) |
| *any* | *any other value* | — | Rejected (`return false, "invalid_options"`) |

### Additional Rules
1. **Immutable capture per operation:** `sync_mode` and its resolved `mask` are captured once per admission attempt in `session.lua` (consistent with ADR 0004).
2. **Reconnect preservation:** `resume_with` (when reusing a known binding without specifying a new `sync_mode`), `auto_reconnect`, and `SEQUENCE_RECOVERY` preserve the active binding's `sync_mode` / `mask`.
3. **Internal test hook preserved:** when `options.sync_mode == nil` in `"strict"` mode, `ctx._capabilities or 3` continues to work so existing Slice 1–5 tests remain unaffected. An explicit `options.sync_mode` (`"wan"` or `"full"`) always overrides `ctx._capabilities`.
4. **No wire changes:** uses the existing `JoinIntent.client_capabilities` field and `v0.7` contract.

---

## 3. File-by-File Manifest & Rationale

| File | Action | Rationale |
| :--- | :--- | :--- |
| `loci/network/session.lua` | **Edit** | Validate `options.sync_mode`, resolve `mask` per the matrix above, reject invalid combinations with `false, "invalid_options"`, and preserve `sync_mode`/`mask` across `resume_with`, `auto_reconnect`, and `SEQUENCE_RECOVERY`. |
| `test_sdk.lua` | **Edit** | Add unit tests covering the full compatibility × sync_mode matrix, invalid values, reconnect preservation, and `SCOPED_ID` + `ack_movement_sequence_id` behavior with `sync_mode = "full"`. |
| `README.md` & `README.pt-BR.md` | **Edit** | Document `sync_mode = "wan" | "full"`, when to use each (LAN/prototyping vs WAN), MTU caveats, and interaction with `compatibility`. |
| `AI_REFERENCE.md` | **Edit** | Update `connect_with` / `resume_with` documentation to include `sync_mode`. |
| `docs/adr/en/0004-*.md` & `docs/adr/pt/0004-*.md` | **Edit** | Add a short bilingual amendment recording the decoupling of `sync_mode` from `compatibility`. |

---

## 4. Usage Documentation Requirements

Documentation updates in `README.md`, `README.pt-BR.md`, `AI_REFERENCE.md`, and ADR 0004 (`en/` and `pt/`) must clearly explain:
1. **`"wan"` (default in `strict`):** compact deltas, chunked obstacles, and atomic fragment reassembly `<= 1,200 B` for internet/mobile play.
2. **`"full"`:** full authoritative `WorldState` (including obstacles) in a single unfragmented datagram — ideal for LAN, local prototyping, and debugging — while keeping strict `entity_id` identity when combined with `compatibility = "strict"`.
3. **MTU caveat:** warn that `"full"` may exceed `~1,200 B` on large or property-heavy maps over WAN.
4. **Independence from `compatibility`:** explain that `"legacy"` is only for older servers without `ServerResponse.entity_id`, not required to use full snapshots on `loci2d v0.7.x`.

---

## 5. Acceptance & Verification Matrix

| Case | Expected Result |
| :--- | :--- |
| `connect_with({ ..., compatibility = "strict" })` | Sends `client_capabilities = 3` (unchanged default) |
| `connect_with({ ..., compatibility = "strict", sync_mode = "wan" })` | Sends `client_capabilities = 3` |
| `connect_with({ ..., compatibility = "strict", sync_mode = "full" })` | Sends `client_capabilities = 0`; keeps `SCOPED_ID`, `room_id`, `session_epoch`, and `ack_movement_sequence_id` |
| `connect_with({ ..., compatibility = "legacy", sync_mode = "full" })` | Sends `client_capabilities = 0` |
| `connect_with({ ..., compatibility = "legacy", sync_mode = "wan" })` | Returns `false, "invalid_options"` |
| `connect_with({ ..., sync_mode = "delta" })` (or non-string) | Returns `false, "invalid_options"` |
| `resume_with` / `auto_reconnect` after `sync_mode = "full"` | Preserves `mask = 0` |
| `ctx._capabilities = 1` with `sync_mode = nil` | Preserves `mask = 1` (Slice test compatibility) |
| Existing `test_sdk.lua` & Slices 1–5 | All pass with zero regressions |
