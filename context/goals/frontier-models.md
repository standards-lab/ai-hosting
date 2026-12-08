# goal · frontier-models

- **State:** building
- **Task:** post-quantum-rekey
- **Branch:** post-quantum-rekey

## Tasks

1. [x] foundry-account
2. [x] torii-frontier
3. [ ] post-quantum-rekey

## Task brief · post-quantum-rekey

**Problem**

Seven repositories commit secrets encrypted to X25519 age keys, in public git history that a future
quantum computer could read. fnox 1.52.0 supports post-quantum keys. Re-encrypting doesn't protect
ciphertext already in history, so every credential in it is also rotated.

The seven are ai-hosting, go-ai, docinfer, capstone-bunrei, capstone-mikoshi,
capstone-data-intelligence, and spike-go-harness. The architecture repository holds the principle.

**Behaviors**
1. The seven repositories and gb10-2 run fnox 1.52.0, and every fnox config lists only post-quantum
   recipients, under today's names: `laptop` and `backup`, and `gb10-2` in ai-hosting.
2. Each new identity decrypts every config that lists it.
3. Each secrets lint refuses a tracked post-quantum age secret key as well as a classic one, and an
   X25519 recipient.
4. `hosting key issue` for a new key refuses, before any change, a variable the consumer's config
   already holds. `--rotate` still replaces a key, and the command still calls fnox directly.
5. The Foundry key and all nine Torii keys are new. Azure refuses the old Foundry key, and Torii answers
   each old Torii key with 401.
6. All five Torii aliases answer, and agent, vision, and audio each overflow to Azure once with their
   row stopped.
7. The development-secrets principle describes replacing keys with plain fnox, says post-quantum keys
   need fnox 1.52.0 and can't share a provider with classic ones, and sets a value and its description
   in two commands.
8. The gateway document says how a new Foundry key reaches the running gateway.
9. ai-hosting keeps its held pins in its main mise configuration, and its standards say a held pin's
   reason lives there. Currency reports these as held: vLLM and GuideLLM 0.8.1 in ai-hosting, docproc
   v0.13.0 in capstone-bunrei, which gains support for holds, and pgvector 0.8.7 in capstone-mikoshi and
   capstone-data-intelligence.
10. After the merge, the old identities and every copy of the old backup are destroyed.

**Test seams**
- The `hosting` command's shell tests, with fnox stubbed.
- Each repository's check, with the lint run against scratch configs and throwaway keys.
- The live gateway, for behaviors 5 and 6.

**Slices**
1. Upgrades: one slice per trailing repository, fnox 1.52.0 among them, with the holds in behavior 9.
2. The lint's secret-key rule in all seven repositories, and the refusal in `hosting key issue`.
3. New identities. gb10-2 gets the task branch and fnox 1.52.0 first, since an older fnox can't read an
   identity file that holds a post-quantum key. BUILD then pauses while the architect appends a new key
   to the identity file on the laptop and on gb10-2, makes the passphrase-protected backup and checks
   that it opens, and gives the session the three public keys.
4. The re-key: in each config, replace the recipients, run fnox's `reencrypt`, and confirm it decrypts
   without printing a value. The lint's X25519 rule lands with it.
5. The live cutover, at a time agreed with the architect, with consumers idle:
   1. Find which Azure key is in use without printing either. If neither matches, stop.
   2. Regenerate the key not in use and pipe it into ai-hosting's config.
   3. Rotate the nine Torii keys and commit.
   4. Send the branch to gb10-2, render, and restart the gateway, which stops every alias briefly.
   5. Verify the new keys, the old Torii keys' refusal, the five aliases, and the three overflows. Each
      overflow stops its row for about 70 seconds.
   6. Regenerate the old Azure key, confirm that Azure refuses the old value, and check `frontier` and
      one overflow again.
   7. Delete the unencrypted Azure key files left in go-ai and spike-model-gateway, each once confirmed
      to be for this Foundry account.
6. The principle in the architecture repository, and the gateway document.

After the merge and before sync: gb10-2 returns to `main`, renders, and decrypts. The architect then
removes the old identity from both devices and destroys every copy of the old backup, and both devices
are confirmed to still decrypt.

During BUILD, the branch reaches gb10-2 over SSH, directly into its clone. Nothing goes to GitHub before
the session brief is accepted. No command prints a secret or puts one in an argument, and no agent reads
an identity file.

**Out of scope**

Any tool over fnox, or a shared lint: the seven copies stay. pgvector 1.0.0, GuideLLM 0.9.0, vLLM
v0.35.0, and docproc v0.14.0 in capstone-bunrei. A newer frontier model.

**Door**

One-way in three places. Regenerating each Azure key ends its old value at once, and both happen during
BUILD, before the session brief. Destroying the old identities and backup, after the merge, ends access
to the old ciphertext. The re-key can be undone with git until then. Between the cutover and the merge,
the credentials on each `main` no longer work, and gb10-2 runs the task branch.

## Progress

slices 6/6 committed · standards done · spec done, no gaps · editor —
- slice 3: the architect made the three keys. The laptop's and the backup's each decrypt all seven
  configs, and gb10-2's decrypts ai-hosting's.
- slice 5: done, 2026-12-08 23:08Z to 23:25Z. The Foundry key is Azure's key2; Azure answers the old key1
  with 401, and Torii answers each of the nine old keys with 401. The five aliases answered, agent,
  vision, and audio each overflowed once, and `frontier` and vision's overflow passed again after key1
  was regenerated. gb10-2 runs the branch at `29b38fa`, fetched through `refs/incoming/`.
- slice 5 found: `hosting gateway up` replaces the Foundry key's file but doesn't restart Torii, so the
  session ran `docker restart gateway-torii-1`. Whether Torii reads the new file without it wasn't tested.
- slice 6: the principle and the gateway document.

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
