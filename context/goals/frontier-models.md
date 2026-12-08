# goal · frontier-models

- **State:** brief ready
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

slices 6/6 committed · standards ✓ · spec ✓ (round 2) · editor ✓

## Decisions

- plan: `fnox-locksmith` runs a secret's rotation command only once it is approved, the first time and
  whenever it changes, since a shared manifest could otherwise run someone else's code.
- plan: variable names come from the manifest or the command, and one is required when the manifest
  has none.
- plan: `fnox-locksmith` generates the new backup identity in the architect's terminal and writes it,
  passphrase-encrypted, outside every repository. Its label in a manifest never gives its location.
- secrets-manifest: the roadmap puts that identity "on today's key type", written before fnox 1.52.0.
  secrets-rekey's plan asks whether it is X25519 or post-quantum.
- secrets-manifest: rejected a ciphertext hash in the manifest, which would report drift on every pull.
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
  pass-through, drift, and the lint, and mark re-keying and rotation planned until secrets-rekey ships.
  Once secrets-adoption ships, replace "Its lint will replace the copies of `lint-secrets` and
  `secrets.sh`", since no copy remains.
- standards-lab · roadmap/frontier-models.toml, `post-quantum-rekey`: drop "Once fnox 1.52.0 is
  released:", since it is.
- standards-lab · roadmap/frontier-model-swap.toml: add the two rejected routes to another frontier
  model. Claude is excluded unless its Azure Marketplace billing is permitted on the subscription,
  since Marketplace charges bypass the Azure credits. A Pay-As-You-Go subscription is rejected, because
  the $50 Visual Studio credit can't pay for one.
- architecture · standards/go-elemental/README.md, the adjacent libraries: make "Four" "Five" and add
  "[fnox-locksmith](https://github.com/standards-lab/fnox-locksmith): manifests and a lint for the age
  keys behind fnox configs."
- architecture · principles/development-secrets.md: age 1.4.0's `age-keygen` makes post-quantum keys
  by default, which fnox reads only from 1.52.0, and fnox refuses to mix the two kinds in one
  provider. Until post-quantum-rekey, a new key needs `age-keygen -pq=false`.
