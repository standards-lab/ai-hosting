# goal · frontier-models

- **State:** building
- **Task:** route-preference
- **Branch:** route-preference

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [x] post-quantum-rekey
4. [ ] route-preference

## Task brief · route-preference

**Problem**

`frontier` has no fallback: when Azure fails, its clients get Azure's error. `agent` prefers
local with Azure behind it; the goal asks for the reverse order too, chosen by the client.
Separately, the vLLM and GuideLLM pins trail their latest releases, held only because no row was
measured on them. The architect ruled that a pin is never held for that reason: each row records
the release its measurements ran on, and each update is checked by a smoke test and a short bench
level per row.

**Behaviors**

1. The rows run vLLM v0.35.0, and the audio image is built on v0.35.0's ROCm base. Currency
   reports neither behind.
2. frontier's rewrite drops every request field that vLLM v0.35.0 defines and OpenAI's API does
   not.
3. The bench runs GuideLLM 0.9.0, and the per-level table reads its result files with the same
   figures as before for the same inputs.
4. `agent` answers from its row first and from its Azure deployment when the row is down or
   refusing, as today. `frontier` answers from gpt-5.2 first and from the agent row behind it.
   Both aliases are always active, and a consumer picks Azure-first or local-first by the alias it
   calls. There is no gateway-side setting.
5. `frontier` falls back to the agent row when Azure sends no reply, a 5xx, a 429, a 401 or a
   403. A 400 from Azure, whether a refused parameter or a content filter, reaches the client
   unchanged.
6. The request that meets Azure's failure is itself answered by the agent row: Azure is evicted
   on its first failure, and the request is retried once, 20 ms later.
7. On the agent row, a frontier request carries the model name `agent` and its key class's vLLM
   priority. It draws on frontier's own request buckets, and frontier's rewrite is not applied to
   it.
8. Every reply from `agent` or `frontier` carries `x-gateway-side`, `local` or `azure`. A reply
   from the alias's second side also carries `x-gateway-overflow` naming that side, so frontier's
   local replies carry `local`. The access log records the side of every request.
9. vision, audio and embedding are unchanged: local first, with the overflow switches as today.
10. The render accepts an alias whose first group is an Azure deployment with a row behind it,
    and fills that row's host and port from the row's own alias, so the alias-to-host map keeps
    one home. It still refuses everything it refuses today for an alias with no row, and refuses
    a fallback row the profiles don't hold.
11. `hosting gateway smoke` runs the documented smoke on gb10-2: stack status, each alias's
    `/models`, one minimal request per alias under the bulk key, those requests in the request
    log, and the stats scrape in Mimir. It names each failure and exits nonzero on any.
12. A short level per row, up to about 5 minutes at the row's load target (longer for vision),
    runs through the cell runner. The row holds when it serves the level without failed requests
    and stays up; its figures are recorded, never gated. When it holds, the row's `validated_vllm`
    moves to the running release; `measured_vllm` keeps its last full measurement.
13. A pin is never held for want of a measurement.
    - The upgrade convention moves the pin when currency reports a release. The update is
      validated by the smoke and each row's short level, and a failure reverts the host to the
      previous pin. Each update reviews the release notes for the rows' and gateway's config.
    - The hosting-upgrades survey gives an engine release "take" unless its notes name a breaking
      change for a row or a watch entry blocks it.
    - Full re-measurement stays owed, listed by `hosting profile stale`, but never blocks.
    - The standards carry the rule.
14. On the audio row, the image is built without `MIOPEN_FIND_MODE=FAST` and audio of 10 s or
    more is probed. If the probe passes, the setting stays dropped. If it fails, FAST is restored
    and the failure is recorded. Either way, the findings and the watch entry carry the result.
15. An on-demand mock harness, run as its own mise task and not part of the check, starts the
    rendered config on the pinned agentgateway image against mock rows and a mock Azure. It
    asserts:
    - frontier's fallback for each of no reply, 5xx, 429, 401 and 403;
    - no fallback on 400;
    - the retry carrying the failing request;
    - the side and overflow headers;
    - agent's overflow with its row refusing.
16. Live, on gb10-2 against the upgraded agent row: frontier with Azure unreachable answers from
    local, and agent with its row stopped answers from Azure. Both are recorded in a findings
    cell, `gateway-route-preference`.

**Test seams**

- The render's tests against the fixture profiles and key list (behaviors 7–10).
- The gateway group's tests through the stubbed docker, fnox and tailscale (behavior 11).
- The cell runner's and per-level table's tests with GuideLLM stubbed, plus a GuideLLM 0.9.0
  result from its own mock server (behaviors 3 and 12).
- The mock harness on the pinned image (behaviors 4–8 and 15).
- Live: findings cells on the hosts (behaviors 1, 12, 14 and 16).

**Slices**

1. **vLLM v0.35.0.** The pin, the audio image's base and digest, frontier's list of vLLM-only
   fields regenerated at v0.35.0, and the fixtures. Done when currency reports only GuideLLM and
   the check passes.
2. **GuideLLM 0.9.0.** The bench pin, with the per-level table checked against a 0.9.0 result
   from GuideLLM's mock server. Done when currency exits 0 and the check passes.
3. **The upgrade rule.** The convention's verdict, engine pass and adoption record; the survey's
   "take"; the standards line; the bench's version noted where it is recorded.
4. **The short level** per row (behavior 12).
5. **`hosting gateway smoke`** (behavior 11).
6. **frontier with a fallback row.** The render's acceptance of an alias with Azure first and a
   row behind; frontier's agent-row group, health, retry and priority; the side header, the
   overflow marker and the access-log field on agent and frontier (behaviors 4–10). Updated in
   the same slice: the gateway document's requirements, Frontier, the section on an alias with no
   row, Azure's own errors and the smoke; and the gateway, engines and README notes.
7. **The mock harness** (behavior 15).
8. **The host step.** `hosting engine update` on gb10-1, gb10-2, framework and framework-2 from
   the task's branch, then the smoke and each row's short level. Each row that holds moves its
   `validated_vllm`. A failure reverts that host to v0.34.0 and stops the task for the architect.
   Done with a findings cell.
9. **The live route cell** on gb10-2, rendered from the task's branch against the upgraded agent
   row (behavior 16).
10. **The gfx1151 probe** on framework (behavior 14). It doesn't block shipping.

**Out of scope**

- A gateway-side route setting, a route verb, or a request header that chooses the side.
- Changes to vision's, audio's or embedding's routes.
- Full re-measurement on v0.35.0, owed through `hosting profile stale`.
- Load cells for the fallback.
- A newer frontier model.

**Door**

Two-way. Each host returns to v0.34.0 with the previous pin and the same update, and a render
restores the gateway's routes. No release is tagged.

## Progress

slices 7/10 committed (1–7; slice 4 reworked as 045ed92) · slices 10/10 committed · standards — · spec — · editor —
- editor notes, slice 1: docs/gateway.md "The frontier rewrite" → "at v0.35.0 against openai-python v3.66.0" (list unchanged); context/engines.md, context/README.md, findings Tools table still say v0.34.0.
- editor notes, slice 2: bench/README.md names GuideLLM 0.8.1 (lines 11, 57 stale; 113, 184, 303 describe 0.8.1 behavior, check against 0.9.0).
- editor notes, slice 3: docs/hosts/framework.md:37 and framework-2.md:38 still speak of "an engine move".
- escalation, slice 3: behavior 12 (short level moves `measured_vllm`) vs behavior 13 (full re-measurement owed via `profile stale`) — answered (b): a new per-row `validated_vllm` records the release the short level passed on; `measured_vllm` keeps the last full measurement; `profile stale` keeps listing rows whose full measurement trails the pin.
- slice 5 note: the smoke picks `max_tokens` 16 for "an alias with no row" (frontier); slice 6 gives frontier a row and must keep 16 for an Azure-first alias. The request log is queried once, with no poll; slice 8 shows whether that holds live.
- slice 6 note: the frontier retry uses `codes: []` plus a CEL `condition` (v1.8.1 requires `codes`); the mocks (slice 7) and the live cell (slice 9) must show it retries on each status and on a failed connection. Slice 7: `mise run gateway-mocks` passes 105 assertions on v1.8.1; the retry fires on a dropped connection, 500, 502, 503, 429, 401 and 403; a 400 passes through.
- editor notes, slice 7: context/gateway.md cites currency as reading only `compose/*/Dockerfile`; it now also reads `tests/gateway-mocks/Dockerfile`.
- escalation, slice 4 (floor, vision figure): redirected. An update is validated by stability, not performance: a row holds when it serves its scenario at load target without errors; figures are recorded, never gated, until a longer history sets targets. Levels may run up to ~5–10 min where that gives better figures. Each update also reviews the release notes for implications for the rows' and gateway's configuration.

- slice 8 (2026-12-09): gb10-1, framework, framework-2 updated to v0.35.0 and left on `route-preference`; gb10-2 updated, then reverted to `main`/v0.34.0 after vision's level failed 2 requests with WriteTimeout. The laptop's levels ran over a DERP relay, which bench/README.md forbids, so neither agent's hold nor vision's failure is valid; no `validated_vllm` set, no findings cell. Smoke passed 17/17 with all four rows on v0.35.0. Config review: nothing holds the pin. Gaps for docs/upgrades.md: `mise install` before the update; restart each row (or run levels before the smoke) since the smoke dirties the prefix cache.
- escalation, slice 8: (1) gb10-2 back on the branch and v0.35.0 now; the session stays open until the architect is on the LAN to run the four short levels, the findings cell, and slice 10. (2) Continue now with the procedure fixes in docs/upgrades.md and slice 9.
- slice 8 gaps fixed in docs/upgrades.md (7727d8b): `mise install` in the move and rollback, levels before the smoke, a direct path for levels, the rollback re-pulls the old image.
- slice 9: gb10-2 back on the branch and v0.35.0; all four rows on v0.35.0. Live cell `gateway-route-preference`: frontier with Azure unreachable answered from the agent row (first request 11.6 s, the connect timeout, then 0.6 s); agent with its row stopped answered from Azure; smoke 17/17 after the deploy.
- escalation, slice 8 (off the LAN): (b) run the short levels from inside the LAN through a throwaway GuideLLM 0.9.0 container on a host other than the row's, removed after; `bench/short.sh` gains that mode. Slice 10 runs over the relay (single requests).
- slice 8 done (4cead09, 58247a5, 325a392, 75190dd): `--client <host>` runs a level from a throwaway container on another host; all four levels held from inside the LAN (agent 40/0, vision 107/0, audio 576/0, embedding 23,284/0); every row `validated_vllm = v0.35.0`; smoke 17/17 at 18:01:15Z; findings cell `vllm-v0.35.0`. Results now drop GuideLLM's `request_args` (request bodies).
- slice 10 done (e053de2, d13aa6b): the audio image drops `MIOPEN_FIND_MODE=FAST`; the 10/30/60/120 s probe passed and the audio level held (575/0) on it; cell `audio-miopen-rocm-10.1`; the gfx1151 watch entry is marked adopted and kept (the register's rule would delete it).

## Decisions

- post-quantum-rekey: the architect settled what `route-preference` builds, as aligned for another
  platform that uses agentgateway. `agent` is local first and falls back to Azure, as today. `frontier`
  is Azure first and falls back to local. A runtime setting adjusts the active route.
- post-quantum-rekey: the old age identity is gone from the laptop and gb10-2, and the architect
  replaced every copy of the old backup with the new one, so nothing the old keys protected can be
  decrypted. The goal may sync after `route-preference`.
- route-preference: there is no gateway route setting. A consumer picks its route by alias:
  `agent` is local first with Azure behind it, and `frontier` is Azure first with the agent row
  behind it, both always active. That meets the goal criterion's "runtime setting". Rejected: a
  committed per-alias side file, a `hosting gateway route` verb, and a request header.
- route-preference: only agent and frontier have both orders. vision, audio and embedding stay
  local first.
- route-preference: frontier falls back to the agent row on no reply, 5xx, 429, 401 or 403, and
  never on 400. The failing request itself is retried once on local, and Azure is evicted on its
  first failure.
- route-preference: every agent and frontier reply carries `x-gateway-side: local|azure`.
  `x-gateway-overflow` marks a reply from the alias's second side and names that side.
- route-preference: a pin is never held for want of a measurement. Each row's `measured_vllm`
  records the release its measurements ran on. A vLLM update is validated by `hosting gateway
  smoke` and one short bench level per row, and full re-measurement stays owed through
  `hosting profile stale` without blocking.
- route-preference: an update is validated by stability, not performance. A row's short level holds
  when it serves at load target without failed requests; its figures are recorded, never gated,
  until a longer history sets targets.
- route-preference: a row's short level, when it holds, moves its `validated_vllm`;
  `measured_vllm` keeps the last full measurement, and `hosting profile stale` lists the rows whose
  full measurement trails the pin.
- route-preference: the fallback's proof is an on-demand mock harness outside the check, plus
  live findings cells. Rejected: running agentgateway inside `mise run check`.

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
  local`; "The layout": the table reads the profiles on vLLM v0.35.0.
- architecture · principles/rolling-currency.md, "A held pin": add that a pin is never held for
  want of a measurement, and that the release it was measured on is recorded instead.
