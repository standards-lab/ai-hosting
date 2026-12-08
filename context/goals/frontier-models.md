# goal · frontier-models

- **State:** brief ready
- **Task:** secrets-rekey
- **Branch:** secrets-rekey

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [x] secrets-manifest
4. [ ] secrets-rekey
5. [ ] secrets-adoption
6. [ ] post-quantum-rekey

## Task brief · secrets-rekey

**Problem**

fnox-locksmith catalogues the age keys behind a set of fnox configs, but can't replace a key across
them, rotate a secret several configs share, or make the offline backup key. Doing it by hand, config
by config, leaves the set half changed when a step fails.

**Behaviors**

Re-key

1. `rekey <old>=<new>...` takes labels from one manifest. In every config that lists an old key, it
   replaces that key and re-encrypts every age value. The new identity then decrypts each value, the
   old one decrypts none, and the rest of the file is unchanged.
2. It refuses before changing anything, naming the cause: an unknown label, an old key no config
   uses, a config that already lists both keys of a pair, post-quantum keys mixed with others, a
   config that depends on other files, a config another loaded manifest also holds, or drift.
3. Every config is re-encrypted as a staged copy, and fnox on this machine must decrypt every copy
   before any is swapped in. So this machine needs an identity for a recipient each config ends with,
   as well as one that reads it now. The output names each new key and says to test it where it is
   held.
4. After an interruption, the same command finishes the job. A config that already lists the new keys
   isn't drift, and is re-encrypted again rather than trusted.
5. One manifest write ends the re-key: it records the new labels and deletes each old key no config
   in that manifest lists. The command then prints the secrets the old keys could read, which still
   need rotating, and names any other manifest in the directory that lists an old key.
6. Run again after it finished, it exits 1, changes nothing, and says the old label isn't in the
   manifest, that a finished re-key removes it, and that `drift` shows the current state.

Backup

7. `backup <label> <file>` makes a post-quantum identity with the installed age, which asks for the
   passphrase on the terminal. It writes only the encrypted identity, readable by its owner alone,
   and adds the public key to the manifest under the label, never the file's location.
8. It refuses an existing file, a path inside a git repository, a label already in use, and a run with
   no terminal. A failure leaves no partial file.

Rotation

9. A manifest can declare a labelled value with the command that issues it, and each secret that uses
   the value names its label. `register`, `fnox`, and `rekey` keep both.
10. `rotate <label>` runs the command and stores what it prints in every secret that names the label.
    The value is never displayed, logged, passed as an argument, or written unencrypted.
11. The command runs only once approved on the terminal, which shows the command, its scripts, and the
    configs and secrets that receive the value. A change to any of them, or to a script's contents,
    asks again. Unapproved with no terminal, it is refused. Approvals stay in the user's state
    directory, never in a manifest.
12. Before the command runs, every receiving config must match its manifest and accept a trial value
    in a staged copy, and each receiving secret must be inline ciphertext under an age provider its
    own config declares. A failed command, or output that is empty or not text, changes no config.
13. Every config is staged with the new value before any is swapped in. If storing fails, the error
    says to run `rotate` again and that an unused credential may remain at the issuer.

All commands

14. Every command that writes a manifest locks it, and `rekey` and `rotate` hold the lock throughout.
    A command that finds it held waits briefly, then fails and says so. When fnox has already run, the
    error says its change wasn't recorded.
15. A config or manifest edited during a `rekey` or `rotate` is never knowingly overwritten: each file
    is checked again just before it is replaced, and a change stops the run.
16. `rekey` and `rotate` remove staged copies an interrupted run left and approvals that no longer
    match. No command deletes a private key file or revokes a credential.

**Test seams**
- The built command with real fnox and age, in scratch home directories and on a pseudo-terminal.
- The base module's exported packages, with a stand-in fnox for failures and interruptions.

**Slices**
1. The manifest lock, in `register` and `fnox`.
2. `rekey` on scratch configs: staged copies, refusals, the swap, and the final manifest write.
3. `rekey` interrupted at each step, then finished by a rerun, with leftovers removed.
4. `backup`, then a re-key to the key it made.
5. Labelled values in the manifest, and approval of their commands.
6. `rotate` across several configs, with its failures and reruns.
7. Documentation and changelogs for the release.

**Out of scope**

Adding or removing recipients; re-keying configs that depend on other files; revoking old credentials;
rotating several values in one run; X25519 backups; any change to a real config or key.

**Door**

One-way: the two releases, with the commands and manifest fields they publish. fnox-locksmith 0.1.0
refuses a manifest that declares a value. The rest is two-way.

**Release**

`v0.2.0`, then `cmd/fnox-locksmith/v0.2.0`

## Progress

slices 7/7 committed · standards ✓ · spec ✓ · editor ✓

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
