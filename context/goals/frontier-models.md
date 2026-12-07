# goal · frontier-models

- **State:** idle
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [ ] torii-frontier

## Decisions

- setup: Claude is excluded unless its Azure Marketplace billing is permitted on the
  subscription, since Marketplace charges bypass the Azure credits.
- foundry-account: kept the existing Foundry account, with no recreation and no project. It hosts
  gpt-5.2 on `/openai/v1`, and quota belongs to the subscription, so a new account gains nothing.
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
