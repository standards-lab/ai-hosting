# ai-hosting context

ai-hosting specifies how the organization's local model hosts serve models: the settings the two
Framework desktops and the two GB10 workstations use, stated generally enough that another host of
the same class follows them. Its secrets, the `hosting` suite, and each class's profile and runbook
are built, and each host serves its rows from its clone. One agentgateway, on a Kubernetes cluster
beside the hosts, fronts the rows and a frontier model on Azure AI Foundry; this repository holds its
config. Each alias has its own base URL, open to the issued
keys that list it, and agent, vision, and audio overflow to Azure
([docs/gateway.md](../docs/gateway.md)). The [key list](../gateway/keys.toml) names the
consumers that hold a key; Pi sessions and Claude Code subagents are planned consumers, with keys
issued by the tasks that build them. ai-hosting is low-level infrastructure outside the five tiers,
beside the harness repositories, and is the one hosting repository on each workstation.

The layout holds on vLLM v0.34.0, the release its measurements ran on. The rows run v0.35.0,
where each row's short level held ([vllm-v0.35.0](../docs/findings/gateway.md#vllm-v0350)), and
`hosting profile stale` lists the full re-measurement each row owes. The four rows ran together
([layout](../docs/findings/vision.md#layout)): agent, audio, and embedding matched their rows alone
within their hosts' run noise, and vision matched at 2, 4, and 8 streams; at 32 it decoded no
slower, while the pages finished inside the second half read 3–4% under, past gb10-2's 1.5%. Each
row's cap and load target follow its cells. Overflow to Azure works live for chats to agent, vision,
and audio ([gateway-overflow-v1.8.1](../docs/findings/gateway.md#gateway-overflow-v181)); what each
alias gives up there is in the gateway document ([overflow](../docs/gateway.md#overflow)). go-ai's,
tools/infer's, and docinfer's live tiers pass through the gateway under their own keys
([client-tiers](../docs/findings/gateway.md#client-tiers)).

A row is one vLLM container serving one model under its role's alias (`agent`, `vision`, `audio`,
`embedding`); a host class is `gb10` or `strix-halo`. The gateway's fifth alias, `frontier`, has no row
of its own: it is `gpt-5.2` on the overflow's Foundry account first, with the agent row behind it
([frontier](../docs/gateway.md#frontier)).

Each host serves one row, by [the placement rule](../docs/policy.md#placement); the gateway's config
maps each row's alias to its host ([routes](../docs/gateway.md#routes)), and each row's port is in
its class's profile. Each Strix Halo host keeps its model store on its second NVMe ([strix-halo
runbook](../classes/strix-halo/runbook.md#the-model-store)), and both unlock remotely ([strix-halo
runbook](../classes/strix-halo/runbook.md#remote-unlock)).

Its goals live in the coordinator's roadmap (`standards-lab/roadmap/index.toml`, v1.ai.hosting).
It is built from experiment.hosting's spikes. Each capability's note cites the spike files it
comes from, as `path` at the spike's commit; the files themselves carry no source comments. A
planned capability's note also lists what is open at the plan of the task that builds it.

## Capability map

- **The `hosting` suite** (built): one command, `hosting <group> <verb>`, linked into
  `~/.local/bin` by `mise run install`, with the groups `engine`, `model`, `profile`, `gateway`,
  and `key` (`bin/`, `lib/`; [hosting-suite.md](hosting-suite.md)).
- **Host-class profiles** (built): one TOML profile per class, the one home of each row, with the
  `profile` group's validator, renderer, and `set` ([classes/README.md](../classes/README.md),
  [host-classes.md](host-classes.md)).
- **vLLM rows** (built): the `engine` group installs, updates, and uninstalls each class's rows,
  builds the audio image (`images/`), and reports the rows' status, served model, metrics, and GPU
  memory, read-only ([engines.md](engines.md)).
- **Model files** (built): the `model` group lists, pulls, and prunes the host's model store
  ([hosting-suite.md](hosting-suite.md)).
- **The gateway** (built): agentgateway's config, with a key's aliases, priority, and buckets, the
  `frontier` alias, overflow, and telemetry; the `gateway` group renders and validates it, the `key`
  group issues consumers' keys, and the cluster that runs the gateway deploys it
  ([docs/gateway.md](../docs/gateway.md), [gateway.md](gateway.md)). The embedding route has no
  cloud fallback.
- **Secrets** (built): the Foundry key and account, ai-hosting's bulk gateway key, and the
  password of the gateway's UI, age-encrypted in ai-hosting's committed `fnox.toml`, each
  described, and checked by `scripts/lint-secrets.sh` ([secrets.md](secrets.md)).
- **Runbooks** (built): one per host class, `classes/<class>/runbook.md`: the root steps, the
  suite's install, and each row's commands ([gb10](../classes/gb10/runbook.md),
  [strix-halo](../classes/strix-halo/runbook.md)).
- **The bench** (built): GuideLLM and MTEB in mise's `bench` environment, with a GuideLLM scenario
  for each purpose, the agent's among them, the cell runner `bench/cell.sh`, which runs a scenario
  against one row a level at a time, the short level `bench/short.sh`, which validates a vLLM
  release on a row, and the BelebeleRetrieval runner, all run from the laptop, or a level from a
  container on another host ([bench/README.md](../bench/README.md)). The scenarios and `levels.jq`
  derive from spike-model-layout's `bench/` at `e64d9c4`.
- **Findings** (built): the measurements behind a row's settings, each cell with its command,
  time, figures, and tool versions, which the profile's reasons cite: the embedding row's in
  [docs/findings/embedding.md](../docs/findings/embedding.md), the audio row's in
  [docs/findings/audio.md](../docs/findings/audio.md), the vision row's image budget and cap in
  [docs/findings/vision.md](../docs/findings/vision.md), the agent row's in
  [docs/findings/agent.md](../docs/findings/agent.md), and the standing layout cell, the four rows
  together, in [docs/findings/vision.md](../docs/findings/vision.md#layout).
- **Upgrade evaluation** (built): the convention for evaluating a vLLM release, a row's settings,
  or a replacement model ([docs/upgrades.md](../docs/upgrades.md)), the policy every candidate
  meets ([docs/policy.md](../docs/policy.md)), one descriptor a host
  ([docs/hosts/](../docs/hosts/)), and the `hosting-upgrades` skill, whose `setup`, `survey`, and
  `measure` modes run it
  ([.claude/skills/hosting-upgrades/](../.claude/skills/hosting-upgrades/)).
- **Admin tooling** (planned): experiment.admin's Go CLI, which implements the profile schema
  ([classes/README.md](../classes/README.md)), built after experiment.admin's intake.
- **One hosting repository per workstation** (built): each host runs the suite from one clone,
  `~/ai-hosting`, and `engine install` and `update` refuse a container outside the rows that holds
  a row's name or port ([gb10](../classes/gb10/runbook.md#install-the-suite),
  [strix-halo](../classes/strix-halo/runbook.md#install-the-suite)).
