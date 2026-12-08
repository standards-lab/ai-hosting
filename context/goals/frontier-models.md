# goal · frontier-models

- **State:** idle
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [ ] post-quantum-rekey

## Decisions

- plan: rejected fnox-locksmith, a tool over fnox that catalogued, linted, re-keyed, and rotated, and
  deleted its repository: fnox 1.52.0 documents the move to post-quantum keys itself, and three keys in
  seven configs don't justify a tool to maintain. The seven lint copies stay.
- plan: every fnox config moves to post-quantum recipients together, spike-go-harness's included. The
  Foundry key and every Torii key are then rotated once, and the old identities and backup are destroyed
  after that. The Foundry account's name isn't a credential and stays.
- plan: the architect makes the new identities on the laptop and gb10-2, and the backup.
- plan: the live cutover runs during BUILD, from the task branch sent to gb10-2 over SSH.
- plan: the Foundry rotation regenerates the Azure key not in use first, since regenerating a key stops
  its old value at once.
- plan: on a terminal, fnox 1.52.0's `set` with `-d` records only the description and stores no value. A
  first command without `-d` prompts for the value, and a second adds the description.
- plan: held pgvector at 0.8.7 in capstone-mikoshi and capstone-data-intelligence: 1.0.0 is a new major,
  and its own task, capstone.data-intelligence.mikoshi.pgvector-upgrade.
- plan: held GuideLLM at 0.8.1: 0.9.0 corrects percentiles and reuses connections, so its figures may not
  compare with the recorded findings until the rows are next measured.

## Pending edits

- standards-lab · roadmap/hosting-backlog.toml, `frontier-model-swap`: add the two rejected routes to
  another frontier model. Claude is excluded unless its Azure Marketplace billing is permitted on the
  subscription, since Marketplace charges bypass the Azure credits. A Pay-As-You-Go subscription is
  rejected, because the $50 Visual Studio credit can't pay for one.
