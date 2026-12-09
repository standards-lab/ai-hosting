# goal · frontier-models

- **State:** handoff
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [x] post-quantum-rekey
4. [x] route-preference

## Handoff

sync architecture, then delete the record. The coordinator's sync merged
(standards-lab/org#282). The architecture checkout is on a local `foundations` branch, which holds
it; once it is on `main`, apply the pending edit below on `sync-frontier-models` there, publish and
merge it, then delete this record with a direct commit on ai-hosting's `main`.

## Decisions

- post-quantum-rekey: the old age identity is gone from the laptop and gb10-2, and the architect
  replaced every copy of the old backup with the new one, so nothing the old keys protected can be
  decrypted. The goal may sync after `route-preference`.
- route-preference: kept the gfx1151 watch entry in `docs/watch.md` as adopted, though the
  register deletes an entry whose state is final once the project has acted on it.

## Pending edits

- standards-lab · roadmap/hosting-backlog.toml, `frontier-model-swap`: add the two rejected routes to
  another frontier model. Claude is excluded unless its Azure Marketplace billing is permitted on the
  subscription, since Marketplace charges bypass the Azure credits. A Pay-As-You-Go subscription is
  rejected, because the $50 Visual Studio credit can't pay for one.
- standards-lab · docs/ai-strategy.md, spike-go-harness's entry: replace "against Torii's `agent` alias
  and, once `frontier-models` adds it, `frontier`" with "against Torii's `agent` and `frontier`
  aliases".
- standards-lab · CLAUDE.md, the paragraph on the workspace order: drop "secrets" from "the harness,
  hosting, secrets, and corpus repositories". `order` in `.claude/marathon.toml` lists no secrets
  repository.
- standards-lab · roadmap/bunrei-backlog.toml: add to its summary that capstone-bunrei's `mise run
  upgrade` moves the mise pins before the Go modules, as architecture's `rolling-currency.md` says, and
  also moves the workflows' action pins and the `compose/*/Dockerfile` pins, which `mise run currency`
  reports and `upgrade` leaves. capstone-mikoshi's `scripts/currency.sh upgrade` does both.
- standards-lab · context/ai-hosting.md, "The gateway" and "Overflow to Azure AI Foundry": frontier
  is Azure first and falls back to the agent row on Azure's no reply, 5xx, 429, 401 or 403; a
  consumer picks local-first or Azure-first by alias, `agent` or `frontier`; every agent and
  frontier reply carries `x-gateway-side`, and frontier's local replies carry `x-gateway-overflow:
  local`. "The layout": its first paragraph's "overflow to Azure is the only fallback" gains
  frontier's fallback to the agent row, and the table reads the profiles' measurements on vLLM
  v0.34.0 while the rows run v0.35.0, each validated there by its short level
  (`docs/findings/gateway.md#vllm-v0350`). "What `ai-hosting` holds": the upgrade convention moves
  the vLLM pin to each release, validated by `hosting gateway smoke` and each row's short level,
  and owes full re-measurement without holding the pin (`docs/upgrades.md#the-pin-moves`).
- architecture · principles/rolling-currency.md, "A held pin": add that a pin is never held for
  want of a measurement, and that the release it was measured on is recorded instead.
