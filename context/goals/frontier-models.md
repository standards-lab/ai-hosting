# goal · frontier-models

- **State:** idle
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [x] post-quantum-rekey
4. [ ] route-preference

## Decisions

- post-quantum-rekey: the architect settled what `route-preference` builds, as aligned for another
  platform that uses agentgateway. `agent` is local first and falls back to Azure, as today. `frontier`
  is Azure first and falls back to local. A runtime setting adjusts the active route.
- post-quantum-rekey: the old age identity is gone from the laptop and gb10-2, and the architect
  replaced every copy of the old backup with the new one, so nothing the old keys protected can be
  decrypted. The goal may sync after `route-preference`.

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
