# The gateway

This note records where each part of the gateway's config comes from. The gateway is agentgateway, on
a Kubernetes cluster whose own repository deploys it; ai-hosting holds its config, the `gateway`
group that renders and validates it, and the `key` group that issues its consumers' keys. [The
gateway document](../docs/gateway.md) holds the requirements, the reasoning behind each setting and
amount, the key procedure, what a deployment gives the config, and the open gaps. The [watch
register](../docs/watch.md) holds what agentgateway may change upstream, and [secrets](secrets.md)
holds the gateway's secrets. Spike files are cited from spike-model-gateway at `2f2e8c1`.

## What's built, and its sources

| Part in ai-hosting | Source |
| --- | --- |
| `gateway/Dockerfile`, whose `FROM` line is agentgateway's pin | the first pin, v1.7.0, from `gateway/agentgateway/deploy.env:6` |
| The config template, `gateway/config.template.yaml`, the key list `keys.toml`, and the overflow switches `overflow.toml` | `gateway/agentgateway/config.yaml`; the key-hash form from `scripts/agentgateway-deploy.sh`. The `frontier` route and each key's alias list are ai-hosting's own |
| The `gateway` group: `lib/gateway.sh`, `lib/gateway.jq`, `bin/hosting-gateway-*` | `scripts/agentgateway-deploy.sh`, `gateway/compose.sh` |
| The `key` group: `lib/key.sh`, `bin/hosting-key-*` | `scripts/agentgateway-deploy.sh`'s key generation |
| Currency's `FROM` rule over `gateway/Dockerfile`, with `crane` pinned; ai-hosting also applies it to `tests/gateway-mocks/Dockerfile` and to the bench client's image in `bench/client.env` | `scripts/currency.sh:28-49`, `mise.toml:8-9` |
| The watch register, `docs/watch.md`, and its check, `scripts/watch.sh` (`mise run watch`) | `docs/watch.md`, `scripts/watch.sh` |
| The gateway document, `docs/gateway.md` | `docs/gateway.md`, rewritten |
| Each row's go-ai profile, `go-ai/<alias>.json`, and its evidence ([go-ai/README.md](../go-ai/README.md)) | |

- Each file keeps one header and no source comment; the commit messages cite the spike.

ai-hosting first ran the gateway itself, as a compose stack on gb10-2 named Torii, with its own
Postgres, Collector, Tempo, Mimir, Loki, and Grafana, and the verbs `gateway up`, `down`, `reset`,
`status`, and `smoke`. That stack was removed on 2026-12-16, when the gateway moved to the cluster.

What the spike had and ai-hosting dropped: the six probes and the `rows-down` overlay with its
overlay code (`gateway/agentgateway/probes/`, `scripts/agentgateway-deploy.sh:139-195`), which
`acceptance` didn't need: its overflow cells stop the row's container instead ([gateway
findings](../docs/findings/gateway.md#gateway-overflow-agent)); `docs/findings/*.md` and
`docs/comparison.md`, which the gateway document links at `2f2e8c1`; the laptop's deploy and the
spike's `gateway:*` and `agentgateway-deploy` mise tasks; `deploy.env`; and the rendered config's
secrets.
