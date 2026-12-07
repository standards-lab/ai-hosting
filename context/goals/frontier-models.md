# goal · frontier-models

- **State:** idle
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [ ] torii-frontier
3. [ ] secrets-manifest
4. [ ] secrets-rekey
5. [ ] secrets-adoption
6. [ ] post-quantum-rekey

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
- plan: each Torii key lists the aliases it may use, for every alias. Rejected: a switch for
  `frontier` alone.
- plan: Torii has no spending cap. Azure's spending limit stops service once the $50 credit, which
  the overflow shares, is spent, and the $20 `frontier` budget stays a warning.
- plan: `hosting key issue` has no default variable name. From secrets-adoption it writes through
  `fnox-locksmith`.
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

- standards-lab · retro: STANDARDS.md says a held pin carries its reason beside it, but currency
  reads holds only from `mise.bench.toml`'s `HOLDS`, so the agentgateway hold's reason sits away
  from `compose/torii/Dockerfile`. Decide whether the Dockerfile gains a See line, the standard
  is reworded, or `HOLDS` moves to `mise.toml`.
