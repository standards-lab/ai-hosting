# The gateway

Torii, the workspace's agentgateway deployment, fronts the four vLLM rows and one frontier model on
Azure AI Foundry from one compose stack on gb10-2, run from that host's clone of ai-hosting by the
`hosting gateway` group. Each alias has its own base URL, `http://gb10-2:3000/<alias>/v1`, behind a
key the `hosting key` group issues. This document holds the gateway's requirements, the reasoning
behind each setting and amount, how to issue keys and operate the stack, and the gaps it leaves
open. The files are the settings' one home:

- the stack: [`compose.yml`](../compose.yml), one [`compose/<service>.yml`](../compose) per
  service, and each service's `compose/<service>/Dockerfile`, whose `FROM` line is its pin;
- Torii's config: [`compose/torii/config.template.yaml`](../compose/torii/config.template.yaml),
  the key list [`keys.toml`](../compose/torii/keys.toml), and the overflow switches
  [`overflow.toml`](../compose/torii/overflow.toml), which `hosting gateway render` turns into
  `compose/torii/config.yaml` with each row's port and model from the
  [class profiles](../classes/README.md);
- the commands: [`lib/gateway.sh`](../lib/gateway.sh), [`lib/gateway.jq`](../lib/gateway.jq), and
  [`lib/key.sh`](../lib/key.sh), behind `bin/hosting-gateway-*` and `bin/hosting-key-*`.

The gateway is built from spike-model-gateway at `2f2e8c1`, whose evidence this document cites
rather than copies: the findings [agentgateway.md][f-agentgateway], [routing.md][f-routing],
[priority.md][f-priority], and [answer.md][f-answer], and the candidate comparison
[comparison.md][comparison]. What agentgateway may change upstream that bears on this gateway is in
the [watch register](watch.md).

## Requirements

The requirements come from the coordinator's AI hosting note (standards-lab
`context/ai-hosting.md`, "The gateway" and "Overflow to Azure AI Foundry") and the gateway task:

1. **One base URL per alias.** `/<alias>/v1` on one consumer port: `agent`, `vision`, `audio`, and
   `embedding`, each sent to its alias's row ([Routes](#routes)), and `frontier`, sent to a
   deployment on Azure with the agent row behind it ([Frontier](#frontier)).
2. **Gateway-issued keys.** A missing, unknown, or revoked key gets 401 on every path, before
   routing, and a key gets 403 on an alias it doesn't list ([Keys](#keys)).
3. **Serving endpoints only.** Only the eight serving paths reach a row, only two reach `frontier`'s
   deployment, and a path holding a dot segment is refused ([Routes](#routes)).
4. **Priority and buckets per key.** Each key gives its requests a vLLM priority and draws on its
   own request bucket; embedding is held to 78 requests a second. The gateway charges no token
   budget ([Limits and priority](#limits-and-priority)).
5. **Overflow to Azure AI Foundry** for agent, vision, and audio while the row is down or
   refusing, each reply marked `x-gateway-overflow: azure`; embedding has no cloud fallback, and
   nothing overflows under IL6 ([Overflow](#overflow)). Cloud spend is governed in Azure, by each
   deployment's capacity, Cost Management budgets that alert, and the subscription's spending limit
   ([Capacity and cloud spend](#capacity-and-cloud-spend)).
6. **Telemetry with no content.** Traces, metrics, and logs in the stack's own stores, and a
   request log in Postgres holding metadata only ([Telemetry](#telemetry)).
7. **No secret in the clone's rendered files.** The Foundry key and account and the passwords of
   Torii's UI and Grafana come from ai-hosting's fnox when the stack starts
   ([Secrets and Postgres](#secrets-and-postgres)).
8. **No tailnet identifier committed.** Hosts go by short name; their addresses are looked up on
   gb10-2 at render ([Operating the stack on gb10-2](#operating-the-stack-on-gb10-2)).

Access control doesn't rest on the tailnet: production has none, and its routing service reaches
the stack another way. In development the rows stay reachable directly on the tailnet; making the
gateway the only network path to them is for production's networking and platform teams.

## The stack

One compose project, `gateway`, laid out as go-web-service's is at `2e31ca4`: the root
`compose.yml` names the project and includes one file per service, and each service builds from
its own directory, which carries its config. Every service is always on; no compose profile gates
the observability services.

| Service | Image | Publishes | Holds |
| --- | --- | --- | --- |
| Torii | `cr.agentgateway.dev/agentgateway` | the consumer port, 3000, and the UI, 3001, on gb10-2's tailnet address | nothing; reads its config from the mounted directory |
| Postgres | `postgres` | nothing | the request log |
| OpenTelemetry Collector | `otel/opentelemetry-collector-contrib` | nothing | nothing |
| Tempo | `grafana/tempo` | nothing | traces, 24 h |
| Mimir | `grafana/mimir` | nothing | metrics |
| Loki | `grafana/loki` | nothing | logs |
| Grafana | `grafana/grafana` | 3002 on gb10-2's tailnet address | its own state |

Torii's admin API stays on the container's own loopback (`adminAddr: localhost:15000`), so no
published port reaches it, and its stats port, 15020, is reached only by the Collector on the
compose network. The UI listener is its own gateway, `ui`; the consumer gateway is named
`consumer`, not `default`, because the UI attaches itself to a gateway named `default` when
`ui.gateways` is unset.

Torii's config directory, `compose/torii/`, is bind-mounted read-only, not baked into an image:
the render writes it on gb10-2, and agentgateway reloads it in place. The directory is mounted,
not the file, so the rename that moves a rendered copy into place reaches the container. Its
`storage` is `readOnly`, so the UI reads the config and a save from it answers 403: no key or
route is created outside git.

## Routes

The `consumer` gateway has one route per alias, and embedding's tokenize route
([Tokenize](#tokenize)). Each alias's route matches `/<alias>/v1` and below, rewrites the prefix to
`/v1`, and sends the request to one `ai` backend. Except on `frontier`, whose first group is its
Azure deployment ([Frontier](#frontier)), the backend's first priority group is the alias's row: a
custom provider at the row's host and port, over plain HTTP on the tailnet, listing Chat
Completions, Messages, Responses, and embeddings. The provider keeps the client's model, the alias,
which each row serves as its only model name. Nothing fails over between hosts
([placement](policy.md#placement)): a row's alias has that row in its backend and at most its own
Azure deployment, and `frontier`'s has its deployment and the agent row.

The map from alias to host has one home, the template's `hostOverride` on each row provider
(`gb10-1`, `gb10-2`, `framework-1`, `framework-2`); the render appends each row's port from the class
profiles, which name no host. A plain host backend names its alias instead of a host (`host:
embedding`), and the render gives it that alias's rendered row host and port; so does the row
behind `frontier` (`hostOverride: agent`).

### Route `ai`, not the `llm` section

agentgateway serves models two ways: an inline `ai` backend on a route, or the top-level `llm`
section. The gateway uses route `ai`. At v1.8.1 the `llm` section takes one path prefix for every
gateway it is attached to, so serving the aliases from it takes one port per alias, with each
model authorized on its own listener; the spike trialled that form and it passed
([routing.md][f-routing], "The trial", "Final verdict", and "Realignment on route `ai`").
agentgateway's docs recommend routing-based configuration for path-based LLM routing, and route
`ai` keeps the route's retries and priority groups. The UI labels an inline `ai` backend
"legacy", and the [watch register](watch.md#agentgateway-route-ai-backends-deprecated) tracks what
would move the gateway to `llm`.

### Serving paths and `/models`

Route policies run in a fixed order, the URL rewrite before the direct response, so the
allow-list sees `/v1/...`. The first conditional direct response whose condition holds answers:

- **`/v1/models`** is answered by the gateway itself, whether or not the row is up, in OpenAI's list
  shape. It lists one model,
  `{"id":"<alias>","object":"model","owned_by":"gateway","root":"<model>"}`: the alias, with `root`
  set to its row's model from the class profile, or on `frontier` to the deployment the template
  names. A client that takes the one listed model (go-ai's tier, the `infer` CLI) gets the alias
  during an overflow too, and go-ai's `Model.Native` carries the served model. `/v1/models/<id>` is
  left out: no client reads one model.
- **Any path off the allow-list** gets 404. A row's allow-list is the eight serving paths
  (`frontier` has [its own](#only-its-own-deployment)): `/v1/models`, `chat/completions`,
  `completions`, `messages`, `responses`, `embeddings`, `audio/transcriptions`, and
  `audio/translations`. No row serves the two audio paths today: the audio row, Gemma 4 on vLLM,
  answers each with its own 404, `{"detail":"Not Found"}`, and its interface is chat completions
  with the clip as input, as is gpt-audio-mini's on overflow
  ([client-tiers](findings/gateway.md#client-tiers)). vLLM's root routes (`/metrics`, `/health`,
  `/tokenize`, `/docs`) are among those refused, so no consumer key manages a model; embedding's
  tokenize route alone reaches one, `POST /tokenize` ([Tokenize](#tokenize)). A path under no alias
  is unrouted, and gets 404 too.

On a row's route, Chat Completions, embeddings, Messages, and Responses are typed request formats
(`ai.routes`), so the gateway sets each provider's model in the body and its path, which `detect`
does for neither on a JSON body, and adds `stream_options.include_usage` to every Chat Completions
stream, so a stream's usage is read whether or not the client asks. The keys are path suffixes,
matched longest first with `"*"` last; the rest stay `detect` ([agentgateway.md][f-agentgateway],
"Behavior 3"; [priority.md][f-priority], "Answer for this task").

### Dot segments

By default agentgateway matches the raw path and doesn't normalize dot segments, at v1.8.1 as at
v1.7.0 ([torii-v1.8.1](findings/gateway.md#torii-v181)): in the spike, `/agent/v1/../../metrics`,
`/agent/v1/%2e%2e/%2e%2e/metrics`, and `/agent/v1/..%2f..%2fmetrics` each matched the agent route
and reached gb10-1, where vLLM's own 404 protected its root routes
([agentgateway.md][f-agentgateway], "The paper inventory"). The consumer gateway's authorization
rule denies a path containing `..` or matching `%2e` or `%2f` in either case, before routing. It
refuses any `%2e` or `%2f`, a superset of the encoded dot segment, since no serving path holds
either. A network rule can't do this, since the requests come from the gateway itself. v1.8 adds
path normalization, `frontendPolicies.http.normalize`, which the gateway doesn't set ([watch
register](watch.md#agentgateway-path-normalization)).

### Tokenize

`POST /embedding/v1/tokenize` reaches the embedding row's `/tokenize`, which vLLM serves at the
row's root, not under `/v1`. docinfer chunks documents by e5 token counts through go-ai's
`Tokenize`, which appends `tokenize` to the alias's base URL. The request is
`{"model":"embedding","prompt":"…","add_special_tokens":true}`, and the row's reply,
`{"count":N,"max_model_len":512,"tokens":[…]}`, passes through unchanged.

- **Its own route.** `embedding-tokenize` matches the exact path and POST alone, and rewrites the
  whole path to `/tokenize`. agentgateway ranks an exact path above any prefix, so the request never
  reaches the embedding route's allow-list; a GET, `/embedding/v1/detokenize`, and every other path
  still fall to the embedding route and its 404. No other alias has one.
- **A plain host backend,** the embedding row's host and port, with no `ai` backend: the reply is
  vLLM's own shape, not a model format, and there is no Azure group to fall back on.
- **The same key check.** The key and the dot-segment rule sit on the `consumer` gateway, so a
  missing or unknown key gets 401 here as on every route. The route serves the `embedding` alias,
  so a key that doesn't list `embedding` gets 403 ([Aliases](#aliases)).
- **No bucket.** It is outside embedding's two buckets and has none of its own: a tokenize call is
  cheap, and a chunking run makes far more of them than it makes embeddings, so drawing on
  embedding's buckets would spend them on counting. A bulk consumer bounds its own concurrency.
  The cells measured no need for one: four callers back to back, docinfer's concurrency, made 253
  tokenize calls a second beside the embedding row at its load target, which held 77.98 requests a
  second against 77.96 alone ([gateway-tokenize](findings/gateway.md#gateway-tokenize)).

## Keys

Every request on the consumer port needs a gateway-issued key, sent as `Authorization: Bearer
<key>`, checked before any route is chosen (`apiKey.mode: strict`): a missing, unknown, or
revoked key gets 401, on alias routes and unrouted paths alike. The key is removed before the
request is forwarded, so no row or deployment sees it.

A key is 32 random bytes written as 64 lowercase hex digits. The key list,
[`compose/torii/keys.toml`](../compose/torii/keys.toml), holds one `[[keys]]` entry per consumer:
its name, its class (`interactive` or `bulk`), the aliases it may use, and the key's SHA-256 in
lowercase hex, which is how agentgateway hashes a presented key, over its exact characters with no
newline ([agentgateway.md][f-agentgateway], "Keys"). The render expands each entry from its class's
template key, with the hash as `keyHash` and the consumer, class, and aliases in its metadata, which
every per-key policy reads. The key itself lives only in the consumer repository's own age-encrypted
`fnox.toml`, encrypted to that file's recipients, under a variable named when it is issued. That
variable is `AI_GATEWAY_TOKEN` for every key but two, whose repositories already hold another key
under that name: `mikoshi-bunrei`'s is `BUNREI_GATEWAY_TOKEN` in capstone-mikoshi, and
`capstone-data-intelligence-mikoshi`'s is `MIKOSHI_GATEWAY_TOKEN` in capstone-data-intelligence.

### Aliases

A key reaches only the aliases its entry lists. Any other alias answers it 403, `authorization
failed`, on every path under the alias's base URL, `/models` and embedding's tokenize route
included. There is no default and no wildcard: the render refuses an entry with no `aliases`, an
empty list, or an alias the template doesn't route, so a new alias is closed to every key until
the key list adds it.

- **The render writes each route's rule.** The template holds none. Each rendered route's
  `authorization` requires the alias its backends serve: the route's own name for an `ai` backend,
  and the alias a plain host backend names, so `embedding-tokenize` requires `embedding`. The render
  refuses a route that doesn't serve exactly one alias, so no route can be added without a rule.
- **`require`, not `deny`.** The rule is `require: '"agent" in apiKey.aliases'`. A `deny` whose
  expression errors doesn't deny, while a `require` that errors refuses, so a key with no `aliases`
  is refused everywhere.
- **Before the buckets.** A refused request draws on no bucket, so a key that doesn't list
  `embedding` can't spend the bucket every embedding caller shares
  ([gateway-key-aliases](findings/gateway.md#gateway-key-aliases)).

### The key procedure

The key procedure runs on the architect's laptop, beside the consumers' checkouts; the `key` verbs
run on any host and commit nothing.

1. **Issue.** `hosting key issue <consumer> <class> <repository> --variable <name> --aliases
   <alias>[,<alias>...]` validates the consumer's name, the class, the variable's name, the aliases,
   the consumer's `fnox.toml` (exactly one age provider), and the key list. It refuses a consumer the
   list already holds. It also refuses a variable the `fnox.toml` already holds, since the new key
   would overwrite its value: name another variable, or, if nothing uses the value, remove it first
   with `fnox -c <repository>/fnox.toml remove <name>`. It then generates the key, writes it with
   `fnox set`, by stdin, into `<repository>/fnox.toml` as the variable, with a description, and only
   then writes the hash, class, and aliases into the key list. Neither option has a default. No key
   is printed or put on a command line.
2. **Rotate.** `hosting key issue <consumer> <class> <repository> --variable <name> --rotate`
   replaces a held key: a new key in the consumer's `fnox.toml`, and its hash and class in the
   consumer's entry, which keeps its aliases. The key list doesn't record the variable, so a rotate
   names it too, and is refused when the `fnox.toml` holds no such variable: a mistyped name would
   leave the old key under the real one, dead after the next render. The old key works until gb10-2
   renders.
3. **Revoke.** `hosting key revoke <consumer>` deletes the consumer's entry, its hash, from the key
   list. It leaves the consumer's `fnox.toml` as it is; the key there stops working once gb10-2
   renders. Before issuing the consumer a new key under the same variable, remove that variable from
   the `fnox.toml`.
4. **List.** `hosting key list` prints each consumer the key list holds, with its class and
   aliases. To change a held key's aliases, edit its entry's `aliases`; the key stays the same.
5. **Commit.** After an issue or a rotate, commit the consumer repository's `fnox.toml` there, and
   ai-hosting's `compose/torii/keys.toml` here; after a revoke or a change of aliases, the key list
   alone. Push what changed.
6. **Apply.** On gb10-2, pull ai-hosting's clone and run `hosting gateway render`. agentgateway
   reloads the keys in place, with no restart: a new key is admitted, and a removed one gets 401
   on its next request while requests already running finish.

go-ai and docinfer hold interactive keys, under which go-ai's live tier, plain and under each
alias's profile, tools/infer's, and docinfer's pass through the gateway
([client-tiers](findings/gateway.md#client-tiers)). ai-hosting holds a bulk key, consumer
`ai-hosting` in its own `fnox.toml`, for the bulk class's priority and bucket checks and for upgrade
measures through the gateway. Only that key and spike-go-harness's, an interactive one, list
`frontier`. Every other consumer gets its key from `hosting key issue` in the task that builds it.

## Limits and priority

Each key's class, in its metadata as `apiKey.class`, sets its priority and its request bucket.

| Key class | Priority (agent, vision) | Request bucket, each chat route |
| --- | --- | --- |
| `interactive` | 0 | 1,200 a minute |
| `bulk` | 10 | 600 a minute |

No key has a token budget: the rows' own capacity bounds self-hosted work, and cloud spend is
governed in Azure ([Capacity and cloud spend](#capacity-and-cloud-spend)). Postgres keeps the
request log, which records each request's usage.

### Priority

On the agent and vision rows' providers, and on `frontier`'s agent row provider,
`ai.transformations` sets each request's vLLM `priority` from the key's class: 0 for interactive, 10
for bulk. Those two rows run `--scheduling-policy priority` (their class profile), where a lower
value is served first, so interactive work is taken ahead of bulk's waiting requests. Every typed
request to the two rows carries it, Messages too.

- The transformation sits on the row's provider, not the route, so a request Azure answers never
  carries it: each attempt of a retry starts again from the client's body, and the Azure provider
  has no transformation.
- The provider's policies are registered once the provider is chosen, before the request's
  snapshot, so `apiKey.class` is in the expression's context; the provider's `ai` policy merges
  field by field with the route's, so the route's typed formats still apply. An expression that
  fails, such as one with no key, leaves the field out.

In the spike, against a capturing mock row, bulk's chat reached the row with `"priority":10`, an
interactive key's with `0`, the audio row's with none, and bulk's chat sent while the row was
unreachable reached Azure with none ([priority.md][f-priority], "Answer for this task").

With the rows full of bulk work through the gateway, an interactive request waited behind no
bulk one: on vision its first token came in 20 s where a bulk page sent with it waited 137 s, and
on agent in 0.5 and 2.5 s where bulk's waited 16.6 and 21.9 s. Priority orders vLLM's waiting
queue and doesn't preempt: the interactive request started only as a running bulk one finished,
and neither row preempted a request
([gateway-priority-vision](findings/gateway.md#gateway-priority-vision),
[gateway-priority-agent](findings/gateway.md#gateway-priority-agent)).

### Request buckets

On agent, vision, audio, and frontier, each key draws on a bucket of its own (`localRateLimit` keyed
by `apiKey.name`), so one key's refusals leave another's untouched. A `frontier` request the agent
row answers draws on `frontier`'s buckets, not agent's. The first conditional entry whose condition
holds is the request's: bulk's 600 a minute, then every other key's 1,200. Each holds a full
minute's worth at once and is refilled each minute. Neither binds in normal use: the heaviest bulk
load the spike ran, vision at 20 concurrent, is about 1.9 requests a second, some 116 a minute, and
an interactive key's, the audio overhead cell, 64 requests in about 20 s
([agentgateway.md][f-agentgateway], "The cap cells" and "Slice 2 · overhead"). In the spike, bulk
was refused by its own bucket while another key kept answering on the same alias
([priority.md][f-priority], "bulk's bucket (behavior 14)"). On the live gateway, ai-hosting's bulk
key got 429 past its 600th request on a route and go-ai's interactive key past its 1,200th, each key
and each route drawing on its own bucket ([gateway-buckets](findings/gateway.md#gateway-buckets)).

Embedding has two rules: a global bucket of 78 a second, with no key, which every caller shares,
and a bucket of 156 a second per key. 78 is the most the embedding row keeps with no error on
framework-2, measured with the row alone, with no margin
([e5-rate-sweep](findings/embedding.md#e5-rate-sweep)). The per-key bucket is twice the global, so
the global binds first for any one key; a request either rule refuses counts against neither.
Embedding's clients send many small requests a second, so its buckets refill each second, where
the chat routes' refill each minute. Embedding's tokenize route draws on neither bucket
([Tokenize](#tokenize)).

A bucket counts each client request once, before the retry. Past it the gateway answers 429 with
`Retry-After` and `x-ratelimit-*` itself: the row never sees the request, so a bucket's 429 evicts
nothing and sends nothing to Azure. Buckets are local to the agentgateway process, and a reload
that changes a rule starts it full. The `Retry-After` reads as the whole seconds to the refill,
rounded down, so a client that waits exactly that long can be refused once more; a client's retry
policy allows one attempt more than the arithmetic gives ([answer.md][f-answer], "Step 5 · the
retry proof (behaviors 6–8)").

### Row refusals, retry, and health

Each row's vLLM answers 503 once its queue limit is full. The row's [class
profile](../classes/README.md#a-rows-keys) sets the limit, twice the row's cap unless the profile
gives a reason. At v0.34.0 the limit, `--max-num-queued-reqs`, counts the row's unfinished requests,
running and waiting together, so a row holds its queue limit in flight and its queue limit less its
cap waiting ([The queue limit counts running
requests](findings/gateway.md#the-queue-limit-counts-running-requests)). The gateway acts on that
refusal (`frontier`'s retry and Azure health are [its own](#azures-own-errors)):

- **Retry.** Each row alias's route retries a 503 or a failed connection, `attempts: 2`, so a
  request is sent at most three times, each retry after a 20 ms backoff. The provider is chosen
  again on each attempt, and an eviction reaches the load balancer through a spawned task, so a
  retry sent at once can still find the row; the backoff lets the eviction land, so the refused
  request itself is carried to Azure. Against a mock row in the spike, with no backoff the request
  whose two 503s evicted the row got its third 503 from the row, and with 20 ms it went to Azure;
  benchmark C-agent showed it live, 18 of 18 ([priority.md][f-priority], "Benchmark C-agent
  (behavior 9)").
- **The retry's buffer.** From v1.8 the gateway holds a model request's body up to 32 MiB for a
  retry, so a vision page or an audio clip is retried and carried to Azure as a short prompt is;
  v1.7.0 held 64 KiB and returned the row's 503 for a larger body. The config leaves
  `frontendPolicies.http.maxBufferSize` unset, since a lower limit would take the overflow from the
  requests with images and audio. The cost is memory: each request in flight can hold its body until
  it is answered ([torii-v1.8.1](findings/gateway.md#torii-v181)). With each row stopped, the first
  request, a body of 77 KB on agent, 319 KB on vision, and 1.2 MB on audio, was answered by Azure on
  its third attempt ([gateway-overflow-v1.8.1](findings/gateway.md#gateway-overflow-v181)).
- **Row health.** A reply is unhealthy on 503 or a failed connection, which has no reply and so no
  `response.code`. Two in a row evict the row for 5 s, and each later eviction lasts 5 s times the
  evictions so far. From v1.8 a client that hangs up before its reply doesn't count; at v1.7.0 two
  in a row evicted a healthy row ([torii-v1.8.1](findings/gateway.md#torii-v181)).
- **Azure health** is the row's with 429 added: Azure throttles a spent deployment with 429, and in
  benchmark C-agent an Azure group that stayed in rotation while it throttled took the alias's
  whole load during each row eviction. agentgateway's default for an `ai` backend of several groups
  would evict it on one 5xx or failed connection, for 3 s.

### Route timeouts

agentgateway v1.8.1 sets no request timeout unless a route's `timeout` policy gives one: its
`requestTimeout` runs from the request's arrival to the reply's headers, and doesn't bound a
streamed reply's body. A streamed reply's headers come as soon as the row takes the request, so
the timeout bounds a reply that isn't streamed, as docinfer's pages aren't
([gateway-dense-page](findings/gateway.md#gateway-dense-page)). Each route is checked against a
request at its row's limits: the last place of a full queue, which at v0.34.0 holds the queue limit
less the cap ([Row refusals, retry, and health](#row-refusals-retry-and-health)). `frontier`'s
first group is Azure, with no row to size one from.

| Route | Timeout | A request at the row's limits |
| --- | --- | --- |
| vision | `requestTimeout: 9m` | The last of 32 waiting pages waits about 143 s at the 13.40 images a minute of 32 streams, then runs up to 198 s, the latency p90 there, about 341 s ([dense-1120-high](findings/vision.md#dense-1120-high)); through the gateway at the full 64 in flight, the slowest page took 440 s ([gateway-priority-vision](findings/gateway.md#gateway-priority-vision)). 9 min covers it, and sits inside docinfer's 600 s header timeout, so the gateway ends a page held past it before the client does |
| audio | none | The last of 144 waiting windows waits about 71 s at 2.04 requests a second, then runs up to 35 s, the latency p90 at 48 streams, about 106 s ([audio-real-30s](findings/audio.md#audio-real-30s)); no timeout cuts it short |
| agent | none | A turn at 12 sessions runs about 67 s, and 12 waiting add about one such round ahead of it ([agent-sessions](findings/agent.md#agent-sessions)); 8 prompts of 65,536 tokens at once took 214 s ([agent-capacity](findings/agent.md#agent-capacity)), so a queue of long sessions has no bound a timeout could be sized to, and none cuts it short |
| embedding, `embedding-tokenize` | none | A request takes milliseconds |
| frontier | none | Azure first, with the agent row behind it, which agent's route doesn't time out either. A long reasoning reply that isn't streamed sends no headers until it is done, so any timeout would cut off the replies that cost the most. A mock reply held for 400 s came through whole ([gateway-frontier](findings/gateway.md#gateway-frontier)) |

Only vision's is set, the one route whose clients send long unstreamed requests at a known bound;
with no timeout, no other route cuts a queued request short.

## Overflow

Each of agent, vision, and audio has a second priority group, its own Azure AI Foundry deployment.
A request goes to the first group with a provider not evicted, so Azure answers only while the row
is out, and the alias returns to its row once the eviction ends ([priority.md][f-priority], "A row
down (behaviors 7, 8)").

| Alias | Deployment | Capacity | Processed | Formats |
| --- | --- | --- | --- | --- |
| agent | `gpt-oss-120b`, DataZoneStandard | 133 | within the data zone | Chat Completions; Messages translated to it |
| vision | `gpt-5-mini` 2025-08-07, GlobalStandard | 41 | globally | Chat Completions; the rewrite breaks Responses and Messages, below |
| audio | `gpt-audio-mini` 2025-12-15, GlobalStandard | 30 | globally | Chat Completions, only with audio in or out |
| embedding | none | | | |

The account's fourth deployment, `gpt-5.2`, overflows for no row: it is the `frontier` alias's first
group, with the agent row behind it ([Frontier](#frontier)).

- **Embedding has no cloud fallback.** A cloud model's vectors are in another space, so nothing
  the row indexed may be searched with them. The route has no Azure group and routes only to the
  row, and the account holds no embedding deployment
  ([Capacity and cloud spend](#capacity-and-cloud-spend)).
- **Never under IL6.** An IL6 deployment keeps only each alias's row group, and a down row answers
  with its failure ([comparison.md][comparison], "IL6"). It has no `frontier`.
- **The overflow switches.** [`overflow.toml`](../compose/torii/overflow.toml) holds one switch
  per alias with an Azure group behind its row; `false` drops that alias's group at the next render.
  `frontier`'s agent row behind it has no switch: it is always on.
- **The rewrite.** Each Azure provider's `ai` transformations drop what its deployment refuses, so a
  client sends the alias the same chat whether the row or Azure answers: `agent-azure` removes
  vLLM's `ignore_eos`; `vision-azure` moves `max_tokens` to `max_completion_tokens`, keeping a
  client's own `max_completion_tokens`, removes `top_p` and `top_k`, and sets `reasoning_effort` to
  `minimal`, so the client's bound stays a bound on text; `audio-azure` keeps only `include_usage`
  in `stream_options`, dropping vLLM's `continuous_usage_stats`. An expression that fails removes
  its field, which `fail("remove")` does on purpose. They sit on the Azure providers, so a row's
  request is never rewritten
  ([gateway-overflow-rewrite](findings/gateway.md#gateway-overflow-rewrite)).
- **The marker.** Every reply from an overflow provider carries `x-gateway-overflow: azure`, set by
  its response header policy; a reply from the alias's own row never does. In v1.7.0's load cells
  every Azure reply carried it, 429s too
  ([gateway-overflow-agent](findings/gateway.md#gateway-overflow-agent) and the two cells after it),
  and so did every overflow reply in v1.8.1's functional check, 400s included
  ([gateway-overflow-v1.8.1](findings/gateway.md#gateway-overflow-v181)). In both, the first request
  after each row's restart was the row's, without it.
- **The side.** On agent and `frontier` every reply also carries `x-gateway-side`, `local` or
  `azure`, and a reply from the alias's second side carries `x-gateway-overflow` naming that side:
  agent's Azure replies `azure`, `frontier`'s agent row replies `local`. vision's and audio's
  replies carry the overflow marker alone. Each Azure provider sets `providerOverride:
  azure`, so the access log's `gen_ai.provider.name` reads `azure` there and `custom` on a row's.

Each Azure provider is a custom, OpenAI-compatible provider at
`<account>.services.ai.azure.com:443` with the path prefix `/openai/v1`, the endpoint each
deployment was verified on. agentgateway's own `azure` provider reaches neither that host nor that
path: its `foundry` resource type builds a Foundry project's path, which the account has none of,
and `openAI` builds `<account>.openai.azure.com`. A host override drops the provider's default
TLS, so `backendTLS: {}` restores it, with SNI and Host from the host. The account's key goes in
the `api-key` header on these providers alone, so no row sees it.

What a workload gives up on overflow ([priority.md][f-priority], "Per alias: the cloud model and
its parity (behavior 12)"; [answer.md][f-answer], "The revalidation (behaviors 4, 5)"):

- **agent:** a tool-calling request that needs `tool_choice: required` or a named function breaks
  on Azure, and a Messages request at low effort gives no reasoning item; a fixed output under
  `ignore_eos` isn't held, since the rewrite drops it.
- **vision:** its content leaves the data zone; the rewrite drops a client's `top_p` and `top_k` and
  replaces its reasoning effort with `minimal`. At its default effort gpt-5-mini spent docinfer's
  whole 2,048-token bound reasoning on a dense page and returned no text; at minimal it transcribed
  the page in 971 tokens, matching the row's 952
  ([gateway-overflow-minimal](findings/gateway.md#gateway-overflow-minimal)). A Messages or
  Responses request, which the row answers, gets 400 on overflow: the rewrite removes the
  `max_tokens` Messages requires, and sets `reasoning_effort`, which Azure's Responses refuses. On a
  mock Azure, v1.7.0 handled both requests the same way
  ([gateway-overflow-v1.8.1](findings/gateway.md#gateway-overflow-v181)).
- **audio:** its content leaves the data zone; it refuses a text-only chat, and the gateway's own
  typed parser refuses audio inside a Responses request on overflow (400, "failed to parse
  Responses request").
- **The gateway's translation:** a Responses reply cut off at its limit reports
  `incomplete_details.reason` `max_tokens`, where the API says `max_output_tokens`; an unknown
  model name succeeds, since the provider sets the deployment as the model.

Each row's [go-ai profile](../go-ai/README.md) declares only the row's refusals, not Azure's.

## Frontier

`frontier` is a frontier model beside the self-hosted ones: `gpt-5.2` 2025-12-11 on the overflow's
Foundry account, GlobalStandard, so its content is processed globally, at capacity 3,000 ([Capacity
and cloud spend](#capacity-and-cloud-spend), "The frontier deployment"). It answers Chat Completions
and Responses natively, streamed or not, and takes a request written for a row with only its base
URL changed ([gateway-frontier](findings/gateway.md#gateway-frontier)), apart from the few fields
[the rewrite](#the-frontier-rewrite) leaves to the deployment to refuse. Every request spends the
Azure credit the overflow depends on, so a key reaches it only by listing it ([Aliases](#aliases)).

It is overflow turned around: Azure answers first, and the agent row behind it answers when Azure
fails ([Azure's own errors](#azures-own-errors)). `agent` and `frontier` are both always active, so
a consumer picks local-first or Azure-first by the alias it calls; the gateway has no setting for
it, and `frontier` has no switch in `overflow.toml`. Its Azure provider is otherwise built as the
overflow's are ([Overflow](#overflow)): the same host, path prefix, TLS, and key. Its replies carry
the side headers ([Overflow](#overflow), "The side"). In the logs its Azure provider and the
overflow's both read provider `azure`; the route, `default/frontier`, and the access log's `side`
and `overflow` tell them apart.

The row behind it is a provider of its own, `frontier-row`, at the agent row's host and port, with
`model: agent`, the name the agent row serves. A request it answers carries its key class's vLLM
priority ([Priority](#priority)) and none of [the frontier rewrite](#the-frontier-rewrite), which
sits on the Azure provider alone, and draws on `frontier`'s buckets ([Request
buckets](#request-buckets)). The client's request is written for a row, so the row takes it as it
is.

### An alias whose first group is Azure

The template declares that an alias has no row of its own: the provider in its first group carries
`providerOverride: azure`, which no row's provider does. The render then appends no port to it, and
lists the provider's `model`, the deployment, as the `root` in `/models`, whichever side answers.
A second group, when it has one, is the row behind it: one provider whose `hostOverride` names
another alias with a row, which the render replaces with that row's rendered host and port, so the
alias-to-host map keeps its one home ([Routes](#routes)). Having no row in the class profiles isn't
enough, so a row dropped from its profile by mistake is still refused by name. The render also
refuses:

- a declared alias that a class profile does have a row for;
- a declared alias with more than two groups, or a group of more than one provider;
- a declared alias whose Azure provider names no `model`, which would leave the deployment to the
  client;
- a row behind it whose `hostOverride` names no alias with a row, or whose `model` isn't that
  alias, the one name the row serves;
- a row behind it that no class profile holds;
- a plain host backend that names a declared alias, which has no row host of its own to give it.

### Only its own deployment

The account's key reaches every deployment on the account, and more than inference, so the route
lets through only what the alias serves:

- **`POST /v1/chat/completions` and `POST /v1/responses`,** and `/v1/models`, which the gateway
  answers. Anything else gets 404, other methods on the same two paths included: on OpenAI's API a
  GET on `chat/completions` lists the account's stored completions.
- **Both are typed formats, and there is no `detect`.** The gateway writes the provider's model over
  the client's on a typed format, whatever the body's `model`, the query, or the content type says.
  On `detect` it wouldn't.
- **`x-ms-oai-image-generation-deployment` is removed.** Azure reads an image deployment's name from
  that header. The account has none today.
- **Messages isn't served.** The gateway could translate it to Responses, but the rewrite works on
  the client's body before the translation, and it drops `max_tokens`, which Messages requires. With
  the path opened, every Messages request got 400. With that one rule removed as well, the request
  reached the deployment's `/responses` as a Responses body.

### The frontier rewrite

The provider's `ai` transformations turn a row's request into one the deployment takes. An
expression that fails drops its field, so an absent field stays absent. No offline test covers these
expressions or the route's [path list](#only-its-own-deployment), so after an edit to either, rerun
the requests in [gateway-frontier](findings/gateway.md#gateway-frontier).

| Field | What happens | Why |
| --- | --- | --- |
| vLLM's own request fields | dropped | The deployment refuses a field it doesn't know, where vLLM ignores one |
| `frequency_penalty`, `logit_bias`, `presence_penalty`, `seed`, `stop` | dropped on Responses, kept on chat | vLLM takes them on both; OpenAI defines them for chat alone |
| `stream_options` | loses `continuous_usage_stats`, keeps the rest | vLLM's own |
| `max_tokens` | on chat, becomes `max_completion_tokens` unless the client set that; dropped on Responses, which bounds with `max_output_tokens` | The deployment refuses `max_tokens`, and Responses has no `max_completion_tokens` |
| `temperature`, `top_p` | dropped when `reasoning_effort` or `reasoning.effort` is set to anything but `none` | The deployment takes sampling only at `none`, its default |
| `service_tier` | dropped | A client can't choose a dearer tier |
| a reasoning item in `input` with text and no encrypted content | dropped | The agent row gives its reasoning as text, which go-ai sends back (`resend_reasoning_text`). The deployment refuses it. Encrypted reasoning, its own form, goes through unchanged |

**vLLM's own fields** are those its `ChatCompletionRequest` and `ResponsesRequest` define and
OpenAI's request types don't: 49, at the rows' v0.35.0 against openai-python v3.66.0. They cover
every such field the bench scenarios and docinfer send. When the vLLM pin in `lib/vllm.env` moves,
regenerate the list with [gateway-frontier](findings/gateway.md#gateway-frontier)'s commands and
update the template: until the template lists a field vLLM adds, the deployment refuses it with a
400 that names it.

**What isn't rewritten.** The deployment refuses `stop` and `logit_bias` on chat, and `logprobs` at
an effort other than `none`. Each is an OpenAI field that changes what the client gets back, so the
client sees the refusal rather than a reply that ignored it. A bound too small for any text also
gets a 400, as `max_tokens` 1 does, where a row answers with one token.

### Azure's own errors

`frontier` falls back to the agent row when Azure fails, and passes on what Azure refuses. The
route has a retry, its Azure provider a health policy, no timeout, and the chat routes' buckets:

- **Azure health.** A reply is unhealthy when no reply comes, or on a 5xx, 429, 401, or 403: Azure
  down, throttling, or refusing the account's key, none of which the next request would escape.
  The first such reply evicts Azure for 5 s, each later eviction lasting 5 s times the evictions so
  far, as a row's do ([Row refusals, retry, and health](#row-refusals-retry-and-health)), so
  `frontier` answers from the agent row while Azure is out.
- **One retry.** On those same replies the route retries once, after 20 ms, the backoff that lets
  the eviction land ([Row refusals, retry, and health](#row-refusals-retry-and-health)), so the
  request that meets Azure's failure is itself answered by the agent row. `codes` is empty and the
  replies are named by `condition`, the same expression as the health policy's. A retry after a lost
  connection could pay Azure for a reply twice.
- **A 400 reaches the client.** A refused parameter or a content filter is about the request, not
  Azure's state: the row would answer what the deployment refused, and the client would never see
  the refusal ([What isn't rewritten](#the-frontier-rewrite)). Neither the retry nor the health
  policy names it.
- **The agent row's own refusals.** The row behind keeps the agent row's health policy: two 503s or
  failed connections in a row evict it. The route's one retry is spent on Azure's failure, so a
  row's 503 after it reaches the client.
- **No timeout** ([Route timeouts](#route-timeouts)).
- **The chat routes' buckets,** 600 a minute for bulk and 1,200 for interactive ([Request
  buckets](#request-buckets)). They stop a client looping on requests, and sit far under the
  deployment's 30,000 a minute. They are no spending cap: a request's cost is in its tokens.

Before the agent row stood behind it, on a mock Azure, six requests in a row at each of 429, 503,
500, and 401 all got the mock's reply, and when Azure couldn't be reached the gateway answered 503,
`connection timed out`, after 11 s ([gateway-frontier](findings/gateway.md#gateway-frontier)).
Live, with the agent row behind it, both routes fell back: `frontier` with Azure unreachable
answered from the agent row, and agent with its row stopped from Azure
([gateway-route-preference](findings/gateway.md#gateway-route-preference)).

**The offline proof of the routes** is `mise run gateway-mocks`
([`scripts/gateway-mocks.sh`](../scripts/gateway-mocks.sh)). It runs the config as the render prints
it on the pinned agentgateway image, against one mock for every row and one for Azure
([`tests/gateway-mocks/`](../tests/gateway-mocks/Dockerfile)), and asserts agent's and `frontier`'s
routes: agent's row first, and Azure after the row's two 503s; `frontier`'s fallback on no reply, a
5xx, 429, 401, or 403, the failing request itself answered by the agent row and Azure evicted for
the next; Azure's 400 passed on unchanged, the row getting nothing; the row's request as `model:
agent` with its key class's priority and none of the rewrite; and each reply's side and overflow
headers. It needs Docker, so it isn't part of the check; run it after an edit to either route's
retry, health, groups, or headers. It checks two of the rewrite's fields, not the rest or the path
list ([The frontier rewrite](#the-frontier-rewrite)).

## Capacity and cloud spend

Cloud spend is governed in Azure, not by the gateway: each deployment's capacity is its rate
ceiling, and Cost Management budgets alert on the month's spend. A change to a deployment or a
budget is made with `az` and recorded here with its commands as run. Except where a date is given,
the commands below ran from the laptop's `az` (2.90.0) on 2026-11-25, with `<account>` the Foundry
account (`AZURE_FOUNDRY_ACCOUNT` in fnox) and `<group>` its resource group.

**The only cap is Azure's spending limit.** The subscription runs on a $50 monthly Visual Studio
credit. Once it is spent, the limit disables every deployment for the rest of the month: `frontier`
stops answering, and agent, vision, and audio lose their overflow. Nothing stops spend before that.
The gateway counts requests, not cost, and both budgets only send alerts. `frontier` and the
overflow draw on the same credit, so the control the gateway does have is which keys list `frontier`
([Aliases](#aliases)).

**Capacity.** A unit of capacity is 1,000 tokens a minute, with a request limit that grows with it;
Azure answers 429 past either, which an overflow provider's health policy turns into an eviction
([Row refusals, retry, and health](#row-refusals-retry-and-health)). Each overflow deployment is
sized to its row's peak, capped by the region's quota. v1.7.0's overflow load cells ran at first
values of 100 for agent, 50 for vision, and 30 for audio; the final capacities, below, follow from
those cells and the rows' peaks.

```sh
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-oss-120b --model-format OpenAI-OSS --model-name gpt-oss-120b \
  --model-version 1 --sku-name DataZoneStandard --sku-capacity 100
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-5-mini --model-format OpenAI --model-name gpt-5-mini \
  --model-version 2025-08-07 --sku-name GlobalStandard --sku-capacity 50
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-audio-mini --model-format OpenAI --model-name gpt-audio-mini \
  --model-version 2025-12-15 --sku-name GlobalStandard --sku-capacity 30
```

Each answered `provisioningState` `Succeeded`, at capacity 100, 50, and 30 (from 50, 10, and 10),
with token limits of 100,000, 50,000, and 30,000 a minute, and request limits of 100 and 50 a
minute for agent and vision and 30 each 10 s for audio. `az cognitiveservices usage list
--location eastus2` read the quotas as 5,000 for `gpt-oss-120b` DataZoneStandard, 3,000 for
`gpt-5-mini` GlobalStandard, and 30 for `gpt-audio-mini` GlobalStandard.

**The budget.** `gateway-overflow`, $50 a month on the Foundry account's resource group, alerts
the subscription's owners and the architect's address at 80% and 100% of actual spend and at 100%
of forecast spend. `az consumption budget create-with-rg` takes no forecast threshold, so the
budget is put through the Consumption API with `az rest`:

```sh
az rest --method put \
  --url "https://management.azure.com/subscriptions/<subscription>/resourceGroups/<group>/providers/Microsoft.Consumption/budgets/gateway-overflow?api-version=2023-11-01" \
  --body @budget.json
```

with `budget.json`:

```json
{"properties": {"category": "Cost", "amount": 50, "timeGrain": "Monthly",
  "timePeriod": {"startDate": "2026-11-01T00:00:00Z", "endDate": "2036-10-31T00:00:00Z"},
  "notifications": {
    "actual-80": {"enabled": true, "operator": "GreaterThanOrEqualTo", "threshold": 80,
      "thresholdType": "Actual", "contactEmails": ["<email>"], "contactRoles": ["Owner"]},
    "actual-100": {"enabled": true, "operator": "GreaterThanOrEqualTo", "threshold": 100,
      "thresholdType": "Actual", "contactEmails": ["<email>"], "contactRoles": ["Owner"]},
    "forecast-100": {"enabled": true, "operator": "GreaterThanOrEqualTo", "threshold": 100,
      "thresholdType": "Forecasted", "contactEmails": ["<email>"], "contactRoles": ["Owner"]}}}}
```

It answered the budget `gateway-overflow`, amount 50, `Monthly`, with the three notifications.

**The final capacities.** Each deployment carries its row's throughput peak in Azure's tokens a
minute: the row's requests a minute at its peak, times a request's tokens on Azure as its overflow
cell read them, the prompt plus the reply's bound, which Azure counts against the minute as it
admits the request. Azure's request limit, one a minute per unit for agent and vision and 1 each
10 s for audio, sits above each row's request rate.

| Alias | Row's peak | Tokens a request on Azure | Tokens a minute | Capacity |
| --- | --- | --- | --- | --- |
| agent | 12.89 turns a minute at 12 sessions, 110.03 output tokens a second of 512-token turns ([agent-noise](findings/agent.md#agent-noise)) | 9,728 prompt on average over a session's four turns, 8,192 to 11,264, plus 512 ([gateway-overflow-agent](findings/gateway.md#gateway-overflow-agent)) | 132,035 | 133 |
| vision | 13.40 pages a minute at 32 streams ([dense-1120-high](findings/vision.md#dense-1120-high)) | about 956 prompt plus 2,048 ([gateway-overflow-vision](findings/gateway.md#gateway-overflow-vision)) | 40,254 | 41 |
| audio | 2.133 windows a second, 128 a minute, at 48 streams ([audio-real-30s](findings/audio.md#audio-real-30s)) | about 368 prompt plus 512 ([gateway-overflow-audio](findings/gateway.md#gateway-overflow-audio)) | 112,600 | 30, the region's quota |
| frontier | none, since no row answers ahead of it ([Frontier](#frontier)); sized below ("The frontier deployment") | | 3,000,000 | 3,000, the subscription's full quota |

The commands, on 2026-11-26 from the same `az`:

```sh
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-oss-120b --model-format OpenAI-OSS --model-name gpt-oss-120b \
  --model-version 1 --sku-name DataZoneStandard --sku-capacity 133
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-5-mini --model-format OpenAI --model-name gpt-5-mini \
  --model-version 2025-08-07 --sku-name GlobalStandard --sku-capacity 41
```

Each answered `provisioningState` `Succeeded`, at capacity 133 and 41, with token limits of
133,000 and 41,000 a minute and request limits of 133 and 41 a minute. Audio's deployment stays at
30, its quota, with no command. No load cell has run at 133 and 41, or on v1.8.1. In v1.7.0's, at
the first values, Azure enforced its limits loosely: vision's ran about 57 pages and 160,000 tokens
a minute at capacity 50 with no 429, and audio's 8 windows a second at capacity 30 for 32 s before
its first 429 ([gateway-overflow-audio](findings/gateway.md#gateway-overflow-audio)); agent's, whose
turns read 8,300 to 9,700 prompt tokens, got its first 429 3.8 s in
([gateway-overflow-agent](findings/gateway.md#gateway-overflow-agent)).

**The embedding deployment, deleted.** The account's `text-embedding-3-small` deployment,
DataZoneStandard at capacity 10, was never routed: no route's Azure group named it, in the
template or in gb10-2's rendered config. It was deleted:

```sh
az cognitiveservices account deployment delete --name <account> --resource-group <group> \
  --deployment-name text-embedding-3-small
```

The command printed nothing and exited 0; `az cognitiveservices account deployment list` then
listed `gpt-oss-120b`, `gpt-5-mini`, and `gpt-audio-mini` alone.

**The frontier deployment.** `gpt-5.2` backs the `frontier` alias ([Frontier](#frontier)). It has no
row whose peak could size it, so it takes the subscription's full gpt-5.2 GlobalStandard quota. The
commands ran on 2026-12-04 from the same `az`. `az cognitiveservices usage list --location eastus2`
first read `OpenAI.GlobalStandard.gpt-5.2` at a limit of 3,000 with 0 used; then:

```sh
az cognitiveservices account deployment create --name <account> --resource-group <group> \
  --deployment-name gpt-5.2 --model-format OpenAI --model-name gpt-5.2 \
  --model-version 2025-12-11 --sku-name GlobalStandard --sku-capacity 3000
```

It answered `provisioningState` `Succeeded`, at capacity 3,000, with a token limit of 3,000,000 a
minute and a request limit of 30,000 a minute. `deployment list` then listed `gpt-oss-120b` at 133,
`gpt-5-mini` at 41, and `gpt-audio-mini` at 30, unchanged, beside it, and the usage list read the
quota at 3,000 of 3,000 used.

**The quota tier.** The subscription sits in Azure's Free quota tier, where gpt-5.2 on
GlobalStandard is the only frontier model with quota; gpt-5.4 and later have none. Its tier policy
read `NoAutoUpgrade`, which keeps it there, so the policy is set to `OnceUpgradeIsAvailable`, the
only route out, under which Azure upgrades the tier once an upgrade is available. The resource is
`Microsoft.CognitiveServices/quotaTiers/default` at subscription scope, read and set with `az rest`
at api-version 2026-11-01, the latest stable one the API listed:

```sh
az rest --method get \
  --url "https://management.azure.com/subscriptions/<subscription>/providers/Microsoft.CognitiveServices/quotaTiers/default?api-version=2026-11-01"
az rest --method patch \
  --url "https://management.azure.com/subscriptions/<subscription>/providers/Microsoft.CognitiveServices/quotaTiers/default?api-version=2026-11-01" \
  --body '{"properties": {"tierUpgradePolicy": "OnceUpgradeIsAvailable"}}'
```

The GET answered `currentTierName` `Free Tier` and `tierUpgradePolicy` `NoAutoUpgrade`. The PATCH
answered 200 with `OnceUpgradeIsAvailable`, but GETs went on reading `NoAutoUpgrade`; the PATCH,
sent again, answered the same, and the GET read `OnceUpgradeIsAvailable` about 14 minutes later,
the tier still `Free Tier`. A read right after the PATCH doesn't show it.

**The frontier budget.** gpt-5.2's output costs $14 per 1M tokens. `gateway-overflow` covers the
whole group and can't tell the frontier model's spend from the overflow's, so `frontier`, $20 a
month on the same group, alerts the same owners and address at 100% of actual spend on gpt-5.2's
three GlobalStandard meters alone; gpt-5-mini's spend, under the same product, stays out. The budget
filters on the `ResourceGuid` dimension, which carries the meter ID: the API stores any dimension
name without checking it, and the group's Cost Management dimensions list no `MeterId`, while a cost
query grouped by `Meter` and `ResourceGuid` paired each meter's name with its ID on
prices.azure.com. The IDs are those of `GPT 5.2 inp Gl 1M Tokens`, `GPT 5.2 opt Gl 1M Tokens`, and
`GPT 5.2 cd inp Gl 1M Tokens`. It was put on 2026-12-04 from the same `az`, as `gateway-overflow`
was:

```sh
az rest --method put \
  --url "https://management.azure.com/subscriptions/<subscription>/resourceGroups/<group>/providers/Microsoft.Consumption/budgets/frontier?api-version=2023-11-01" \
  --body @budget.json
```

with `budget.json`:

```json
{"properties": {"category": "Cost", "amount": 20, "timeGrain": "Monthly",
  "timePeriod": {"startDate": "2026-12-01T00:00:00Z", "endDate": "2036-11-30T00:00:00Z"},
  "filter": {"dimensions": {"name": "ResourceGuid", "operator": "In",
    "values": ["51939794-a203-55a3-9b6e-98876279ec33", "77a42d90-dbe2-5e8c-b378-bbcc7d890ed8",
      "b62afd39-8449-547a-abd6-004e1c5bef23"]}},
  "notifications": {
    "actual-100": {"enabled": true, "operator": "GreaterThanOrEqualTo", "threshold": 100,
      "thresholdType": "Actual", "contactEmails": ["<email>"], "contactRoles": ["Owner"]}}}}
```

It answered the budget `frontier`, amount 20, `Monthly` from 2026-12-01, with the filter and the
one notification. `az rest --method get` on each budget then read `gateway-overflow` at 50 with its
three notifications and no filter, and `frontier` at 20 with its filter and notification, each at
a current spend of 0.

## Secrets and Postgres

The rendered config holds no secret, and neither does any file the render writes.

- **The Foundry key** reaches Torii as a Compose secret, read by `file:` at
  `/run/secrets/azure-foundry-key`. `hosting gateway up` reads it from ai-hosting's `fnox.toml` and
  writes it to `.state/gateway/azure-foundry-key`. Compose outside swarm ignores a secret's uid and
  mode, so the file is 0644, readable by the image's uid 65532, inside the 0700 `.state/gateway/`.
  [Replacing the Foundry key](#replacing-the-foundry-key) includes a restart of Torii.
- **The Foundry account name** reaches Torii through its environment, `${AZURE_FOUNDRY_ACCOUNT}`
  in each Azure provider's `hostOverride`, because `hostOverride` has no file form. `up` reads it
  from fnox and passes it to compose; with it unset, agentgateway refuses the config at start.
- **The password of Torii's UI**, `GATEWAY_UI_PASSWORD`, reaches Torii only as a bcrypt hash. `up`
  reads the password from fnox and writes the user `admin` with the hash to
  `.state/gateway/torii-ui/htpasswd`, unless the file there already takes the password.
  - The hash comes from crypt(3), called through the host's own `perl`. `up` fails on a host whose
    `perl` gives no bcrypt hash.
  - agentgateway v1.8.1 accepts bcrypt and the weaker `apr1`, and refuses the SHA-512 hash that
    `openssl passwd -6` makes.
  - The bcrypt cost is 10. Every request to the UI pays it, about 50 ms each on the laptop.
  - Torii mounts the file's directory, not the file, so a replaced file reaches the container, and
    agentgateway reloads it in place.
- **Grafana's admin password**, `GRAFANA_ADMIN_PASSWORD`, reaches Grafana as a Compose secret, from
  a file `up` writes as it writes the Foundry key's.
  - The image's entrypoint sets the password with `grafana cli` before Grafana listens. Grafana
    therefore never answers to `admin`/`admin` on a new volume, or to an old password on an existing
    one. `GF_SECURITY_ADMIN_PASSWORD` isn't used, since Grafana reads it only when it creates its
    database.
  - A label on the container holds the time the secret file last changed, so `up` recreates Grafana
    for a changed password and not for an unchanged one.
- **The published address**, `GATEWAY_ADDRESS`, is where the consumer port, Torii's UI, and Grafana
  are published. It defaults to `127.0.0.1` in `compose/torii.yml` and `compose/grafana.yml`, so a
  compose run without the render's env file binds the loopback only, never every interface.
- **Postgres** uses a committed development credential, `agentgateway`, in its Dockerfile and the
  config's database URL. It publishes no port, so only the stack reaches it, and it holds request
  metadata, no content. The [development-secrets
  principle](https://github.com/standards-lab/architecture/blob/main/principles/development-secrets.md)
  lets such a published credential stay committed.

### Replacing the Foundry key

Regenerate the account's two keys one at a time, starting with the one Torii doesn't use.
Regenerating a key ends its old value, so Torii moves to the first new key before the second is
regenerated. `<account>` and `<group>` are those of [Capacity and cloud
spend](#capacity-and-cloud-spend).

1. **Find the key in use.** On the laptop, compare the hash of `AZURE_FOUNDRY_KEY` in ai-hosting's
   `fnox.toml` with the hash of each of the account's keys, `key1` and `key2`, so that no key is
   printed. If neither hash matches, stop.
2. **Regenerate the other key, and store it.** In these commands, `key2` is the one not in use:

   ```sh
   az cognitiveservices account keys regenerate -n <account> -g <group> --key-name key2 -o none
   az cognitiveservices account keys list -n <account> -g <group> --query key2 -o tsv | tr -d '\n' |
     fnox -c ./fnox.toml set AZURE_FOUNDRY_KEY
   ```

3. **Apply it on gb10-2.** Commit `fnox.toml`, bring it to gb10-2's clone, and run there:

   ```sh
   hosting gateway up
   docker restart gateway-torii-1
   ```

   `up` writes the new key's file but doesn't restart a running Torii, since nothing in its Compose
   configuration changed. The restart is there because `up` replaces the file instead of rewriting
   it, and a running container's mount stays on the file it started with. Whether Torii would read
   the new key without the restart is untested. Every alias stops until Torii is back.
4. **Check the gateway.** Send `frontier` a request, then stop a row that overflows and check that
   Azure answers its alias.
5. **Regenerate the key that was in use,** `key1` here. Azure can accept its old value for some
   seconds more. Once Azure answers the old value with 401, repeat step 4: only then do its checks
   prove that Torii holds the new key.

## Telemetry

The Collector is the stack's one telemetry ingress, on the compose network only; it publishes no
port. Torii sends it spans and the access log over OTLP gRPC at `otel-collector:4317`, under
`frontendPolicies.tracing` and `frontendPolicies.accessLog.otlp`; v1.8.1 deprecates the
`config.tracing` form, which carries the same settings. The Collector also scrapes Torii's stats
port, and its own metrics with go-web-service's `prometheus/self` receiver at `2e31ca4`. It sends
traces to Tempo, metrics to Mimir, and logs to Loki, and Grafana has a datasource for each. Each
pipeline batches with the `queue_batch` processor at its defaults, which send a batch at 8192 items
or after 200 ms. Those are also the defaults of the `batch` processor, which the Collector
deprecates as of v0.167.0. The Collector is a compose service, so its host isn't a row host and the
render looks up no tailnet address for it.

- **Traces.** agentgateway starts a span for every request that arrives without a trace
  (`randomSampling: "true"`, every request), traces under a sampled `traceparent` that arrives,
  and sends the `traceparent` on to the row. No span holds prompt or completion content:
  agentgateway sends none by default, and the config adds no tracing field. A span may hold the
  caller's address and the endpoint, and an overflow's the Azure account's host. Since the
  Collector takes OTLP only on the compose network, no row's spans reach it; the spike's
  unauthenticated OTLP port on the tailnet is gone ([answer.md][f-answer], "Slice 2 · traces" and
  "For production").
- **The access log** adds four fields to every request's line: `retry_after`, the reply's
  `Retry-After`, the one place a client's 429 or 503 shows it; `overflow`, the reply's overflow
  marker; `side`, the reply's `x-gateway-side` on agent and `frontier`; and `key_name`, the
  admitting key's consumer, absent on a 401. Each line goes to Torii's stdout and, as an OTLP log
  record with the same fields, to Loki, where Grafana's Loki datasource queries it; the record's
  body is the method, path, and status. No line holds prompt or completion content: agentgateway
  logs none by default, and none of the four fields reads the body.
- **The request log.** Every model request sent on to a row or to Azure also writes one row of
  `request_logs` in Postgres, which the UI's Logs and Analytics pages read; a request the gateway
  answers itself, such as `/models`, a 401, or a bucket's 429, writes none. `llm: metadata` stores
  the request's metadata, usage, timing, and cost, and no prompt or completion content.
  `agentgateway.user` is set to the key's consumer, so it fills the indexed column the UI filters
  and groups by. The config sets it because v1.8's default user no longer reads the key's name, and
  the keys carry no owner for it to read instead. A row also holds the caller's address and the
  endpoint.

### The UI and Grafana

Torii's UI and Grafana open in a browser on any tailnet device. The user of each is `admin`.

| Page | URL | Password |
| --- | --- | --- |
| Torii's UI, read-only | `http://gb10-2:3001/ui` | `GATEWAY_UI_PASSWORD` |
| Torii's request log | `http://gb10-2:3001/ui/llm/logs` | `GATEWAY_UI_PASSWORD` |
| Torii's usage and cost | `http://gb10-2:3001/ui/llm/analytics` | `GATEWAY_UI_PASSWORD` |
| Grafana, whose **Explore** page queries the traces, metrics, and logs | `http://gb10-2:3002` | `GRAFANA_ADMIN_PASSWORD` |

Open the request log and the usage page by URL: the UI's sidebar links them, as Logs and Analytics,
only when the config has an `llm` section, and Torii's has none
([watch register](watch.md#agentgateway-ui-links-logs-and-analytics-only-with-an-llm-section)).

The browser itself prompts for the UI's password, which the UI's API requires too. Grafana has its
own sign-in page and no anonymous access. Both are served over plain HTTP, and the tailnet encrypts
the traffic between devices.

#### Reading, setting, and changing the passwords

Both passwords are in ai-hosting's `fnox.toml`. Run these commands in a clone of ai-hosting on a
device whose age identity is among the file's recipients. Where a command names
`GATEWAY_UI_PASSWORD`, name `GRAFANA_ADMIN_PASSWORD` instead for Grafana's.

**Read one:**

```sh
fnox -c ./fnox.toml get GATEWAY_UI_PASSWORD
fnox -c ./fnox.toml get GRAFANA_ADMIN_PASSWORD
```

**Set one** that `fnox.toml` doesn't hold yet, by generating it and then describing it:

```sh
fnox -c ./fnox.toml set GATEWAY_UI_PASSWORD --generate -p age
fnox -c ./fnox.toml set GATEWAY_UI_PASSWORD -d "<what it is, what reads it, how to generate your own>"
```

**Change one:**

1. Generate a new value. The description stays:

   ```sh
   fnox -c ./fnox.toml set GATEWAY_UI_PASSWORD --generate --force -p age
   ```

   To choose the value yourself, leave out `--generate --force` and type it at the prompt.
2. Commit `fnox.toml`, and bring the commit to gb10-2's clone.
3. On gb10-2, run `hosting gateway up`. The new password then works and the old one is
   refused. Torii takes its new password without a restart, so no alias stops. Grafana is recreated,
   and is away for some seconds.

Grafana treats its password in three ways of its own:

- Change it here, not in Grafana. A password set in Grafana lasts only until the container next
  starts.
- A browser already signed in stays signed in after a change. To end its session, sign in with the
  new password and revoke the session under **Profile**, **Sessions**.
- After five wrong passwords in a row, Grafana refuses `admin` for five minutes, even with the right
  password.

## Operating the stack on gb10-2

The `gateway` verbs run on gb10-2, from its clone, `~/ai-hosting`, and refuse a host whose class
isn't `gb10` before touching Docker.

| Command | What it does |
| --- | --- |
| `hosting gateway render` | Renders Torii's config from the template, the class profiles, the key list, and the switches, validating each input first; validates a copy with the pinned image; writes the compose override and env file; and only then renames the copy to `compose/torii/config.yaml` |
| `hosting gateway validate` | Validates the rendered config with the pinned image on no network, changing nothing |
| `hosting gateway up` | Refuses until the render has written the config, the override, and the env file; reads the Foundry key and account and the passwords of Torii's UI and Grafana from fnox, refusing when one is missing; builds and starts the stack, waiting for it, and applies a changed password |
| `hosting gateway down` | Stops the stack and removes its containers and network, keeping its volumes: the request log and the telemetry stores |
| `hosting gateway reset` | Stops the stack and drops its volumes |
| `hosting gateway status` | Prints each container's state and status, and flags Torii or Grafana when it is stranded, with the command that recovers it |
| `hosting gateway smoke` | Refuses until the render has written the config and env file, and until fnox gives the bulk key the config holds, listing every alias; then runs the smoke, one line a step, exiting nonzero when any fails |

**What render derives, and why.** A container on gb10-2 can't resolve a tailnet short name: the
host resolves through systemd-resolved's stub, which a container can't reach, and Docker's
resolver doesn't know the tailnet's names. So the render reads each row host from the rendered
config's routes, their `hostOverride`s and host backends, looks up its tailnet address
(`tailscale ip -4`; gb10-2's own from the host), and writes `.state/gateway/compose.override.yml`,
which gives Torii an `extra_hosts` entry per row host. It also writes `.state/gateway/compose.env`,
setting `GATEWAY_ADDRESS` to gb10-2's tailnet address, where the consumer port, Torii's UI, and
Grafana are published. Deriving the hosts from the config keeps the alias-to-host map in one home,
and the addresses stay in gitignored files, so no tailnet identifier is committed. Every `gateway`
verb runs compose with both files when they are present.

**Reloads.** agentgateway watches its config and reloads routes, keys, buckets, and switches in
place, so a render is all a change to them needs; a reload builds the backends again, which clears
the rows' eviction counts. Fields under the config's `config` section (the database, the admin
address, storage) are read once, at start, so a change there takes `hosting gateway down`, then
`up`.

**The attestation workaround.** `up` runs compose with `BUILDX_NO_DEFAULT_ATTESTATIONS=1`. Compose
drops a service's `provenance: false` when it writes the bake definition for buildx (v5.2.0, on
gb10-2 in the spike), so buildx adds its default provenance attestation, whose manifest records the
build's times. On Docker's containerd image store the image ID is the digest of the index that
lists it, so every `up --build` gave an unchanged Dockerfile a new image ID, and compose recreated
its container on every `up`. The variable turns buildx's default attestation off, and no service
sets `provenance:` ([priority.md][f-priority], "Why Postgres was recreated", under "Slice 2 ·
overflow").

**The login check.** `up` refuses a rendered config that puts no login on Torii's UI, since the UI is
published on the tailnet address. `hosting gateway render` writes a config with the login.

**Status.** `status` checks only Torii and Grafana for a stranded container, since no other service
publishes a port. When either is on no network, recover it with `hosting gateway up`, which returns
it to the stack's network. `docker network connect bridge`, which recovers a row, would publish the
port again but leave the container cut off from the stack's other services.

**The smoke.** After a redeploy, `hosting gateway smoke` checks the stack: `status`, each alias's
`/models` and one minimal request per alias under the bulk key, those requests in the request log,
and the Collector's scrape of Torii's stats port in Mimir
([torii-smoke](findings/gateway.md#torii-smoke), with `frontier`'s request in
[gateway-frontier](findings/gateway.md#gateway-frontier)). `frontier`'s is the one that spends Azure
credit, under $0.0001 each time, and its bound is 16, since the deployment, its first group,
refuses 1. The client tiers ([client-tiers](findings/gateway.md#client-tiers)) rerun only when a
client's base URL or key changes.

## Open gaps

What the gateway leaves open at v1.8.1, each by decision.

### Admission on `/metrics`

Nothing in agentgateway reads a row's `/metrics`, and nothing queues at the gateway: vLLM queues
behind it, up to its queue limit, then refuses with the 503 the gateway acts on. What could fill
it, an authored `extProc` or `extAuthz` service reading each row's gauges, is ruled out by the
[minimal-footprint
principle](https://github.com/standards-lab/architecture/blob/main/principles/minimal-footprint.md):
a service of ai-hosting's own to build, run, and keep current beside the gateway.
The embedding row's running and waiting gauges also read 0 under load, so an admission rule on
them would see an idle row ([agentgateway.md][f-agentgateway], "The paper inventory";
[comparison.md][comparison], "Scoring").

### Bulk concurrency

Priority orders only vLLM's waiting queue: interactive vision beside a saturating bulk key jumped
the queue, then shared the batch with bulk's 20 streams and decoded at their pace, missing 10 s by
0.47 s with priority, against 1.87 s without ([priority.md][f-priority], "Benchmark D: priority on
vision (evidence 6)"). On the live gateway with the vision row's dense pages, an interactive page
beside 60 bulk streams had its first token in 20 s, then took 142 s to its last beside 31 bulk
pages, with no preemption
([gateway-priority-vision](findings/gateway.md#gateway-priority-vision)). Holding interactive
latency under bulk load needs a cap on bulk's concurrency. v1.8.1's only in-flight cap,
`maxConcurrentRequests`, counts every request on a port, whatever its key, so the bulk consumer
bounds its own concurrency ([watch register](watch.md#agentgateway-concurrency-cap-per-key)).
Bunrei, the bulk key's consumer, keeps at most 4 vision, 32 transcription, 4 extraction, and 4
embeddings requests in flight per replica, set by its configuration's `bounds` block.

## Other limits of v1.8.1

### Eviction and overflow under load

- **Under saturation, eviction sends nearly the whole load to Azure, and its growth has no cap.**
  Every request in an eviction's window goes to Azure: in benchmark C-agent, 2,944 requests reached
  Azure in 60 s while the row answered 89. Each eviction lasts 5 s times the evictions so far, with
  no cap until the row gives a healthy reply or a config reload builds the backends again, so after
  a long outage or overload a row can stay out for minutes after it is back; `hosting gateway down`,
  then `up`, returns it at once ([watch
  register](watch.md#agentgateway-eviction-growth-without-a-cap)).
- **With both groups evicted,** the load balancer still picks an evicted provider rather than
  none, so a request can reach a row that is still out. On v1.7.0, when Azure's 429s evicted its
  group while the agent row was stopped, the next 72 requests went to the row, each a 503 within 2 s
  ([gateway-overflow-agent](findings/gateway.md#gateway-overflow-agent)). v1.8.1 does the same on
  mock backends ([torii-v1.8.1](findings/gateway.md#torii-v181)).
- **A powered-down host is slow to overflow.** In the spike, with a Strix Halo host powered down,
  each attempt waited out a connect timeout of about 11 s ([priority.md][f-priority], "A row down
  (behaviors 7, 8)"), so the request whose two failed attempts evict the row reaches Azure only
  after both.
- **The queue limit counts every key alike.** vLLM's `--max-num-queued-reqs` doesn't know a key,
  so a bulk flood also refuses interactive requests, which then overflow.
- **A streamed request's refusal doesn't reach the gateway.** vLLM can refuse a streamed request
  inside its stream: the reply's headers read 200, and its one event is the 503 error. The gateway
  sees a 200, so it neither retries, evicts, nor overflows; the client reads the error from the
  stream ([The queue limit counts running
  requests](findings/gateway.md#the-queue-limit-counts-running-requests)).

## Decisions

What the design settled, beyond what the sections above give:

- **Route `ai` over the `llm` section,** since `llm` would need one port per alias
  ([Route `ai`, not the `llm` section](#route-ai-not-the-llm-section)).
- **`/models` carries `root`** from the class profile, so a client sees the served model through
  the gateway.
- **Issued keys live in each consumer's own `fnox.toml`,** and ai-hosting commits only their SHA-256
  hashes. ai-hosting is public, so the consumer names in the key list are public. Rejected: holding
  the hashes in ai-hosting's `fnox.toml`.
- **Each key lists the aliases it may use, for every alias** ([Aliases](#aliases)). Rejected: a
  switch for `frontier` alone.
- **A consumer picks local-first or Azure-first by the alias it calls,** `agent` or `frontier`, both
  always active ([Frontier](#frontier)). Rejected: a gateway-side setting for the preference.
- **Postgres uses a committed development credential:** it publishes no port and holds metadata,
  no content.
- **Torii's UI and Grafana are on the tailnet, each behind its own password** for the user `admin`,
  held in ai-hosting's `fnox.toml`. Rejected: publishing them on the loopback, reached through an SSH
  tunnel; an open UI on the tailnet; Tailscale identity, which needs Tailscale Serve and ties access
  to the tailnet; and anonymous access to Grafana, whose Viewer role can't use Explore.
- **No off-LAN path.** The gateway serves tailnet peers on their direct path: no peer relay, no
  client timeouts sized for a relayed path.
- **Embedding has no cloud fallback** ([Overflow](#overflow)); its unrouted Azure deployment is
  deleted.
- **Cloud spend is governed in Azure, not by the gateway:** each deployment's capacity is the rate
  ceiling, Cost Management budgets alert on spend, and the subscription's spending limit is the only
  cap, so no key has a token budget. Rejected: the per-key token budgets the gateway first charged,
  among them the bulk class's 1,000,000-token Block; per-key USD budgets (more to maintain, and a
  spent Block key is refused on the self-hosted rows too); and counting tokens per backend, which
  needs a rate-limit service ([Capacity and cloud spend](#capacity-and-cloud-spend)).
- **Tracing samples every request,** as the spike did.

[f-agentgateway]: https://github.com/JaimeStill/spike-model-gateway/blob/2f2e8c1/docs/findings/agentgateway.md
[f-routing]: https://github.com/JaimeStill/spike-model-gateway/blob/2f2e8c1/docs/findings/routing.md
[f-priority]: https://github.com/JaimeStill/spike-model-gateway/blob/2f2e8c1/docs/findings/priority.md
[f-answer]: https://github.com/JaimeStill/spike-model-gateway/blob/2f2e8c1/docs/findings/answer.md
[comparison]: https://github.com/JaimeStill/spike-model-gateway/blob/2f2e8c1/docs/comparison.md
