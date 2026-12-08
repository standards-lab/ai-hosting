# goal · frontier-models

- **State:** idle
- **Task:** none
- **Branch:** none

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [x] secrets-manifest
4. [x] secrets-rekey
5. [ ] secrets-adoption
6. [ ] post-quantum-rekey

## Decisions

- plan: variable names come from the manifest or the command, and one is required when the manifest
  has none.
- secrets-rekey: `rekey` and `rotate` need fnox 1.52.0 on `PATH`, which a repository that pins 1.51.0
  doesn't put there.
- secrets-rekey: `rekey` refuses to start if any config in the manifest has drifted, or if one it would
  change has a second hard link or age ciphertext outside a secret's value, even in a comment.
- secrets-rekey: `rekey` can't test keys held elsewhere, so post-quantum-rekey tests each device and
  the backup before destroying an old identity.
- secrets-rekey: a rotation command prints only the new value to stdout, with at most one trailing
  newline, and leaves the configs and the manifest alone, since an edit stops `rotate`. `hosting key issue
  --rotate` does neither, so secrets-adoption gives it such a mode, or keeps it separate, storing through
  `fnox-locksmith fnox`.
- secrets-rekey: `rotate` runs only on a machine that can read every config that receives the value. All
  seven `fnox.toml` files, spike-go-harness's included, list the `laptop` key, so the laptop can.
- secrets-rekey: an approval covers the receiving configs' public keys, so after post-quantum-rekey's
  re-key, each rotation asks for approval again, on a terminal.
- secrets-rekey: `rotate` never revokes. post-quantum-rekey revokes each old credential once its
  consumers use the new one, and its Foundry rotation regenerates the Azure key not in use, since
  regenerating a key stops its old value at once.
- secrets-rekey: a manifest that declares a rotation needs fnox-locksmith 0.2.0, so secrets-adoption pins
  0.2.0 or later.
- plan: from secrets-adoption, `hosting key issue` writes through `fnox-locksmith`.
- torii-frontier: `hosting key issue` overwrites the variable `--variable` names if the consumer's
  `fnox.toml` already holds it; only a rotate checks for it. A repository can now hold several keys,
  so an issue under a held name loses the first. secrets-adoption decides whether to refuse it.
- plan: the `fnox-locksmith` lint replaces every copy of `lint-secrets` and `secrets.sh`.
- secrets-manifest: each repository pins the command in `mise.toml` as fnox-locksmith's README shows,
  with `version_prefix = "cmd/fnox-locksmith/v"`: the bare `v` tags are the base module's, which has no
  binaries.
- secrets-manifest: pass-through needs fnox 1.51.0 or later. go-ai, docinfer, capstone-bunrei, and
  capstone-data-intelligence pin 1.50.0, so secrets-adoption moves them.
- secrets-manifest: the lint refuses a repository's X25519 recipients once its fnox pin is 1.52.0 or
  later, or isn't exact. The six repositories have X25519 recipients, so each one's move to 1.52.0 and
  its re-key go in one change.
- secrets-manifest: fnox 1.52.0, with post-quantum keys, is released, so post-quantum-rekey no longer
  waits on it. The plan holds fnox at 1.51.0 in the six repositories from secrets-adoption until
  post-quantum-rekey; secrets-adoption's plan asks whether that hold is still wanted.
- secrets-manifest: spike-go-harness, outside the six, also has a `fnox.toml` with X25519 recipients, a
  `lint-secrets.sh`, and a Torii key, and already pins fnox 1.52.0. secrets-adoption's plan asks whether
  it joins.
- secrets-manifest: the lint refuses a setting or provider type fnox 1.52.0 doesn't read, so a
  repository that needs a newer one waits for a `fnox-locksmith` release that knows it.
- plan: every registered config moves to post-quantum recipients together. The Foundry key and every
  Torii key are then rotated once, and the old X25519 backup is destroyed after that. The Foundry
  account's name isn't a credential and stays.

## Pending edits

- standards-lab · references.md, the fnox-locksmith entry: say it is released, with manifests,
  pass-through, drift, the lint, re-keying, rotation, and the backup command.
  Once secrets-adoption ships, replace "Its lint will replace the copies of `lint-secrets` and
  `secrets.sh`", since no copy remains.
- standards-lab · roadmap/frontier-models.toml, `post-quantum-rekey`: drop "Once fnox 1.52.0 is
  released:", since it is.
- standards-lab · roadmap/frontier-models.toml, `secrets-rekey`: "on today's key type" becomes "with a
  post-quantum key".
- standards-lab · roadmap: create a backlog goal for adding and removing recipients across a
  manifest's configs, and list it in `backlog`.
- standards-lab · roadmap/frontier-model-swap.toml: add the two rejected routes to another frontier
  model. Claude is excluded unless its Azure Marketplace billing is permitted on the subscription,
  since Marketplace charges bypass the Azure credits. A Pay-As-You-Go subscription is rejected, because
  the $50 Visual Studio credit can't pay for one.
- architecture · standards/go-elemental/README.md, the adjacent libraries: make "Four" "Five" and add
  "[fnox-locksmith](https://github.com/standards-lab/fnox-locksmith): manifests, a lint, re-keying, and
  rotation for the age keys and secrets in fnox configs."
- architecture · principles/development-secrets.md: age 1.4.0's `age-keygen` makes post-quantum keys
  by default, which fnox reads only from 1.52.0, and fnox refuses to mix the two kinds in one
  provider. Until post-quantum-rekey, a new key needs `age-keygen -pq=false`.
- architecture · principles/development-secrets.md, "Adding secrets to a repository": split
  `fnox -c ./fnox.toml set EXAMPLE_TOKEN -d "..."` into two commands, as fnox-locksmith's README does.
  On a terminal, fnox 1.52.0 records only the description and stores no value when `-d` is given. The
  command without `-d` prompts for the value, and a second one with `-d` adds the description.
- architecture · principles/development-secrets.md: once the devices are post-quantum, describe making
  the backup with `fnox-locksmith backup` and replacing a key with `rekey`.
