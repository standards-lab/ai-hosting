# goal · frontier-models

- **State:** brief ready
- **Task:** torii-frontier
- **Branch:** torii-frontier

## Tasks

1. [x] foundry-account
2. [ ] torii-frontier
3. [ ] secrets-manifest
4. [ ] secrets-rekey
5. [ ] secrets-adoption
6. [ ] post-quantum-rekey

## Task brief · frontier-models · torii-frontier

**Problem**

gpt-5.2 is deployed on the Foundry account, but no Torii alias reaches it, so spike-go-harness can't
run against it beside the self-hosted `agent` row. Every Torii key can use every alias, which was
harmless while the aliases ran on the workstations. `frontier` always spends the Azure credit that
the overflow also depends on. Torii also runs agentgateway v1.7.0, held for this task.

**Behaviors**
1. Torii runs agentgateway v1.8.1. Every existing alias, key, bucket, priority, and log attribution
   behaves as before, except where the gateway document records a change.
2. `/frontier/v1` answers Chat Completions and Responses from gpt-5.2, streaming and not. Its model
   list names `frontier`.
3. A request written for a self-hosted row succeeds on `frontier`:
   - vLLM-only fields are dropped.
   - `max_tokens` becomes `max_completion_tokens`, unless the client set that itself.
   - `temperature` and `top_p` are dropped when the request sets a reasoning effort other than
     `none`.
   - `service_tier` is dropped, so a client can't choose a dearer tier.
4. Encrypted reasoning returned with `store: false` is accepted on the next request.
5. `frontier` isn't overflow: its replies carry no overflow marker, and it has no overflow switch.
   When Azure refuses or is unavailable, the client gets that error, and no row answers instead.
6. Each key lists the aliases it may use. Torii answers 403 for an alias the key doesn't list, the
   tokenize route included. The render refuses a key with no list, an empty list, or an unknown
   alias.
7. The existing keys list agent, vision, audio, and embedding, and work as before. ai-hosting's own
   key also lists `frontier`.
8. `hosting key issue` takes a new key's aliases and the name of the variable it writes, with no
   default for either. Rotating a key keeps its aliases.
9. With its row stopped, each of agent, vision, and audio overflows to Azure with the marker, and the
   row answers again once restarted.

**Test seams**
- The render: template, key list, and class profiles in; gateway configuration or a named error out.
- `hosting key issue`, against a scratch key list and fnox config.
- Live requests to Torii, recorded as findings cells.

**Slices**
1. **Upgrades.** agentgateway v1.8.1, with its hold removed, and anything else that trails. Done when
   currency reports only held items, the check passes, and the gateway smoke passes on the redeployed
   stack. Checks log attribution and the new retry buffering, and updates the watch entries the
   release settles.
2. **Key permissions.** The alias list on every key, its render rules, and the two `hosting key issue`
   options. Live: each existing key still reaches its aliases, and a key is refused on one it doesn't
   list.
3. **The alias.** A render that accepts an alias with no row, and the `frontier` route with its
   rewrites. It goes live only with slice 2's permissions in place. The smoke gains one minimal
   `frontier` request.
4. **Overflow.** A few requests each to agent, vision, and audio with the row stopped, on v1.8.1, a
   real page and a real audio clip among them, in place of the load cells. Each stops a live row, so
   the architect agrees the time first.
5. **Documentation.** The gateway document describes the alias, the permissions, and that Azure's
   spending limit is the only cap. The findings gain the new cells.

**Out of scope**
- spike-go-harness's own key, which its `requests` task issues.
- A spending cap in Torii, and any change to the deployment or the Azure budgets.
- Messages requests to `frontier`: what the gateway's translation does is recorded, not promised.
- Re-keying, rotating existing values, and `fnox-locksmith`.

**Door**

Two-way. Rendering and redeploying the previous configuration reverts everything. Money spent isn't
recovered, but the live requests should cost well under $1.

## Progress

slices 5/5 committed · standards done · spec done · editor done
- escalation, slice 4: when may the agent, vision, and audio rows stop, one at a time? now; the
  architect keeps the consumers idle
- escalation, slice 4: the laptop is off the hosts' LAN, which the bench needs; replace the load
  cells with a few requests per alias, or wait for the LAN? a few requests per alias, now

## Decisions

- setup: Claude is excluded unless its Azure Marketplace billing is permitted on the
  subscription, since Marketplace charges bypass the Azure credits.
- foundry-account: kept the existing Foundry account, with no recreation and no project. It hosts
  gpt-5.2 on `/openai/v1`, and quota belongs to the subscription, so a new account gains nothing.
- foundry-account: `frontier` is gpt-5.2, the only frontier model with quota in the Free quota
  tier. Swap to gpt-5.4 or later when quota appears, before gpt-5.2 retires on 2027-06-08.
- foundry-account: rejected a Pay-As-You-Go subscription for frontier models, because the $50
  Visual Studio credit can't pay for one.
- plan: from secrets-adoption, `hosting key issue` writes through `fnox-locksmith`.
- torii-frontier: `hosting key issue` overwrites the variable `--variable` names if the consumer's
  `fnox.toml` already holds it; only a rotate checks for it. A repository can now hold several keys,
  so an issue under a held name loses the first. secrets-adoption decides whether to refuse it.
- plan: `fnox-locksmith` is a general tool in its own repository, with nothing in it about
  marathon, ai-hosting, Torii, or a particular variable name. Rejected: a command in marathon's
  binary; an inventory generated from the workspace, which misses secrets outside it; an upstream
  fnox contribution, since fnox's only extension point is Lua storage-provider plugins.
- plan: a manifest covers a set of age keys and the configs registered to them by path,
  uncommitted in `~/.config/fnox/locksmith` unless another path is named. Each identity has a
  holder label, never the backup's location. Existing keys are catalogued by hand.
- plan: `fnox-locksmith` passes any fnox command through, then updates the manifest. Variable
  names come from the manifest or the command, and one is required when the manifest has none.
- plan: `fnox-locksmith` runs a secret's rotation command, approved the first time and whenever it
  changes, since a shared manifest could otherwise run someone else's code. It records no
  permissions: the service that accepts a key enforces them.
- plan: `fnox-locksmith` is go-cli-sdk in a command module over a base module that doesn't import
  it. Releases attach binaries, pinned through mise everywhere.
- plan: its lint replaces `lint-secrets` and `secrets.sh`, and refuses an X25519 recipient where
  fnox is pinned at 1.52.0 or later. fnox is held at 1.51.0 in the six repositories from
  secrets-adoption until post-quantum-rekey.
- plan: every registered config moves to post-quantum recipients together, once fnox 1.52.0 is
  released. The Foundry key and every Torii key are then rotated once. The Foundry account's name
  isn't a credential and stays.
- plan: `fnox-locksmith` generates the new backup identity in the architect's terminal and writes
  it, passphrase-encrypted, outside every repository. The old X25519 backup is destroyed after
  rotation.

## Pending edits

- standards-lab · retro: ai-hosting's STANDARDS.md says a held pin carries its reason beside it, but
  currency reads holds only from `mise.bench.toml`'s `HOLDS`, so a held pin in a Dockerfile or
  `mise.toml` has its reason in another file. `HOLDS` is empty until secrets-adoption holds fnox.
  Decide before then whether the pin gains a See line, the standard is reworded, or `HOLDS` moves to
  `mise.toml`.
- standards-lab · roadmap: a backlog goal to fix `vision-azure`'s rewrite. On overflow, Messages and
  Responses get 400, because the rewrite drops `max_tokens` and sets `reasoning_effort` whatever the
  format (ai-hosting's `docs/findings/gateway.md`, gateway-overflow-v1.8.1).
- standards-lab · roadmap/experiment.harness.spike-go-harness.toml, before `requests` is planned:
  `frontier` exists, so drop "once that alias exists" from `requests` and "once it exists" from
  `compaction-measurement`. `requests` issues the key with `hosting key issue`, which requires
  `--variable` and `--aliases`; list `agent` and `frontier`. `frontier` serves Chat Completions and
  Responses, not Messages. ai-hosting has no go-ai profile for it, and its
  `scripts/lint-go-ai-profiles.sh` refuses one, so the spike keeps any it needs.
- standards-lab · context/ai-hosting.md, "The gateway": "Torii (agentgateway v1.7.0) fronts the
  rows" loses the version, which the Dockerfile holds, and gains `frontier`, gpt-5.2 on Azure with
  no row. The keys sentence gains each key's alias list, with 403 for any other alias. "Routes only
  the eight serving paths" holds for the rows; `frontier` has two. The cloud spend paragraph gains
  `frontier`'s capacity, 3,000, its $20 alert, and that the subscription's spending limit is the
  only cap.
- standards-lab · context/ai-hosting.md, "Overflow to Azure AI Foundry": "a client addresses an
  alias without knowing which backend answers" doesn't hold for vision, whose overflow refuses
  Messages and Responses.
