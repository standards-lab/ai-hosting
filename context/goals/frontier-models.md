# goal · frontier-models

- **State:** building
- **Task:** foundry-account
- **Branch:** foundry-account

## Tasks

1. [ ] foundry-account
2. [ ] torii-frontier

## Task brief · frontier-models · foundry-account

**Problem**

Torii has no frontier model to route to, and spike-go-harness needs one beside the self-hosted
`agent` row. The Visual Studio subscription behind the Foundry account sits in Azure's Free quota
tier, where gpt-5.2 on GlobalStandard is the only frontier model with quota. gpt-5.4 and later and
Claude have none, and a Pay-As-You-Go subscription can't use the $50 Visual Studio credit. The
existing account already serves OpenAI-format deployments at its `/openai/v1` endpoint, so it can
host gpt-5.2 with no recreation and no project. ai-hosting also trails on several tool pins.

**Behaviors**
1. ai-hosting's currency command reports only one held item: agentgateway v1.7.0, held for
   torii-frontier, which takes v1.8.1 as its first slice. The bench runs on python 3.15.2.
2. The Foundry account holds a `gpt-5.2` deployment: version 2025-12-11, GlobalStandard, at the
   subscription's full quota of 3,000 units (3M tokens and 30,000 requests a minute), with
   `provisioningState` `Succeeded`. It sits beside the unchanged `gpt-oss-120b` (133),
   `gpt-5-mini` (41), and `gpt-audio-mini` (30).
3. The subscription's quota tier policy reads `OnceUpgradeIsAvailable`.
4. A budget named `frontier`, $20 a month on the Foundry account's resource group:
   - It filters on gpt-5.2's three GlobalStandard meters.
   - It alerts the subscription's owners and the architect at 100% of actual spend.
   - `gateway-overflow` stays at $50 with its three alerts.
5. Direct requests to the account's `/openai/v1` endpoint, made with the Foundry key, show that
   the `gpt-5.2` deployment:
   - answers both Chat Completions and Responses;
   - honours a forced tool call, both `tool_choice: required` and a named function;
   - returns reasoning that a follow-up Responses request sends back and the model accepts;
   - returns parallel tool calls in one reply;
   - stops at a client's maximum output tokens.
6. The gateway document records each Azure change with its commands as run and their answers. Its
   capacity and overflow tables list the deployment as `frontier`, not yet routed. The gateway
   findings hold the direct-request cell with its commands, time, figures, and tool versions, and
   print no key.
7. No `fnox.toml` value, Torii config, overflow switch, or existing deployment changes.

**Test seams**
- `mise run check`, which runs offline, for the upgrade slice and the documentation.
- `az` reads (`deployment list`, `quotaTiers`, the Consumption budgets API) and the findings
  cell's `curl` commands, for the Azure work.

**Slices**
1. **ai-hosting upgrades.** Bump age to 1.4.0, fnox to 1.51.0, huggingface_hub to 2.6.0,
   shellcheck to 0.12.0, uv to 0.13.13, claude-plugins (marathon) to 0.26.0, mteb to 2.27.36,
   and mise-action to v5.5.0.
   - Add a HOLDS line for agentgateway v1.7.0 that names v1.8.1 and torii-frontier.
   - Move python to 3.15.2 and drop its hold: torchcodec 1.0.0 ships version-independent
     wheels, so the hold's reason no longer stands.
   - Done when currency reports only held items and the check passes, with any SC2337 finding
     fixed.
2. **The quota tier and the deployment.** Switch the tier policy and deploy `gpt-5.2` at 3,000
   units. Record both commands and their answers in the gateway document's capacity section, with
   a `frontier` row in the capacity table.
3. **The frontier budget.** Create `frontier` through the Consumption API with the meter filter,
   then read both budgets back, and record the command and its answer.
4. **The findings cell.** Make direct `curl` requests to `/openai/v1` for each point in behavior
   5, and record them as a gateway findings section. The section also notes what torii-frontier
   needs: which formats answer natively, and any field the deployment refuses.

**Out of scope**
- The Torii `frontier` alias, the agentgateway v1.8.1 upgrade, and re-verifying overflow; all
  three belong to torii-frontier.
- Recreating the account, a Foundry project, a new subscription, and Claude.
- The post-quantum re-key, rotating values, and the secrets tool. `plan frontier-models` adds the
  re-key task after this task ships.

**Door**

Two-way. `az` can delete or revert the deployment, the budget, and the tier policy, and the task
releases no tag.

## Progress

slices 4/4 committed · standards ✓ · spec ✓ (1 gap closed) · editor ✓
- escalation, slice 1: python hold's torchcodec reason is false (1.0.0 ships py3-none wheels);
  move python to 3.15.2? yes, with an offline smoke test; the hold returns if it fails

## Decisions

- setup: Claude is excluded unless its Azure Marketplace billing is permitted on the
  subscription, since Marketplace charges bypass the Azure credits.
- foundry-account: kept the existing Foundry account, with no recreation and no project. It hosts gpt-5.2
  on `/openai/v1`, and quota belongs to the subscription, so a new account gains nothing.
- foundry-account: `frontier` is gpt-5.2, the only frontier model with quota in the Free quota
  tier. Swap to gpt-5.4 or later when quota appears, before gpt-5.2 retires on 2027-06-08.
- foundry-account: rejected a Pay-As-You-Go subscription for frontier models, because the $50
  Visual Studio credit can't pay for one.
- foundry-account: held agentgateway at v1.7.0. v1.8.1 changes retry buffering and default-user
  attribution, and becomes torii-frontier's first slice.
- foundry-account: lifted the python hold; python 3.15.2 runs the bench (torchcodec 1.0.0 ships
  version-independent wheels).
- re-key: all six `fnox.toml` move to post-quantum age recipients together once fnox 1.52.0 is
  released. This is a frontier-models task before torii-frontier.
- re-key: every value exposed in history is rotated once, after the post-quantum re-key.
- re-key: the secrets tooling is a new standalone Go repository, independent of marathon and
  ai-hosting and universal across users.
  - It keeps multiple manifests and passes through to fnox; existing keys are catalogued by hand.
  - Its lint replaces `lint-secrets` and `secrets.sh`.
  - Rejected: a command in marathon's binary; an inventory generated from the workspace, which
    misses secrets outside it; an upstream fnox contribution, since fnox's only extension point
    is Lua storage-provider plugins.
- re-key: the lint rule refusing classic X25519 recipients ships now and switches on in a
  repository once it pins fnox 1.52.0 or later.
- re-key: the tool generates the new backup identity in the architect's terminal and writes it,
  passphrase-encrypted, outside every repository. The old X25519 backup is destroyed after
  rotation.

## Pending edits

- standards-lab: frontier-models gains the re-key task between foundry-account and torii-frontier.
  Its `repos` gain go-ai, docinfer, capstone-bunrei, capstone-mikoshi, capstone-data-intelligence,
  architecture, and the new secrets repository. `plan frontier-models` makes this change.
- standards-lab: the catalog and workspace `order` gain the new secrets repository; its layer is
  decided at `plan`.
- standards-lab: torii-frontier's entry names agentgateway v1.8.1 as its first slice.
- standards-lab: a roadmap note to swap `frontier` to gpt-5.4 or later once the subscription's
  quota allows, before gpt-5.2 retires on 2027-06-08.
- standards-lab: `shared-secrets-lint` shrinks to web-components' comment-width step.
- standards-lab · retro: STANDARDS.md says a held pin carries its reason beside it, but currency
  reads holds only from `mise.bench.toml`'s `HOLDS`, so the agentgateway hold's reason sits away
  from `compose/torii/Dockerfile`. Decide whether the Dockerfile gains a See line, the standard
  is reworded, or `HOLDS` moves to `mise.toml`.
- architecture: the development-secrets principle covers post-quantum keys, the secrets tool, the
  X25519 lint rule, and the tool-run backup procedure. These land with the re-key task.
