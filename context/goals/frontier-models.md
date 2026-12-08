# goal · frontier-models

- **State:** building
- **Task:** secrets-manifest
- **Branch:** secrets-manifest

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [ ] secrets-manifest
4. [ ] secrets-rekey
5. [ ] secrets-adoption
6. [ ] post-quantum-rekey

## Task brief · secrets-manifest

**Problem**

Six repositories hold age-encrypted fnox configs, and nothing records which keys and secrets each
one has. The set can't be re-keyed or rotated together, and six lint copies miss some plaintext.
fnox-locksmith has no code yet. Its first release adds manifests, pass-through, drift, and the lint.

**Behaviors**

*Manifests*

1. A manifest is one TOML file in `~/.config/fnox/locksmith`. The directory follows
   `FNOX_CONFIG_DIR`, then `XDG_CONFIG_HOME`, and `--manifest` names a file anywhere.
2. A manifest lists public keys, each with a holder label, typed by hand. Each config lists its path,
   its keys by label, and its secrets by profile and variable name. It holds no secret value.
3. A path is absolute, starts with `~`, or is relative to the manifest. A config is one file's own
   contents, not fnox's merged view.
4. A malformed manifest, an unknown field, a duplicate label or key, or a config that two manifests
   in the directory hold is refused before anything runs or is written.
5. A rewrite is atomic and drops hand-written comments, which the README says. The TOML library
   discards comments when it reads a file.

*`register <config>`*

6. It records the config's secrets and matches its recipients to the manifest's keys. Running it
   again accepts the config's current contents. It refuses a recipient the manifest doesn't list.
7. With no manifest named, it uses the one that holds the config, else the directory's only manifest,
   else it refuses and lists the candidates. It refuses a config another manifest in the directory
   holds.

*`drift`*

8. It covers every manifest in the directory, or the one named. It reports added and missing secrets,
   differing recipients, and missing or unreadable configs. A changed value isn't drift.
9. It writes nothing, and exits 0 with no drift, 1 for drift or a failure, and 2 for a usage error.

*`fnox -- <arguments>`*

10. fnox gets the arguments unchanged, including `set NAME VALUE`, and the caller's own stdin, stdout,
    and stderr, so hidden prompts and piped values work. An interrupt reaches fnox, and
    fnox-locksmith waits for it to finish.
11. fnox-locksmith compares configs before and after the run and records only what the run changed,
    even when fnox fails. Drift from before the run stays drift. A manifest edited during the run
    keeps that edit.
12. A recipient the manifest doesn't list stays drift, with a warning. A change to an unregistered
    config prints a warning that names it.
13. The exit status is fnox's own. It is 1 when fnox succeeds but the manifest can't be updated, or
    when fnox is missing or older than 1.51.0.

*`lint`*

14. It checks the git repository it runs in, with no key, manifest, or network. It reports every
    finding without printing a value, and exits 1 if there are any.
15. It reads every tracked fnox config: `fnox.toml`, its hidden, `.config/`, and profile forms, and
    the tracked files they import, with their `source` files and `sync` values.
16. It refuses a secret with no description; an age provider's value that isn't age ciphertext, in
    either of fnox's two formats; and a config that doesn't parse.
17. It refuses a `default`, a `plain` provider's value, or a value with no provider, unless the entry
    sets `sensitive = false`.
18. It refuses a tracked age secret key, classic or post-quantum, and a local override file that is
    tracked or not ignored.
19. It refuses an X25519 recipient where the repository's mise configuration pins fnox at 1.52.0 or
    later, or at a version that isn't exact, such as `latest`. With no pin, the rule is off.

*Proof*

20. With real fnox and scratch keys, a secret set through fnox-locksmith appears in its manifest, one
    set with plain fnox is reported as drift, and the lint fails on a plaintext value.

**Test seams**
- The base module's exported API, over temporary directories, git repositories, and a stand-in fnox.
- The built command, through its arguments, streams, and exit code, with real fnox and age. Its
  configuration directory and keys are scratch, so no test reads the user's identity.

**Slices**
1. The upgrade: mise-action v5.6.0, with the currency command reporting nothing.
2. The command module, with `version`. The check covers both modules and leaves no binary behind, and
   a `build` task writes the command to `bin/`. The import lint holds the base to the standard library
   and BurntSushi/toml, and only the command may import go-cli-sdk. Until the base is tagged, the
   command's `go.mod` has a `replace` to the base in the same checkout, so the check passes with
   `GOWORK=off`.
3. `lint`, with the cases the existing lint tests cover and the new refusals.
4. Manifests, `register`, and `drift`.
5. Pass-through, with the proof as an integration suite that has its own task and CI job. The
   repository's standards gain the exit-status exception, and their rule against secret values as
   arguments is narrowed to commands fnox-locksmith composes itself.
6. Release preparation: a changelog for each module, a release workflow for both tags, archives for
   linux and darwin on amd64 and arm64 with checksums, and a README with usage and the mise pin. The
   archives build locally, and each binary reports its version.

**Out of scope**
- Re-keying, rotation, backup identities, and links between secrets that share a value
  (secrets-rekey).
- Any change to the six repositories' configs, lints, or existing secrets (secrets-adoption).
- Creating keys, detecting changed values, and fnox's `[files]` entries.

**Door**

One-way for the two release tags, which are public and never re-cut. The rest is two-way: at v0, the
manifest format and commands can still change.

**Release**
- `v0.1.0`, the base module
- `cmd/fnox-locksmith/v0.1.0`, the command, with the binaries attached

The release takes two pull requests in fnox-locksmith, not one merge commit for both tags. The task
branch merges and `v0.1.0` is tagged. A follow-up branch, `secrets-manifest-require`, then drops the
`replace`, pins the base at v0.1.0, and merges before the command is tagged. Approving the brief
approves that order; accepting the session brief authorizes the merges and tags. ai-hosting gets a
task branch for the goal record only.

## Progress

slices 0/6 committed · standards — · spec — · editor —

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
- secrets-manifest: a config belongs to one manifest in the default directory and lists its own keys
  by holder label. Secrets are recorded under their config, since a shared variable name doesn't mean
  a shared value; secrets-rekey adds any link between entries that share one.
- secrets-manifest: drift compares names and recipients, never values: a ciphertext hash would report
  drift on every pull.
- secrets-manifest: pass-through needs fnox 1.51.0 or later. go-ai, docinfer, capstone-bunrei, and
  capstone-data-intelligence pin 1.50.0, so secrets-adoption moves them.
- secrets-manifest: fnox 1.52.0, with post-quantum keys, was released on 2026-12-07, so
  post-quantum-rekey no longer waits on it. secrets-adoption's plan asks whether the 1.51.0 hold is
  still wanted.

## Pending edits

- standards-lab · roadmap/experiment.harness.spike-go-harness.toml: handed to the spike-go-harness
  session on 2026-12-07; drop this once its goal record holds it. `frontier` exists, so drop "once
  that alias exists" from `requests` and "once it exists" from `compaction-measurement`. `requests`
  issues the key with `hosting key issue`, which requires `--variable` and `--aliases`; list `agent`
  and `frontier`. `frontier` serves Chat Completions and Responses, not Messages. ai-hosting has no
  go-ai profile for it, and its `scripts/lint-go-ai-profiles.sh` refuses one, so the spike keeps any
  it needs. `compaction` counts with `Tokenize`, which Torii serves only on `embedding`.
- architecture · principles/development-secrets.md: age 1.4.0's `age-keygen` makes post-quantum keys
  by default, which fnox reads only from 1.52.0, and fnox refuses to mix the two kinds in one
  provider. Until post-quantum-rekey, a new key needs `age-keygen -pq=false`.
