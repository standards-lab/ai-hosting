# ai-hosting

ai-hosting specifies how the organization's workstations host models: the vLLM rows each host
class serves, and the config of the one gateway in front of them.
[`docs/gateway.md`](docs/gateway.md) holds the gateway's requirements, reasoning, key procedure,
and deployment. The working context starts at [`context/README.md`](context/README.md).

## The gateway

[agentgateway](https://agentgateway.dev) is the one path from a consumer to a model. It runs on a
Kubernetes cluster beside the model hosts, whose own repository holds its manifests. This repository
holds its config, in [`gateway/`](gateway/), and issues its keys:

- **One address per alias:** each alias is at `https://<gateway>/<alias>/v1`, routed to the row that
  serves it, or for `frontier` to gpt-5.2 on Azure AI Foundry, with the agent row answering when
  Azure fails.
- **Keys:** a key for each consumer, which lists the aliases it may use. Its class, interactive or
  bulk, sets its priority and request buckets.
- **Overflow:** a fallback to Azure AI Foundry for agent, vision, and audio while their row is
  out.
- **A request log:** in Postgres, one row for each request it forwards.
- **Telemetry:** traces, metrics, and logs, for the deployment's Collector.

The `hosting gateway` commands render and validate the config, and the `hosting key` commands issue
its keys. [Deploying the config](docs/gateway.md#deploying-the-config) says what it needs around it.
Until 2026-12-16 the gateway ran on gb10-2 under the name Torii, which the findings keep.

## The `hosting` suite

`hosting <group> <verb>` installs, updates, and inspects a host's rows, its model store, and its
class's profile, renders the gateway's config, and issues the gateway's keys; `hosting` with no
arguments lists every command. `mise run install` links it into `~/.local/bin`, and `mise run uninstall` removes the link. Each host class has a directory under
`classes/` holding its profile, whose schema is [`classes/README.md`](classes/README.md), and its
runbook: [gb10](classes/gb10/runbook.md) and [strix-halo](classes/strix-halo/runbook.md). A runbook
gives the root steps a host needs first, the suite's install, and each row's commands.

`mise run check` runs five steps in order, each a script under `scripts/check/`: shellcheck,
links, lints, profiles (which validates every class profile), and tests (the shell tests under
`tests/`). Every step runs even after one fails, and the check fails if any did.

## The bench

The rows are measured from the laptop with GuideLLM and MTEB, in a mise environment of their own
that the check never installs: [`bench/README.md`](bench/README.md).

## Secrets

`fnox.toml` holds ai-hosting's development-time secrets: the Azure AI Foundry account's key and
name, ai-hosting's own bulk gateway key, and the password of [the gateway's
UI](docs/gateway.md#the-ui). They are encrypted to three recipients: `laptop`,
`gb10-2`, and the offline `backup`. No task is granted one yet. The [development-secrets
principle](https://github.com/standards-lab/architecture/blob/main/principles/development-secrets.md)
gives the convention and every step: supplying your own values, adding a device, rotating, and
restoring.
