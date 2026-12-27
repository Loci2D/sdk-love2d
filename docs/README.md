# Loci2D LÖVE SDK documentation

[Português](README.pt-BR.md) · [Project README](../README.md)

## Using the current SDK

The Block 2 baseline is v0.6.9. For integration start with the [SDK README](../README.md), [interactive guide](index.html), [server scripting guide](server_scripts.html) and [packaged API reference](../AI_REFERENCE.md). The accepted Phase 7 APIs below are approved for implementation and not yet shipped in v0.6.9.

## Phase 7 planning

Read accepted [ADR-0004 through ADR-0009](#architecture-decisions) for the choices and trade-offs. Use the [Block 2 plan](specs/phase7-block2-sdk-wan-plan.md) for delivery order and the [traceability table](specs/phase7-block2-sdk-wan-plan.md#traceability) for a direct route to each requirement group and acceptance matrix. The specifications are in English.

| Question | Technical reference |
|---|---|
| Who owns the player, socket and timers? When can the game send input? | [Session lifecycle](specs/session-lifecycle-spec.md) |
| How are moves replayed, custom models changed and retained data bounded? | [Prediction and reconciliation](specs/prediction-reconciliation-spec.md) |
| How are WAN scenarios, recovery, coverage and evidence evaluated? | [WAN validation](specs/wan-validation-spec.md) |

The domain specifications own detailed target behavior and tests. The plan tracks implementation and cross-project acceptance. Calibration and release are separate steps.

## Architecture decisions

- [ADR-0001](adr/en/0001-client-side-prediction-and-snapshot-interpolation.md) — Local prediction and snapshot interpolation
- [ADR-0002](adr/en/0002-netcode-packet-loss-resilience-and-auto-reconnect.md) — Resilience and automatic reconnection
- [ADR-0003](adr/en/0003-uplink-intent-reliability-and-wifi-horizon-calibration.md) — Input reliability and recovery
- [ADR-0004](adr/en/0004-public-api-authoritative-identity-and-compatibility.md) — Public API, authoritative local identity and compatibility policy *(Accepted — implementation pending)*
- [ADR-0005](adr/en/0005-two-stage-session-replacement-and-transport-ownership.md) — Two-stage session replacement and transport ownership *(Accepted — implementation pending)*
- [ADR-0006](adr/en/0006-session-state-machine-synchronization-and-notifications.md) — Session state machine, synchronization and notifications *(Accepted — implementation pending)*
- [ADR-0007](adr/en/0007-exact-identifiers-movement-reconciliation-and-prediction-model.md) — Exact identifiers, movement reconciliation and prediction model *(Accepted — implementation pending)*
- [ADR-0008](adr/en/0008-reusable-wan-validation-and-evidence-integrity.md) — Reusable WAN validation and evidence integrity *(Accepted — implementation pending)*
- [ADR-0009](adr/en/0009-client-determinism-boundary-and-reproducibility.md) — Client SDK determinism boundary and reproducibility contract *(Accepted — implementation pending)*

## Earlier technical specifications

The accepted [latency compensation](specs/latency-compensation-spec.md) and [netcode resilience](specs/netcode-resilience-spec.md) documents explain the v0.6.x design. Their scope notes identify accepted Phase 7 changes pending implementation. Keep using the shipped SDK contract until the corresponding release is available.
