# Gateway findings

The measurements behind the gateway's per-key settings, its overflow to Azure AI Foundry, and its
route timeouts, each taken through the gateway on gb10-2 with the keys it issues. Each section is
one cell: its command, its time in UTC, its figures, and the tool versions it ran on.
[The gateway document](../gateway.md) holds the settings' reasoning and cites the cells by their
section; the settings live in the [config template](../../gateway/config.template.yaml).

The cells ran on the gateway's first deployment, a compose stack on gb10-2 named Torii, removed on
2026-12-16. They keep its name, its address, `http://gb10-2:3000`, and its commands, which this
repository no longer holds.

Two keys ran the cells: ai-hosting's own, consumer `ai-hosting` in the bulk class, from
ai-hosting's `fnox.toml`, and go-ai's, consumer `go-ai` in the interactive class, from go-ai's
`fnox.toml`, which [the gateway document](../gateway.md#keys) names. No key is printed here. Each
key was read once with `fnox get AI_GATEWAY_TOKEN`, in its repository, into a file of mode 0600 in
a scratch directory, `bulk.key` and `interactive.key`, which the commands read.
[gateway-key-aliases](#gateway-key-aliases) and [gateway-frontier](#gateway-frontier) each also used
a throwaway key of its own.

## Tools

| Tool | Version |
| --- | --- |
| agentgateway | `cr.agentgateway.dev/agentgateway`, the stack's pin: v1.8.1 in [torii-v1.8.1](#torii-v181), [vllm-v0.35.0](#vllm-v0350), [gateway-key-aliases](#gateway-key-aliases), [gateway-frontier](#gateway-frontier), [gateway-overflow-v1.8.1](#gateway-overflow-v181), and [gateway-route-preference](#gateway-route-preference), v1.7.0 in every other cell |
| vLLM | each row as its class profile renders it: v0.35.0 in [vllm-v0.35.0](#vllm-v0350) and [gateway-route-preference](#gateway-route-preference), v0.34.0 in every other cell |
| GuideLLM | 0.9.0 in [vllm-v0.35.0](#vllm-v0350), in a container on another host ([bench/README.md](../../bench/README.md#from-another-host)); 0.8.1 in every other cell, in the bench environment ([bench/README.md](../../bench/README.md)) |
| curl | 8.23.0, the laptop's |
| jq | 1.8.2, the laptop's |

The client is the laptop. Before 2026-12-07 it was on the LAN, `tailscale ping gb10-2` direct. In
[gateway-overflow-v1.8.1](#gateway-overflow-v181) it was on another network, the ping answering
only through a DERP relay. The live parts of [torii-v1.8.1](#torii-v181),
[gateway-key-aliases](#gateway-key-aliases), and [gateway-frontier](#gateway-frontier) probably ran
over the relay too: the laptop's NetworkManager log has it joining that network at 16:20:56Z, before
the first of them. No ping was recorded with those cells, so their path is inferred, not measured.
[gateway-route-preference](#gateway-route-preference) ran over the relay, its ping recorded. In
[vllm-v0.35.0](#vllm-v0350) the short levels ran from a container on framework-2 or framework,
each ping to the row's host direct.

## gateway-buckets

Each key's request bucket on the chat routes, 600 a minute for bulk and 1,200 for any other key,
from 2026-11-26T11:27:33Z. `GET /<alias>/v1/models` draws on the route's bucket like any request,
and the gateway answers it itself, so the cell spends no row's time. Each run sent its requests 32
at a time with `xargs -P 32`, within the same second:

```sh
seq 610 | xargs -P 32 -I{} curl -s -o /dev/null -w '%{http_code}\n' \
  -H "Authorization: Bearer $(<bulk.key)" http://gb10-2:3000/vision/v1/models | sort | uniq -c
```

after 3 single requests with the same key, then 1,210 with `interactive.key` on the same route,
then 610 with `bulk.key` on `agent`:

| Key, class | Route | Sent | 200 | 429 |
| --- | --- | --- | --- | --- |
| `ai-hosting`, bulk | vision | 3 + 610 | 600 | 13 |
| `go-ai`, interactive | vision | 1,210 | 1,200 | 10 |
| `ai-hosting`, bulk | agent | 610 | 600 | 10 |

- **Each bucket binds at its size.** Bulk got 429 past its 600th request on a route and the
  interactive key past its 1,200th. The first reply read `x-ratelimit-limit: 600`,
  `x-ratelimit-remaining: 597` and `x-ratelimit-reset: 59`; the 429 on `agent` read
  `retry-after: 39` and `x-ratelimit-remaining: 0`.
- **Each key and each route draws on its own bucket.** The bulk key, spent on vision, had its full
  600 on agent, and go-ai's key got 200 on agent while bulk's agent bucket was spent.

## gateway-priority-vision

Bulk's priority on the vision row, from a restart of `vllm-vision` at 2026-11-26T11:45:23Z (KV
cache 273,330 tokens at the row's settings: cap 32, queue limit 64, fraction 0.55): 60 streams of
[`bench/vision-dense.yaml`](../../bench/vision-dense.yaml)'s pages under the bulk key through the
gateway, 600 s, and 120 s in, at 11:48:23Z, four single dense pages sent at once from the rows the
cell doesn't reach, a streamed and an unstreamed one under each key, each with docinfer's request
(`max_tokens` 2,048, `temperature` 1.0, `top_p` 0.95, `top_k` 64). The row's running and waiting
gauges and its preemption counter were read every 2 s.

```sh
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-2 \
  --alias vision --scenario bench/vision-dense.yaml --cell gateway-priority-vision \
  --gateway gb10-2 60:240
```

The bulk load, `levels.jq` with `--arg purpose vision`:

| Streams | Start, UTC | ok/err/inc | Second-half req/s | Images a minute | TTFT median ms | ITL median ms | Latency median s | Latency p90 s | Latency max s | Output tok/s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 60 | 2026-11-26T11:46:29Z | 111/0/60 | 0.217 | 13.00 | 138,804 | 141.25 | 265.24 | 323.29 | 440.03 | 177.67 |

The probes, timed from their send to their first token (the stream's first data line) and to their
reply's end, the streamed ones to the whole second:

| Probe | Key, class | Streamed | First token s | Reply s | Completion tokens |
| --- | --- | --- | --- | --- | --- |
| int-st | `go-ai`, interactive | yes | 20 | 142 | |
| int-ns | `go-ai`, interactive | no | | 149.7 | 887 |
| bulk-st | `ai-hosting`, bulk | yes | 137 | 332 | |
| bulk-ns | `ai-hosting`, bulk | no | | 281.9 | 959 |

The probes ran outside the cell runner, from a script that started the cell above in the
background, read the row's gauges, and sent the four probes 120 s in, as run, its scratch
directory dropped from the paths and its progress lines and cleanup left out:

```sh
sample.sh gb10-2:8001 run/samples & samp=$!
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-2 --alias vision \
  --scenario bench/vision-dense.yaml --cell gateway-priority-vision --gateway gb10-2 60:240 >run/cell.log 2>&1 & cell=$!
sleep 120
probe.sh interactive.key vision int-st.json int-st run &
probe.sh bulk.key vision bulk-st.json bulk-st run &
probe.sh interactive.key vision int-ns.json int-ns run &
probe.sh bulk.key vision bulk-ns.json bulk-ns run &
wait $cell
```

`probe.sh`, as run, times one request through the gateway, the key read from its file:

```sh
key=$1 alias=$2 body=$3 name=$4 out=$5
start=$(date +%s.%N)
if jq -e '.stream == true' "$body" >/dev/null; then
  printf 'Authorization: Bearer %s\n' "$(<"$key")" | curl -sN -H @- -H 'content-type: application/json' \
    --data-binary @"$body" -D "$out/$name.headers" "http://gb10-2:3000/$alias/v1/chat/completions" |
    while IFS= read -r line; do [[ $line == data:* ]] || continue; [[ -e $out/$name.first ]] || date +%s.%N >"$out/$name.first"; printf '%s\n' "$line"; done >"$out/$name.body"
  end=$(date +%s.%N)
  first=$(cat "$out/$name.first" 2>/dev/null || echo "$end")
  echo "$name start=$(date -ud @${start%.*} +%T) first_token_s=$(awk -v a="$first" -v b="$start" 'BEGIN{printf "%.2f", a-b}') total_s=$(awk -v a="$end" -v b="$start" 'BEGIN{printf "%.2f", a-b}') code=$(head -1 "$out/$name.headers" | cut -d' ' -f2) overflow=$(grep -i x-gateway-overflow "$out/$name.headers" | tr -d '\r' | cut -d' ' -f2)" >>"$out/summary"
else
  w=$(printf 'Authorization: Bearer %s\n' "$(<"$key")" | curl -s -H @- -H 'content-type: application/json' \
    --data-binary @"$body" -D "$out/$name.headers" -o "$out/$name.body" -w '%{http_code} %{time_starttransfer} %{time_total}' \
    "http://gb10-2:3000/$alias/v1/chat/completions")
  read -r code ttfb total <<<"$w"
  echo "$name start=$(date -ud @${start%.*} +%T) code=$code headers_s=$ttfb total_s=$total completion_tokens=$(jq -r '.usage.completion_tokens // "-"' "$out/$name.body" 2>/dev/null) overflow=$(grep -i x-gateway-overflow "$out/$name.headers" | tr -d '\r' | cut -d' ' -f2)" >>"$out/summary"
fi
```

and `sample.sh`, as run, reads the row's gauges every 2 s:

```sh
while :; do
  m=$(curl -s --max-time 2 "http://$1/metrics")
  printf '%s %s\n' "$(date -u +%T)" "$(awk '/^vllm:num_requests_running|^vllm:num_requests_waiting\{|^vllm:num_preemptions_total/{split($1,a,"{"); s[a[1]]+=$NF} END{printf "running=%d waiting=%d preempt=%d", s["vllm:num_requests_running"], s["vllm:num_requests_waiting"], s["vllm:num_preemptions_total"]}' <<<"$m")" >>"$2"
  sleep 2
done
```

The streamed probes' summary lines came out without their times, so their first tokens are read from
their `.first` files, less the send, and their replies from the gateway's request log, whose
`duration_ms` also gives the unstreamed probes' 149.7 and 281.9 s. Each probe's body is docinfer's
request on one dense page of the bench's inputs, rows 430 to 433 of `dense-pages.jsonl`
([bench/README.md](../../bench/README.md)). The command that built them wasn't kept; this one,
reconstructed, builds the same JSON, checked field by field against the bodies as sent:

```sh
body() { # body <row> <stream>: docinfer's request on dense page <row>
  sed -n "$(($1 + 1))p" .state/bench/docinfer/dense-pages.jsonl | jq -c --argjson stream "$2" \
    --rawfile img <(base64 -w0 .state/bench/docinfer/dense-pages/$(printf %05d "$1").png) \
    '{model: "vision", max_tokens: 2048, temperature: 1.0, top_p: 0.95, top_k: 64, stream: $stream,
      messages: [{role: "user", content: [{type: "text", text: .prompt},
        {type: "image_url", image_url: {url: ("data:image/png;base64," + $img)}}]}]}'
}
body 430 false >int-ns.json; body 431 false >bulk-ns.json
body 432 true >int-st.json; body 433 true >bulk-st.json
```

The row ran at most 32 requests and held at most 32 waiting, with 0 preemptions over the cell.

- **Interactive waits behind no bulk request.** The interactive page's first token came 20 s after
  it was sent, the bulk page's sent at the same moment 137 s after, as long as the bulk load's own
  TTFT median of 139 s: bulk waited behind the 28 or so bulk requests ahead of it, interactive
  behind none.
- **Priority orders the queue; it doesn't preempt.** The interactive pages started only as running
  bulk requests finished: the row never ran more than 32 and its preemption counter stayed 0. Once
  running, a page decodes at the batch's pace, so the interactive page took 142 s to its last
  token beside 31 bulk ones, against its 20 s to the first.
- **Through the gateway the row holds its rate**: 13.00 images a minute, against 13.40 alone at 32
  streams and 13.00 in the layout ([vision.md#dense-1120-high](vision.md#dense-1120-high),
  [vision.md#layout](vision.md#layout)).

### The queue limit counts running requests

A first attempt, at 11:40:45Z, ran 94 streams, sized for 32 running and 62 waiting. vLLM v0.34.0's
`--max-num-queued-reqs` caps the row's unfinished requests, running and waiting together
(`check_admission` in `vllm/v1/engine/async_llm.py`), so the vision row holds 64 in flight, 32
waiting at most, not 64. The row refused the excess with 503: 5 refusals reached the gateway as 503
and evicted the row, and the 161 requests GuideLLM sent in the evictions' windows went to Azure,
which refused each with 400 for docinfer's fields (`max_tokens`, `top_p`, `top_k`; see
[gateway-overflow-shapes](#gateway-overflow-shapes)). The other refusals came inside a streamed
reply: its headers read 200, and its one event was the 503 error, so the gateway neither retried nor
counted them. The attempt was stopped by hand at about 11:44Z, and the cell above ran from a restart
with 60 streams, within the 64.

## gateway-dense-page

The unstreamed bulk page of [gateway-priority-vision](#gateway-priority-vision), sent behind about
28 waiting pages, completed through the gateway in 281.9 s, its 959 completion tokens with it,
under the vision route's `requestTimeout` of 9 min. Its headers came with its reply, 281.9 s after
it was sent, where each streamed probe's headers came at once. The bulk load's slowest page took
440 s, at the row's full 64 in flight.

## gateway-priority-agent

Bulk's priority on the agent row, from a restart of `vllm-agent` at 2026-11-26T11:52:04Z: 20
sessions of [`bench/agent-sessions.yaml`](../../bench/agent-sessions.yaml) under the bulk key
through the gateway, 240 s, filling the row's 12 and leaving 8 waiting, within its 24 in flight.
75 s in, at 11:54:25Z, one streamed chat under each key at once, `max_tokens` 256, and another pair
60 s later.

```sh
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-1 \
  --alias agent --scenario bench/agent-sessions.yaml --cell gateway-priority-agent \
  --gateway gb10-2 --seconds 240 20
```

| Sessions | Start, UTC | ok/err/inc | TTFT median ms | ITL median ms | Latency median s | Latency p90 s | Output tok/s |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 20 | 2026-11-26T11:53:18Z | 47/0/20 | 33,204 | 91.68 | 83.34 | 126.89 | 100.27 |

| Probe | Sent, UTC | Key, class | First token s | Reply s |
| --- | --- | --- | --- | --- |
| int-st | 11:54:25 | `go-ai`, interactive | 2.53 | 28.95 |
| bulk-st | 11:54:25 | `ai-hosting`, bulk | 16.55 | 34.70 |
| int2-st | 11:55:25 | `go-ai`, interactive | 0.50 | 12.16 |
| bulk2-st | 11:55:25 | `ai-hosting`, bulk | 21.90 | 40.89 |

The probes ran outside the cell runner, with the same script and `probe.sh` as
[gateway-priority-vision](#gateway-priority-vision)'s, as run, with the same paths and lines left
out:

```sh
sample.sh gb10-1:8000 run/samples & samp=$!
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-1 --alias agent \
  --scenario bench/agent-sessions.yaml --cell gateway-priority-agent --gateway gb10-2 --seconds 240 20 >run/cell.log 2>&1 & cell=$!
sleep 75
probe.sh interactive.key agent int-st.json int-st run &
probe.sh bulk.key agent bulk-st.json bulk-st run &
sleep 60
probe.sh interactive.key agent int-st.json int2-st run &
probe.sh bulk.key agent bulk-st.json bulk2-st run &
wait $cell
```

with `int-st.json` and `bulk-st.json` each:

```json
{"model":"agent","stream":true,"stream_options":{"include_usage":true},"max_tokens":256,"messages":[{"role":"user","content":"Write a short paragraph about lighthouses and their keepers."}]}
```

The row ran at most 12 and held at most 18 waiting, with 0 preemptions.

- **Interactive goes first here too**: its first token in 0.5 and 2.5 s, bulk's in 16.6 and 21.9 s
  beside it, and the bulk load's TTFT median 33.2 s. As on vision, no running turn was preempted.
- A run before it, from 11:47:44Z, sent one pair whose probe timed only the whole reply, 26.9 s
  interactive against 28.8 s bulk; it is not counted.

## gateway-overflow-shapes

What Azure's deployments refuse of the bench's and docinfer's requests, read directly from each
deployment on 2026-11-26 before the overflow cells, each a 400:

| Deployment | Refuses | From |
| --- | --- | --- |
| `gpt-oss-120b` | `ignore_eos` | GuideLLM, on a scenario with fixed output tokens |
| `gpt-5-mini` | `max_tokens`, `top_p`, `top_k` | docinfer's request, and `vision-dense.yaml` |
| `gpt-audio-mini` | `stream_options.continuous_usage_stats` | GuideLLM, on every streamed request |

So the overflow cells run scenarios of their own,
[`agent-overflow.yaml`](../../bench/agent-overflow.yaml),
[`vision-overflow.yaml`](../../bench/vision-overflow.yaml) and
[`audio-overflow.yaml`](../../bench/audio-overflow.yaml): each alias's load target and inputs,
unstreamed, without the refused fields, with vision's reply bound as `max_completion_tokens`.
docinfer's vision request, sent unchanged, got 400 on overflow until the gateway rewrote each
request for its deployment ([gateway-overflow-rewrite](#gateway-overflow-rewrite)).

## The overflow stop point

Each overflow cell's load runs until Azure's first 429 or its 300th Azure request, whichever comes
first. GuideLLM can't stop on a reply's status, and its request count takes the stopped row's 503s
with Azure's requests, so each overflow scenario bounds the run by GuideLLM's own count, 300
requests, and by 90 s. The stop point is read from the gateway's request log afterwards, and each
cell's headline figures cover the window from its first request to that point; GuideLLM's figures
for the whole run follow as context.

The stop point is the arrival of Azure's first 429 reply, when a runner could have stopped, or the
send of the 301st Azure request, or else the run's last reply. In the window, an Azure request
counts as sent if it started before the stop point, and as answered if its 200 or 429 came by
then; the throughput is the answered 200s, and their prompt and completion tokens, over the
window's length. A request still in flight at the stop point, or sent after it, is past the stop
point. The request log is gb10-2's `request_logs` table, read on 2026-11-26 after the cells with
each cell's bounds (`from` and `to` in UTC: agent 11:58:00 to 11:58:20, vision 12:00:00 to
12:01:40, audio 12:03:00 to 12:03:40):

```sh
ssh gb10-2 "docker exec -i gateway-postgres-1 psql -U agentgateway -d agentgateway -P pager=off \
  -v from='2026-11-26 11:58:00+00' -v to='2026-11-26 11:58:20+00'" <window.sql
```

where `window.sql` read:

```sql
WITH cell AS (
  SELECT * FROM request_logs
  WHERE agentgateway_user = 'ai-hosting' AND started_at >= :'from' AND started_at < :'to'
), azure AS (
  SELECT * FROM cell WHERE gen_ai_provider_name = 'azure'
), stop AS (
  SELECT (SELECT min(started_at) FROM cell) AS t0,
         least((SELECT min(completed_at) FROM azure WHERE http_status = 429),
               (SELECT started_at FROM azure ORDER BY started_at OFFSET 300 LIMIT 1),
               (SELECT max(completed_at) FROM cell)) AS t1
)
SELECT to_char(t0 AT TIME ZONE 'UTC', 'HH24:MI:SS.MS') AS start,
       to_char(t1 AT TIME ZONE 'UTC', 'HH24:MI:SS.MS') AS stop,
       round(extract(epoch FROM t1 - t0), 2) AS window_s,
       count(*) FILTER (WHERE a.started_at < t1) AS azure_sent,
       count(*) FILTER (WHERE a.started_at < t1 AND a.attributes_json->>'overflow' = 'azure') AS marked,
       count(*) FILTER (WHERE a.http_status = 200 AND a.completed_at <= t1) AS ok,
       count(*) FILTER (WHERE a.http_status = 429 AND a.completed_at <= t1) AS r429,
       round(count(*) FILTER (WHERE a.http_status = 200 AND a.completed_at <= t1)
             / extract(epoch FROM t1 - t0), 3) AS req_s,
       round(sum(a.input_tokens + a.output_tokens) FILTER (WHERE a.http_status = 200 AND a.completed_at <= t1)
             / extract(epoch FROM t1 - t0), 1) AS tok_s,
       round(sum(a.output_tokens) FILTER (WHERE a.http_status = 200 AND a.completed_at <= t1)
             / extract(epoch FROM t1 - t0), 1) AS out_tok_s,
       (SELECT count(*) FROM cell c WHERE c.gen_ai_provider_name <> 'azure' AND c.started_at < t1) AS row_503
FROM azure a, stop GROUP BY t0, t1;

WITH cell AS (
  SELECT * FROM request_logs
  WHERE agentgateway_user = 'ai-hosting' AND started_at >= :'from' AND started_at < :'to'
), azure AS (
  SELECT * FROM cell WHERE gen_ai_provider_name = 'azure'
), stop AS (
  SELECT least((SELECT min(completed_at) FROM azure WHERE http_status = 429),
               (SELECT started_at FROM azure ORDER BY started_at OFFSET 300 LIMIT 1),
               (SELECT max(completed_at) FROM cell)) AS t1
)
SELECT CASE WHEN c.started_at < t1 THEN 'in flight at the stop' ELSE 'sent after the stop' END AS past_stop,
       c.gen_ai_provider_name AS provider, c.http_status AS status, count(*),
       to_char(max(c.completed_at) AT TIME ZONE 'UTC', 'HH24:MI:SS.MS') AS last_reply
FROM cell c, stop WHERE c.completed_at > t1
GROUP BY 1, 2, 3 ORDER BY 1, 2, 3;
```

The marker count reads the request log's `overflow` attribute, the access log's field. The access
log on agentgateway's stdout gave the same counts of each status and of the marker over each
cell's bounds.

## gateway-overflow-agent

The agent alias at its target of 4 sessions with the row stopped, `docker stop vllm-agent` on
gb10-1 at 11:57:59Z, after a render that reset the gateway's eviction counts:

```sh
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-1 \
  --alias agent --scenario bench/agent-overflow.yaml --cell gateway-overflow-agent \
  --gateway gb10-2 --row-down 4
```

To [the stop point](#the-overflow-stop-point), Azure's first 429, from the request log:

| Window, UTC | Window s | Azure requests | Marker | Azure 200 | Azure 429 | Azure req/s | Azure tok/s | Azure output tok/s | Row 503s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 11:58:06.850 to 11:58:10.674 | 3.82 | 11 | 11 | 7 | 1 | 1.830 | 16,117.2 | 546.0 | 0 |

The whole run, GuideLLM's figures:

| Sessions | Start, UTC | ok/err/inc | req/s | Latency median s | Latency p90 s | Output tok/s | Duration s |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | 2026-11-26T11:58:06Z | 9/75/0 | 1.570 | 2.05 | 2.30 | 543.03 | 6 |

- **Every Azure reply carried the marker,** in the window and past it: the access log read
  `overflow="azure"` on each of the 12 replies from `agent-azure`, 9 of them 200 and 3 of them 429.
- **Azure's first 429 came 3.8 s in,** after 7 turns had finished: each turn read about 8,300 to
  9,700 prompt tokens, so the 100,000 tokens a minute of capacity 100 ran out in seconds. Azure
  ran a turn in 1.4 to 2.4 s, against the row's 26 s at 4 sessions
  ([agent.md#agent-sessions](agent.md#agent-sessions)).
- **The run went 1.9 s past the stop point.** In flight at it were 2 turns that answered 200 by
  11:58:12.521 and a 429 sent at 11:58:10.617; one more request reached Azure after it, a 429.
  The 429s evicted the Azure group, both groups were then out, and the gateway sent the next 72
  requests to the stopped row, each a 503, all within 1.9 s, to 11:58:12.577. GuideLLM counts a
  failed session's cancelled turns, so its 300 came at 6 s, with 84 requests at the gateway; its
  req/s and output tok/s cover those 503s, where the window's cover Azure alone.
- **Back to the row:** `docker start vllm-agent` at 11:58:14Z, healthy at 11:59:16Z, and the
  first request after it, at 11:59:17Z, was the row's, with no marker.

## gateway-overflow-vision

The vision alias at its cap of 32 with the row stopped, `docker stop vllm-vision` at 11:59:59Z,
after a render:

```sh
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host gb10-2 \
  --alias vision --scenario bench/vision-overflow.yaml --cell gateway-overflow-vision \
  --gateway gb10-2 --row-down 32:300
```

To [the stop point](#the-overflow-stop-point), from the request log. No 429 came and Azure had 118
requests, so the stop point is the run's last reply, at its 90 s:

| Window, UTC | Window s | Azure requests | Marker | Azure 200 | Azure 429 | Azure req/s | Images a minute | Azure tok/s | Azure output tok/s | Row 503s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 12:00:05.339 to 12:01:35.415 | 90.08 | 118 | 86 | 86 | 0 | 0.955 | 57.28 | 2,723.7 | 1,810.9 | 12 |

The whole run, GuideLLM's figures:

| Streams | Start, UTC | ok/err/inc | req/s | Images a minute | Latency median s | Latency p90 s | Output tok/s | Duration s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 32 | 2026-11-26T12:00:05Z | 86/12/32 | 0.956 | 57.33 | 28.26 | 37.85 | 1,812.39 | 90 |

- **The run is the window:** nothing ran past the stop point. The 32 pages without a marker are
  those in flight at 90 s, which GuideLLM cancelled at its duration, so no reply came for them.
- **Every Azure reply carried the marker**, 86 of 86, and no 429 came, though the 86 pages, about
  956 prompt and 1,897 completion tokens each, reasoning among them, ran past capacity 50's 50
  requests and 50,000 tokens a minute.
- **The 12 errors are the stopped row's.** A page's body is over 64 KiB, so the gateway doesn't
  retry it: 7 pages of the first burst reached the row before its eviction landed, and each time an
  eviction ended, at 10.7, 22.3, 37.8, 60.1 and 85.4 s, one page went to the row again and got 503,
  each eviction 5 s longer than the last.
- **Azure runs a page far faster than the row:** 57.3 images a minute at 32 streams against the
  row's 13.40.
- **Back to the row:** `docker start` at 12:01:37Z, healthy at 12:02:27Z, the first request after
  it the row's.

## gateway-overflow-audio

The audio alias at its cap of 48 with the row stopped, `docker stop vllm-audio` on `framework` at
12:02:58Z, after a render:

```sh
AI_GATEWAY_TOKEN=$(<bulk.key) MISE_ENV=bench mise exec -- bench/cell.sh --host framework \
  --alias audio --scenario bench/audio-overflow.yaml --cell gateway-overflow-audio \
  --gateway gb10-2 --row-down 48:300
```

To [the stop point](#the-overflow-stop-point), Azure's first 429, from the request log:

| Window, UTC | Window s | Azure requests | Marker | Azure 200 | Azure 429 | Azure req/s | Azure tok/s | Azure output tok/s | Row 503s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 12:03:04.235 to 12:03:36.519 | 32.28 | 278 | 278 | 260 | 1 | 8.054 | 3,627.9 | 666.3 | 22 |

The whole run, GuideLLM's figures:

| Streams | Start, UTC | ok/err/inc | req/s | Second-half req/s | Latency median s | Latency p90 s | RTFx median | Duration s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 48 | 2026-11-26T12:03:04Z | 271/29/0 | 8.008 | 9.102 | 5.22 | 6.35 | 5.60 | 34 |

- **Azure's first 429 came 32.3 s in,** its reply held 4.1 s, with `retry-after: 30`: 7 windows
  sent from 28.2 to 29.1 s in got 429, after Azure had taken about 8 windows a second, of about
  368 prompt and 83 completion tokens each, against capacity 30's 30 requests each 10 s.
- **GuideLLM stopped sending first.** Its 300 took the stopped row's 22 503s, so its last request
  went at 29.1 s, 3.2 s before the stop point, with 278 on Azure. Past the stop point only replies
  came, to 12:03:38.074: 11 windows that answered 200 and the other 6 429s.
- **The 29 errors are 22 of the stopped row's and Azure's 7 429s:** 20 windows of the first burst
  went to the row, then one at each of the first two evictions' ends. Every Azure reply carried the
  marker, the 271 and the 7 429s.
- **Back to the row:** `docker start` at 12:03:40Z, healthy at 12:04:40Z, the first request after
  it the row's.

## gateway-tokenize

Embedding's tokenize route under docinfer's load, four workers calling it back to back with a
472-token chunk, `{"model":"embedding","prompt":…,"add_special_tokens":true}`, under go-ai's key:
alone for 30 s from 2026-11-26T12:05:44Z, then for 120 s from 12:06:19Z beside the embedding row
at its load target through the cell runner, directly on the row. The tokenize calls are a probe of
a route that takes no load of its own, not a bench load, so they ran outside the cell runner,
from a script, `load.sh`, as run, its scratch directory dropped from the paths:

```sh
end=$(( $(date +%s) + $1 ))
worker() { while (( $(date +%s) < end )); do printf 'Authorization: Bearer %s\n' "$(<interactive.key)" | curl -s -o /dev/null -H @- -H 'content-type: application/json' --data-binary @body.json -w '%{http_code} %{time_total}\n' http://gb10-2:3000/embedding/v1/tokenize; done; }
for i in 1 2 3 4; do worker >"$2.$i" & done; wait
```

Its two runs, reconstructed from their output files, `alone.1` to `.4` and `beside.1` to `.4`, and
their times, since the lines that started them weren't kept; the embedding side, as run:

```sh
load.sh 30 alone
load.sh 120 beside &
MISE_ENV=bench mise exec -- bench/cell.sh --host framework-2 --alias embedding \
  --scenario bench/embedding-target.yaml --cell gateway-tokenize-embedding --seconds 120 78
```

`body.json` is a fixed chunk of 470 common words, which the row counts as 472 tokens; the command
that wrote it wasn't kept. Each figure is read from the runs' output lines, one per call: the calls
over the run's seconds, and the medians and p90s of `time_total`.

| Run | Tokenize calls a second | Tokenize median s | Tokenize p90 s | Embedding req/s | Embedding latency median s |
| --- | --- | --- | --- | --- | --- |
| Alone | 300.1 | 0.008 | 0.010 | | |
| Beside the target | 253.2 | 0.010 | 0.014 | 77.975 | 0.04 |

Every call answered 200. **Tokenize needs no bucket:** at 253 calls a second, over three times
docinfer's need at the embedding rate's 78 chunks a second, the embedding row held 77.975 requests
a second, against 77.963 alone ([embedding.md#e5-target](embedding.md#e5-target)).

## gateway-overflow-rewrite

Each client's own request through the gateway with its row stopped, once the Azure providers drop
what their deployments refuse (agentgateway's config template, the `ai` transformations on
`agent-azure`, `vision-azure` and `audio-azure`). Each ran under go-ai's interactive key: first
with the row up, then, after a render that reset the evictions and `docker stop` of the row, a
small chat to evict the row, the client's request, and after `docker start` small chats until one
came back without the marker. The steps are a script, `check.sh`, as run, its scratch directory
dropped from the paths:

```sh
alias=$1 host=$2 container=$3 port=$4 O=$alias; mkdir -p $O; log=$O/summary
send() { # send <body> <name>
  printf 'Authorization: Bearer %s\n' "$(<interactive.key)" | curl -s -H @- -H 'content-type: application/json' --data-binary @"$1" -D $O/$2.headers -o $O/$2.body -w '%{http_code} %{time_total}' http://gb10-2:3000/$alias/v1/chat/completions
}
small=$O/small.json; jq -nc --arg m $alias '{model:$m,max_tokens:16,messages:[{role:"user",content:"Say hi."}]}' >$small
echo "row up, client request $(date -u +%T): $(send $alias.json rowup) $(grep -i x-gateway-overflow $O/rowup.headers | tr -d '\r')" >>$log
ssh gb10-2 'cd ~/ai-hosting && bin/hosting gateway render >/dev/null 2>&1'; sleep 5
ssh $host "docker stop $container >/dev/null"; echo "row stopped $(date -u +%FT%TZ)" >>$log
echo "warm-up $(date -u +%T): $(send $small warm) $(grep -i x-gateway-overflow $O/warm.headers | tr -d '\r')" >>$log
echo "client request $(date -u +%T): $(send $alias.json azure) $(grep -i x-gateway-overflow $O/azure.headers | tr -d '\r')" >>$log
ssh $host "docker start $container >/dev/null"; echo "row started $(date -u +%FT%TZ)" >>$log
until curl -sf --max-time 3 http://$host:$port/health >/dev/null; do sleep 2; done; echo "row healthy $(date -u +%FT%TZ)" >>$log
for i in $(seq 1 60); do
  r=$(send $small back); m=$(grep -i x-gateway-overflow $O/back.headers | tr -d '\r')
  echo "probe $(date -u +%T): $r $m" >>$log
  [[ -n $m ]] || break; sleep 5
done
echo done >>$log
```

Its three runs, the arguments reconstructed from its usage line, `check <alias> <host> <container>
<port>`, and each run's summary, since the lines that started them weren't kept:

```sh
check.sh agent gb10-1 vllm-agent 8000
check.sh vision gb10-2 vllm-vision 8001
check.sh audio framework vllm-audio 8002
```

The agent's body, `agent.json`, as sent:

```json
{"model": "agent", "max_tokens": 256, "ignore_eos": true, "stop": null, "stream": true, "stream_options": {"include_usage": true, "continuous_usage_stats": true}, "messages": [{"role": "user", "content": "Write a short paragraph about lighthouses."}]}
```

Vision's, `vision.json`, is docinfer's request on row 436 of the bench's `dense-pages.jsonl`, and
audio's, `audio.json`, docinfer's on row 1998 of `windows-30.jsonl`
([bench/README.md](../../bench/README.md)). The commands that built them weren't kept; these,
reconstructed, build the same JSON, checked field by field against the bodies as sent, with
`body` the function of [gateway-priority-vision](#gateway-priority-vision). The audio body is
from the inputs as built before their rebuild from docs-corpus v0.2.0, whose row 1998 is another
window:

```sh
body 436 false | jq -c 'del(.stream)' >vision.json
sed -n 1999p .state/bench/docinfer/windows-30.jsonl | jq -c \
  --rawfile wav <(base64 -w0 .state/bench/docinfer/windows-30/01998.wav) \
  '{model: "audio", max_tokens: 512, temperature: 0, stream: true,
    stream_options: {include_usage: true, continuous_usage_stats: true},
    messages: [{role: "user", content: [{type: "text", text: .prompt},
      {type: "input_audio", input_audio: {data: $wav, format: "wav"}}]}]}' >audio.json
```

| Alias | The client's request | Row up | Row stopped | Back to the row |
| --- | --- | --- | --- | --- |
| agent | Streamed chat, `max_tokens` 256, `ignore_eos`, `stop` null, `stream_options` with `continuous_usage_stats` | 200 at 12:49:41Z, 256 completion tokens | 200 at 12:49:58Z with `x-gateway-overflow: azure`, from `gpt-oss-120b`, 182 completion tokens | Healthy at 12:51:04Z, the next request the row's |
| vision | docinfer's: a dense page, unstreamed, `max_tokens` 2,048, `temperature` 1.0, `top_p` 0.95, `top_k` 64 | 200 at 12:51:10Z in 32.8 s, 952 completion tokens, `stop` | 200 at 12:51:51Z in 16.9 s with the marker, from `gpt-5-mini-2025-08-07`, 2,048 completion tokens, all reasoning, `length` | Healthy at 12:52:57Z, the next request the row's |
| audio | A 30 s window, streamed, `max_tokens` 512, `temperature` 0, `stream_options` with `continuous_usage_stats` | 200 at 12:53:02Z, 84 completion tokens | 200 at 12:53:16Z with the marker, 91 completion tokens of transcript | Healthy at 12:54:21Z, the next request the row's |

- **Each deployment takes the client's request.** Before the rewrite each of the three got 400
  ([gateway-overflow-shapes](#gateway-overflow-shapes)). The agent's reply stopped at 182 tokens,
  under its 256, so `ignore_eos` no longer reached Azure; vision's stopped at exactly 2,048, so
  `max_tokens` reached gpt-5-mini as `max_completion_tokens`.
- **The row's request is untouched:** the rewrite is on the Azure providers alone, and with the
  row up the agent's request generated its full 256 tokens under `ignore_eos`.
- **gpt-5-mini spent docinfer's bound on reasoning.** At its default effort it reasoned for all
  2,048 completion tokens on the dense page and returned no text, `finish_reason` `length`, where
  the row transcribed it in 952. [gateway-overflow-minimal](#gateway-overflow-minimal) sets the
  vision provider's `reasoning_effort` to `minimal`.
- The small chat that evicted the audio row got 400 from Azure, which refuses a text-only chat on
  gpt-audio-mini.

## gateway-overflow-minimal

docinfer's dense page of [gateway-overflow-rewrite](#gateway-overflow-rewrite) again, once
`vision-azure` also sets `reasoning_effort` to `minimal`, the same steps under go-ai's interactive
key:

```sh
check.sh vision gb10-2 vllm-vision 8001
```

the [gateway-overflow-rewrite](#gateway-overflow-rewrite) script and body, its arguments
reconstructed the same way.

| Row up | Row stopped | Back to the row |
| --- | --- | --- |
| 200 at 13:25:31Z in 32.9 s, 1,137 prompt and 952 completion tokens, `stop` | 200 at 13:26:13Z in 9.6 s with `x-gateway-overflow: azure`, from `gpt-5-mini-2025-08-07`: 948 prompt and 971 completion tokens, 0 of them reasoning, `stop` | Healthy at 13:27:13Z, the next request the row's |

- **At minimal effort the bound is a bound on text**: Azure's reply is the page's transcription,
  971 tokens against the row's 952 under the same 2,048.
- **The two transcriptions match.** The opening lines read the same word for word, the page's
  running head and section number, then paragraphs (3) and (c) with its items (1) to (5); Azure's
  keeps the page's line breaks, where the row's runs each paragraph on one line.

## client-tiers

The client repositories' live tiers through the gateway, each under its own interactive key from
its own `fnox.toml`, which the repository's task sends as each role's bearer token: go-ai's
`integration` task at `c851963`, its tier and tools/infer's, and docinfer's `test:integration` at
`90ea79d`, on Go 1.27.4, from 2026-11-26T13:35:39Z to 13:38:37Z. The shell set each alias's base
URL, the tokenize route's among them:

```sh
export AI_AGENT_BASE_URL=http://gb10-2:3000/agent/v1
export AI_VISION_BASE_URL=http://gb10-2:3000/vision/v1
export AI_AUDIO_BASE_URL=http://gb10-2:3000/audio/v1
export AI_EMBEDDING_BASE_URL=http://gb10-2:3000/embedding/v1
export AI_TOKENIZE_BASE_URL=http://gb10-2:3000/embedding/v1
(cd go-ai && mise run integration)
(cd docinfer && mise run test:integration)
```

then docinfer's again with `AI_TOKENIZE_BASE_URL` unset, and go-ai's again under each alias's
profile, `AI_<ROLE>_PROFILE` set to the contents of ai-hosting's
[`go-ai/<alias>.json`](../../go-ai/README.md):

| Run | Package | Pass | Skip | Fail |
| --- | --- | --- | --- | --- |
| go-ai, the spec | `integration` | 106 | 4 | 0 |
| | `tools/infer/integration` | 79 | 5 | 0 |
| go-ai, the alias profiles | `integration` | 106 | 4 | 0 |
| | `tools/infer/integration` | 79 | 5 | 0 |
| docinfer | `integration` | 23 | 1 | 0 |
| | `cmd/docinfer/integration` | 14 | 0 | 0 |
| docinfer, no `AI_TOKENIZE_BASE_URL` | `integration` | 23 | 1 | 0 |
| | `cmd/docinfer/integration` | 14 | 0 | 0 |

Each count takes the tests and subtests together.

- **Every client passes through the gateway with its own key**, on all four aliases, with no
  failure. docinfer's run counted its tokens through the embedding alias's tokenize route, and with
  `AI_TOKENIZE_BASE_URL` unset found the same route from `AI_EMBEDDING_BASE_URL`.
- **The transcription route's scenarios skip:** `AI_TRANSCRIPTION_BASE_URL` was unset, since no
  row serves `/v1/audio/transcriptions`. The audio row transcribes by chat completions, which
  passed in each client. At 2026-11-26T13:43:34Z, under go-ai's key:

  ```sh
  curl -s -w ' %{http_code}\n' -X POST -H "Authorization: Bearer $(fnox get AI_GATEWAY_TOKEN)" \
    --form-string model=audio http://gb10-2:3000/audio/v1/audio/transcriptions
  ```

  answered the row's own `{"detail":"Not Found"}` with 404, and `audio/translations` the same.
- The other skips are go-ai's tests of a declared skip (`TestSkipDeclared_ThroughClient`,
  `TestSkipDeclared`, `TestDeclaredSkip`), whose subject is the skip itself.

## torii-smoke

The gateway smoke, the stack check run after Torii's rename and its redeploy on gb10-2, from
2026-11-27T13:31:47Z to 13:36:46Z. It checks what the rename moved: the stack's containers, each
alias's route, the request log, and the Collector's scrape of Torii's stats port. No client's base
URL or key changed, so the client tiers ([client-tiers](#client-tiers)) didn't rerun.

The redeploy ran in gb10-2's clone, `~/ai-hosting`. It began with `hosting gateway down` from the
clone's previous commit, `bd34b83`, which removed `gateway-agentgateway-1` and kept the volumes.
The clone then checked out the `torii` branch at `516c723`, and the leftover untracked
`compose/agentgateway/config.yaml` was removed with its directory. Then:

```sh
hosting gateway render
hosting gateway up
hosting gateway status
```

`status` listed all seven containers running, `gateway-torii-1` among them, with nothing stranded.
At 13:32:36Z, under the bulk key:

```sh
for a in agent vision audio embedding; do
  printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s -o $a.json -H @- \
    -w "$a %{http_code} " http://gb10-2:3000/$a/v1/models
  jq -r '[.data[].id]|join(",")' $a.json
done
```

Each alias answered 200 and listed itself. Torii answers `/models` itself and logs almost none of
them: the 610 sent in [gateway-buckets](#gateway-buckets) left 10 rows. So at 13:32:58Z the smoke
also sent one minimal request per alias under the bulk key: a chat completion with `max_tokens` 1
to `agent`, `vision`, and `audio`, and an embedding of `"ping"` to `embedding`:

```sh
for a in agent vision audio; do
  printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s -o /dev/null -H @- \
    -H 'content-type: application/json' -w "$a %{http_code}\n" \
    --data "{\"model\":\"$a\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}],\"max_tokens\":1}" \
    http://gb10-2:3000/$a/v1/chat/completions
done
printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s -o /dev/null -H @- \
  -H 'content-type: application/json' -w "embedding %{http_code}\n" \
  --data '{"model":"embedding","input":"ping"}' http://gb10-2:3000/embedding/v1/embeddings
```

Each answered 200. The request log then held all four:

```sh
ssh gb10-2 "docker exec -i gateway-postgres-1 psql -U agentgateway -d agentgateway -P pager=off -c \"
  SELECT started_at, agentgateway_user, http_status, gen_ai_operation_name,
         attributes_json->>'route' AS route, attributes_json->>'endpoint' AS endpoint
  FROM request_logs
  WHERE agentgateway_user = 'ai-hosting' AND started_at >= '2026-11-27 13:32:00+00'
  ORDER BY started_at\""
```

| Route | Operation | Status | Endpoint |
| --- | --- | --- | --- |
| `default/agent` | chat | 200 | gb10-1:8000 |
| `default/vision` | chat | 200 | gb10-2:8001 |
| `default/audio` | chat | 200 | framework:8002 |
| `default/embedding` | embeddings | 200 | framework-2:8003 |

The table kept its 10,082 rows from before the redeploy, the earliest from
2026-11-25T00:09:02Z, so the Postgres volume carried over.

Mimir, queried from inside the stack's network:

```sh
ssh gb10-2 'docker exec gateway-grafana-1 curl -s \
  "http://mimir:9009/prometheus/api/v1/query?query=up%7Bjob%3D%22agentgateway%22%7D"'
```

held `up` at 1 for `instance="torii:15020"`, still under `job="agentgateway"`, so the scrape job's
series continue under the new target. The old target's series, `instance="agentgateway:15020"`,
held its last value until Mimir's staleness window passed, and was gone at 13:36:46Z.

- **Torii runs as `gateway-torii-1`** in the compose project `gateway`, at the same address,
  `http://gb10-2:3000/<alias>/v1`, with the same keys. The other six containers and the five
  volumes kept their names.
- **Every route, the request log, and the scrape work after the rename.**

## foundry-frontier-direct

What the Foundry account's `gpt-5.2` deployment does with the requests Torii's `frontier` alias
sends it, measured before the alias was routed ([gateway-frontier](#gateway-frontier)). The requests
went directly to the account's `/openai/v1` endpoint, the base each Azure provider uses ([the
gateway document](../gateway.md#overflow)), not through the gateway. 23 requests ran from the laptop
from 2026-12-04T23:40:28Z to 23:41:18Z. The key and the account name were read with `fnox get`, in
ai-hosting, into shell variables, and the key reached curl on its standard input. The runner,
`send.sh`, as run, with its scratch directory dropped from the paths:

```sh
AZURE_FOUNDRY_KEY=$(fnox get AZURE_FOUNDRY_KEY)
base=https://<account>.services.ai.azure.com/openai/v1
for n in "$@"; do
  case $n in chat-*) p=chat/completions ;; resp-*) p=responses ;; esac
  r=$(printf 'api-key: %s\n' "$AZURE_FOUNDRY_KEY" | curl -s -H @- -H 'content-type: application/json' \
    --data-binary @bodies/$n.json -D out/$n.headers -o out/$n.body \
    -w '%{http_code} %{time_total}' "$base/$p")
  echo "$(date -u +%FT%TZ) $n $r" >>out/summary
done
```

The bodies, built with jq; `W` and `T` are two Chat Completions tools, `RW` and `RT` the same two
in the Responses shape:

```sh
W='{"type":"function","function":{"name":"get_weather","description":"Current weather for a city.","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"],"additionalProperties":false}}}'
T='{"type":"function","function":{"name":"get_time","description":"Current local time in a city.","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"],"additionalProperties":false}}}'
RW='{"type":"function","name":"get_weather","description":"Current weather for a city.","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"],"additionalProperties":false},"strict":true}'
RT='{"type":"function","name":"get_time","description":"Current local time in a city.","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"],"additionalProperties":false},"strict":true}'
hi='{model:"gpt-5.2",max_completion_tokens:64,messages:[{role:"user",content:"Say hi in three words."}]}'
jq -nc "$hi" >chat-plain.json
jq -nc --argjson w "$W" '{model:"gpt-5.2",max_completion_tokens:200,tools:[$w],tool_choice:"required",messages:[{role:"user",content:"Hello there."}]}' >chat-required.json
jq -nc --argjson w "$W" --argjson t "$T" '{model:"gpt-5.2",max_completion_tokens:200,tools:[$w,$t],tool_choice:{type:"function",function:{name:"get_time"}},messages:[{role:"user",content:"What is the weather in Oslo?"}]}' >chat-named.json
jq -nc --argjson w "$W" '{model:"gpt-5.2",max_completion_tokens:300,tools:[$w],parallel_tool_calls:true,messages:[{role:"user",content:"What is the weather in Paris and in Tokyo?"}]}' >chat-parallel.json
jq -nc '{model:"gpt-5.2",max_completion_tokens:16,messages:[{role:"user",content:"Write a short paragraph about lighthouses."}]}' >chat-length.json
jq -nc '{model:"gpt-5.2",max_completion_tokens:64,stream:true,stream_options:{include_usage:true},messages:[{role:"user",content:"Say hi in three words."}]}' >chat-stream.json
jq -nc '{model:"gpt-5.2",max_output_tokens:64,input:"Say hi in three words."}' >resp-plain.json
jq -nc --argjson w "$RW" '{model:"gpt-5.2",max_output_tokens:300,store:false,reasoning:{effort:"low",summary:"auto"},include:["reasoning.encrypted_content"],tools:[$w],tool_choice:"required",input:[{role:"user",content:"Should I take an umbrella in Bergen today?"}]}' >resp-required.json
jq -nc --argjson w "$RW" '{model:"gpt-5.2",max_output_tokens:400,store:false,reasoning:{effort:"medium",summary:"auto"},include:["reasoning.encrypted_content"],tools:[$w],tool_choice:"required",input:[{role:"user",content:"I land in one of Bergen, Oslo, or Tromso tomorrow: whichever of the three is furthest north. Check its weather."}]}' >resp-reasoning.json
jq -nc --argjson w "$RW" --argjson t "$RT" '{model:"gpt-5.2",max_output_tokens:200,store:false,tools:[$w,$t],tool_choice:{type:"function",name:"get_time"},input:"What is the weather in Oslo?"}' >resp-named.json
jq -nc --argjson w "$RW" '{model:"gpt-5.2",max_output_tokens:300,store:false,tools:[$w],parallel_tool_calls:true,input:"What is the weather in Paris and in Tokyo?"}' >resp-parallel.json
jq -nc '{model:"gpt-5.2",max_output_tokens:16,store:false,input:"Write a short paragraph about lighthouses."}' >resp-length.json
```

The follow-up appends to the user's message the reply's output items (its reasoning item, with
the encrypted content, and its function call) and the call's output, and sets `tool_choice` to
`auto`:

```sh
jq -c --slurpfile r out/resp-reasoning.body '.tool_choice="auto" | .input += $r[0].output +
  [{type:"function_call_output", call_id:($r[0].output[]|select(.type=="function_call").call_id),
    output:"{\"temp_c\":-4,\"conditions\":\"snow showers\"}"}]' resp-reasoning.json >resp-followup.json
```

Each field test is `chat-plain.json` or `resp-plain.json` with one change. These commands build
bodies identical field for field to those sent, with the keys in another order:

```sh
jq -c 'del(.max_completion_tokens) | .max_tokens=64' chat-plain.json >chat-max_tokens.json
jq -c '.temperature=0.7 | .top_p=0.9' chat-plain.json >chat-sampling.json
jq -c '.reasoning_effort="low" | .temperature=0.7 | .top_p=0.9' chat-plain.json >chat-sampling-low.json
jq -c '.reasoning_effort="low" | .top_p=0.9' chat-plain.json >chat-top_p-low.json
jq -c '.reasoning_effort="minimal"' chat-plain.json >chat-minimal.json
jq -c '.top_k=20' chat-plain.json >chat-top_k.json
jq -c '.ignore_eos=true' chat-plain.json >chat-ignore_eos.json
jq -c '.chat_template_kwargs={enable_thinking:false}' chat-plain.json >chat-chat_template_kwargs.json
jq -c '.stream=true | .stream_options={include_usage:true,continuous_usage_stats:true}' chat-plain.json >chat-continuous_usage_stats.json
jq -c '.store=false | .reasoning={effort:"low"} | .temperature=0.7' resp-plain.json >resp-sampling-low.json
```

The behaviors, each answered 200. Tokens come from the reply's `usage`: prompt, completion, and the
completion's reasoning tokens. Latency is curl's `time_total`:

| Request | At | Latency | Tokens | Reply |
| --- | --- | --- | --- | --- |
| `chat-plain` | 23:40:28Z | 1.66 s | 12, 8, 0 | `stop`, the model `gpt-5.2-2025-12-11` |
| `chat-stream` | 23:41:18Z | 0.89 s | 12, 8, 0 | `stop`, the usage in its own last chunk |
| `resp-plain` | 23:40:29Z | 1.38 s | 12, 9, 0 | `completed`, `reasoning.effort` `none` |
| `chat-required` | 23:40:37Z | 1.17 s | 127, 17, 0 | `tool_calls`: `get_weather` for London, to "Hello there." |
| `chat-named` | 23:40:38Z | 1.10 s | 152, 18, 0 | `tool_calls`: `get_time` for Oslo, to a weather question |
| `resp-required` | 23:40:42Z | 1.98 s | 51, 19, 0 | `completed`: one `function_call`, `get_weather` for Bergen, no reasoning item |
| `resp-named` | 23:40:44Z | 1.33 s | 70, 19, 0 | `completed`: one `function_call`, `get_time` for Oslo |
| `resp-reasoning` | 23:40:53Z | 3.37 s | 69, 74, 52 | `completed`: a `reasoning` item, with its summary and 2,060 characters of `encrypted_content`, then `get_weather` for Tromso |
| `resp-followup` | 23:41:01Z | 1.80 s | 163, 50, 0 | `completed`: a message naming Tromsø, -4 °C, and snow showers |
| `chat-parallel` | 23:40:40Z | 1.11 s | 134, 47, 0 | `tool_calls`: two `get_weather` calls in one message, Paris and Tokyo |
| `resp-parallel` | 23:40:45Z | 1.46 s | 52, 48, 0 | `completed`: two `function_call` items, Paris and Tokyo |
| `chat-length` | 23:40:41Z | 1.23 s | 15, 16, 0 | `length`, at exactly 16 |
| `resp-length` | 23:40:47Z | 1.27 s | 15, 16, 0 | `incomplete`, `incomplete_details.reason` `max_output_tokens`, at exactly 16 |

The fields Torii's rewrites and the rows' clients send, each alone on `chat-plain`:

| Field | Answer | At | Error |
| --- | --- | --- | --- |
| `max_tokens` 64 | 400 | 23:41:07Z | `unsupported_parameter`: "Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead." |
| `temperature` 0.7, `top_p` 0.9, at the default effort | 200, `stop` | 23:41:07Z | |
| `temperature` 0.7, `top_p` 0.9, `reasoning_effort` `low` | 400 | 23:41:09Z | `unsupported_value`: "Unsupported value: 'temperature' does not support 0.7 with this model. Only the default (1) value is supported." |
| `top_p` 0.9, `reasoning_effort` `low` | 400 | 23:41:18Z | `unsupported_parameter`: "Unsupported parameter: 'top_p' is not supported with this model." |
| `temperature` 0.7, `reasoning.effort` `low`, on Responses | 400 | 23:41:11Z | "Unsupported parameter: 'temperature' is not supported with this model." |
| `reasoning_effort` `minimal` | 200, `stop` | 23:41:10Z | |
| `top_k` 20 | 400 | 23:41:09Z | `unknown_parameter`: "Unknown parameter: 'top_k'. Did you mean 'top_p'?" |
| `ignore_eos` true | 400 | 23:41:09Z | `unknown_parameter`: "Unknown parameter: 'ignore_eos'." |
| `chat_template_kwargs` | 400 | 23:41:09Z | `unknown_parameter`: "Unknown parameter: 'chat_template_kwargs'." |
| `stream_options.continuous_usage_stats` | 400 | 23:41:09Z | `unknown_parameter`: "Unknown parameter: 'stream_options.continuous_usage_stats'." |

Each refusal came back in 0.15 to 0.27 s, before any generation. The 23 requests used 1,273
tokens, 365 of them completion tokens and 52 of those reasoning. No reply body held the key or the
account name.

- **Both formats answer natively,** Chat Completions and Responses, with forced tool calls, a
  named function, and two parallel calls in one reply on each.
- **Reasoning goes back in.** At `medium` effort with `store` false, the reply carried an encrypted
  reasoning item, and the follow-up that sent it back with the function call and its output got a
  200 and an answer from the tool's result. At `low` effort on the same shape the model reasoned
  for 0 tokens and returned no reasoning item.
- **A client's bound holds** on both: `length` on chat, `incomplete` with `max_output_tokens` on
  Responses, each at exactly the bound.
- **The default effort is `none`,** as OpenAI's [gpt-5.2 model page][gpt-5.2] gives it ("none
  (default), low, medium, high and xhigh"). At `none` the deployment accepts sampling; at any other
  effort it refuses `top_p` and any `temperature` other than 1. `minimal`, which the model page
  doesn't list, was accepted on chat.

What torii-frontier's rewrite needs on the `gpt-5.2` provider:

- **Formats:** `completions` and `responses`, each passed through natively.
- **Drop:** `ignore_eos`, `top_k`, `chat_template_kwargs`, and
  `stream_options.continuous_usage_stats`, each unknown to the deployment.
- **Move:** `max_tokens` to `max_completion_tokens`, keeping a client's own
  `max_completion_tokens`, as `vision-azure` does.
- **Drop `temperature` and `top_p`** when the request sets a reasoning effort other than `none`,
  on either format.

[gpt-5.2]: https://developers.openai.com/api/docs/models/gpt-5.2

## torii-v1.8.1

The gateway smoke after Torii's move from agentgateway v1.7.0 to v1.8.1, on 2026-12-07, with what
the release changes for the gateway. The live checks ran under the bulk key alone. What needs a
failing row ran on the laptop against mock backends, so no row was stopped.

**On mock backends.** The config as `hosting_gateway_render` prints it, with every row's host
replaced by one mock and every Azure host by another, without TLS, two throwaway keys, one of each
class, and no telemetry export. From 15:31Z it ran on one Postgres 19.0 under v1.7.0, then v1.8.1,
then v1.7.0 again; the table's later cases ran after that, under each version in turn:

```sh
docker run -d --name m-agw --network agwmock -p 127.0.0.1:3900:3000 -p 127.0.0.1:3901:3001 \
  -e AZURE_FOUNDRY_ACCOUNT=x -v "$PWD/c:/config:ro" \
  -v "$PWD/azkey:/run/secrets/azure-foundry-key:ro" \
  cr.agentgateway.dev/agentgateway:v1.8.1 -f /config/config.yaml
```

| Case | v1.7.0 | v1.8.1 |
| --- | --- | --- |
| The row answering 503, a 111-byte chat body | 2 attempts to the row, the third to Azure, 200 | the same |
| The same, 200,100 bytes | 1 attempt, the row's 503 | 2 attempts to the row, the third to Azure, 200 |
| The same, 5,000,086 bytes | 1 attempt, the row's 503 | 2 attempts to the row, the third to Azure, 200 |
| Two clients hanging up before a reply, then a request | Azure answers it: the row is evicted | the row answers it |
| The row at 503 and Azure at 429, both evicted | every request goes to the row | the same |
| The vLLM priority sent to the row, interactive and bulk | 0 and 10 | the same |
| The request log's user, interactive and bulk | each key's consumer | the same |
| `/models` past bulk's 600 | 429, with no row in the request log | the same |
| Audio in a Responses request on overflow | 400, "failed to parse Responses request" | the same |
| A Responses reply cut off on overflow | `incomplete_details.reason` `max_tokens` | the same |

- **The database rolls back.** v1.8.1 added one table, `_agentgateway_budget_migrations`, and left
  the request log's tables as they were. v1.7.0 then started on that database and went on writing
  rows.
- **Dot segments, at v1.8.1.** With the gateway's authorization rule, the spike's three requests got
  403. Without it, all three matched the agent route, so the raw path is still what is matched, and
  the route's allow-list answered 404. With `frontendPolicies.http.normalize` set to `dotSegment`,
  `rejectEscapedSlash`, and `decodeUnreserved` in the rule's place, they got 404, 404, and 400.

**The redeploy.** The request log held 35,549 rows, the last from 12:17:19Z. gb10-2's clone checked
out `acba171`, and from 16:24:21Z `hosting gateway render`, `up`, and `status` ran with no `down`
before them. The rendered config was byte for byte the one v1.7.0 ran. Torii was ready at 16:24:32Z,
and `status` listed all seven containers running. `up` also recreated Loki and Mimir, whose
containers predated the clone's pins, 3.7.11 and 3.2.7; both kept their earlier data.

**The smoke,** [torii-smoke](#torii-smoke)'s commands, from 16:24:46Z. Each alias's `/models`
answered 200 and listed itself, and each minimal request answered 200. The request log, by
torii-smoke's query:

| User | Route | Operation | Status | Endpoint |
| --- | --- | --- | --- | --- |
| `ai-hosting` | `default/agent` | chat | 200 | gb10-1:8000 |
| `ai-hosting` | `default/vision` | chat | 200 | gb10-2:8001 |
| `ai-hosting` | `default/audio` | chat | 200 | framework:8002 |
| `ai-hosting` | `default/embedding` | embeddings | 200 | framework-2:8003 |

The 35,549 earlier rows were all there. Mimir held `up` at 1 for `instance="torii:15020"` at
16:25:04Z, and Loki held the new access log lines, with `service_version` 1.8.1 and `key_name`
`ai-hosting`.

**Beyond the smoke,** under the same key:

- **Formats and usage.** On agent, vision, and audio, a streamed chat that didn't ask for usage, a
  Messages request, and a Responses request each answered 200; each stream carried one usage object,
  and each request's row held its input and output tokens. `POST /embedding/v1/tokenize` answered
  200 with a count of 3 for `"ping"`.
- **A body over 64 KiB.** A vision request of 79,119 bytes, holding
  [`cfr-1240x1754.png`](../../bench/probe/cfr-1240x1754.png), answered 200 from the row in 2.2 s.
- **Refusals.** No key got 401, the three dot-segment requests 403, and `/agent/v1/metrics`,
  `/embedding/v1/detokenize`, and an unrouted path 404.
- **A client's hang-up.** Two chats to agent cut off at 2 s, from 16:25:19Z, were logged with the
  reason `DownstreamDisconnect`, and the next request was the row's, with no overflow marker.
- **The bucket.** [gateway-buckets](#gateway-buckets)' 610 requests on vision, at 16:26:24Z, got 600
  answers of 200 and 10 of 429, while agent answered the same key 200.
- **Another consumer's load.** From 16:26:58Z to 16:34:18Z the request log held 1,931 requests from
  `capstone-data-intelligence`, a bulk key, each under its own name: 1,769 to embedding, 132 to
  vision, and 30 to audio, every one a 200 from its row. No interactive key sent a request in that
  time, so this cell shows an interactive key's attribution on the mocks alone;
  [gateway-key-aliases](#gateway-key-aliases) shows it live.
- **No reply carried the overflow marker,** so nothing went to Azure. The larger retry on a stopped
  row is in [gateway-overflow-v1.8.1](#gateway-overflow-v181).

## vllm-v0.35.0

The vLLM pin's move from v0.34.0 to v0.35.0 on 2026-12-09, on branch `route-preference`
([the pin moves](../upgrades.md#the-pin-moves)): every row's update, the configuration review, the
smoke, and each row's short level, which held on all four. **The short levels ran from inside the
LAN**, each from a throwaway GuideLLM container on a host other than the row's
([from another host](../../bench/README.md#from-another-host)). The laptop was off the hosts' LAN,
reaching them only through a DERP relay; the first attempt's levels ran from it over the relay and
were discarded, as below.

**The update.** On each host, a clean clone on `main`, then:

```sh
cd ~/ai-hosting && git fetch && git switch route-preference && mise install && hosting engine update
```

| Host | Row | Before | After | Healthy |
| --- | --- | --- | --- | --- |
| gb10-1 | agent | `vllm/vllm-openai:v0.34.0`, `sha256:20fdb089…` | `vllm/vllm-openai:v0.35.0`, `sha256:626d4b152473e627bf5e90e91e4e37a654e9e3701c27926e89acec55a6cc3c56` | 14:43:04Z |
| gb10-2 | vision | the same as gb10-1 | the same as gb10-1 | 14:52:23Z |
| framework | audio | the audio image on `vllm/vllm-openai-rocm:v0.34.0` | `ai-hosting/vllm-openai-rocm-audio:v0.35.0`, `sha256:dfa5a51a788a96f062fb34010d6f69f6f9a9d63d9dcb0a8e31de4de8c50d1a6b`, built on `vllm/vllm-openai-rocm:v0.35.0@sha256:6735b43d…` | 14:59:54Z |
| framework-2 | embedding | `vllm/vllm-openai-rocm:v0.34.0`, `sha256:3cb773d2…` | `vllm/vllm-openai-rocm:v0.35.0`, `sha256:6735b43d690efc66934ccd55485913b68350de626b832b07cd27f53763256ea7` | 15:06:00Z |

The audio image's build took Python 3.14.10, av 19.0.2, soundfile 0.14.0, and soxr 1.2.0. Each
row's KV cache, as its start log gives it: agent 1,733,249 tokens, unchanged; vision 278,132, against
272,661 on v0.34.0; audio 485,343, against 431,113. gb10-2 reverted to `main` and v0.34.0 at
15:33:15Z, after the first attempt's vision level failed over the relay, and returned to the branch
and v0.35.0 at about 15:50Z, its container started at 15:49:12Z. Each row's image was read again at
16:29Z with `docker inspect` on its host: the digests above.

**The configuration review,** v0.34.0 to v0.35.0. Nothing holds the pin. The release removes
`--mamba-cache-mode`, `--log-config-file`, `--disable-cascade-attn`, the `lm-format-enforcer`
backend, Mamba1, DBRX, TeleChat, JinaEmbeddingsV5, and the `phi4_mini_json` parser; no row uses
any of them, read against every profile flag and the rendered `--max-num-seqs`, `--max-model-len`,
`--gpu-memory-utilization`, and `--max-num-queued-reqs`. Beside them:

- Python 3.14 in every image.
- ROCm 10.1 drops rocm-smi_lib; `hosting engine memory` reads `amdgpu_top` on the host, so it is
  unaffected.
- `max_tokenize_tokens` is now enforced on `/tokenize`. Probed on the embedding row at 15:06:23Z:
  402 and 702 tokens each answered 200 with its count, against a `max_model_len` of 512, so chunk
  sizing is unaffected.
- The Rust frontend enforces `--max-num-queued-reqs`; the rows run the Python frontend.
- A new `/health_generate` endpoint, a candidate for a row's health and the gateway's row health,
  which would be a gateway change of its own.
- `VLLM_MAX_MEDIA_PREPROCESSING_BYTES` defaults to about 683 MiB, far above a page or a 30 s clip.
- No change bears on a watch entry ([watch.md](../watch.md)).
- Start-log warnings, none fatal: agent's "Auto-initialization of reasoning token IDs failed"
  (`openai_gptoss`), vision's "w1_weight_scale_2 must match w3_weight_scale_2", and audio's ROCm
  "skinny-GEMM guard engaged" on `lm_head`.

**The smoke,** `hosting gateway smoke` on gb10-2, passed all 17 steps three times: at 15:06Z with all
four rows on v0.35.0, during [gateway-route-preference](#gateway-route-preference), and at
18:01:15Z, after the short levels below.

**The short levels.** Each row was restarted with `docker restart <container>` on its host, its
`/health` answered through the host's short name, and then its level ran, one at a time:

```sh
MISE_ENV=bench mise exec -- bench/short.sh --host <host> --alias <alias> \
  --cell vllm-v0.35.0-lan-<alias> --client <client>
```

Each client's `tailscale ping` to the row's host answered direct, through the LAN, before its level.
The figures are `levels.jq`'s, recorded and never gated:

| Row | Client | Level | Ran (UTC) | ok/err/inc | req/s | TTFT med ms | ITL med ms | lat med s | lat p90 s | Other | Floor |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| agent, gb10-1 | framework-2 | 4 sessions, 300 s | 16:46:53–16:51:53 | 40/0/4 | 0.133 | 592 | 49.06 | 25.86 | 31.93 | 68.27 output tok/s | meets |
| vision, gb10-2 | framework-2 | 32 streams, 570 s, 280 dense pages | 16:54:59–17:04:29 | 107/0/30 | 0.184 | 2,189 | 142.96 | 138.62 | 203.81 | 14.11 images a minute, 0/107 within 10 s | misses |
| audio, framework | framework-2 | 48 streams, 300 s, 900 windows | 17:28:40–17:33:40 | 576/0/47 | 1.917 | 1,159 | 265.16 | 23.82 | 31.18 | RTFx median 1.23, minimum 0.61, 14/576 at 5 or more | misses |
| embedding, framework-2 | framework | 78 requests a second, 300 s | 17:49:13–17:54:13 | 23,284/0/8 | 77.587 | – | – | 0.20 | 0.21 | 39,647 prompt tok/s | meets |

Every level held: no request failed, and each row's `/health` answered before and after it. The
requests in flight at a level's end were cut by its duration. Each row's `validated_vllm` moved to
v0.35.0; its `measured_vllm` stays v0.34.0. The first audio run, from 17:06:50Z, sent no request:
GuideLLM's backend check timed out connecting, since inside the container `framework` resolved to
an address the row doesn't publish on, and the runner was fixed to give the container the address
the client resolves before the level ran again.

**The first attempt, discarded.** The levels first ran from the laptop over the relay, which
[running a cell](../../bench/README.md#running-a-cell) rules out: GuideLLM's fixed 5 s writes time
out on uploads over it. Vision failed 2 requests with `WriteTimeout`, which led to gb10-2's revert
above. Neither that failure nor agent's hold over the relay counts, and no `validated_vllm` was
moved on them.

**Tools:** vLLM v0.35.0, GuideLLM 0.9.0 in a `python:3.15.3-slim` container with PyTorch's CPU
build, and agentgateway v1.8.1.

## gateway-key-aliases

Each key held to the aliases its entry lists ([the gateway document](../gateway.md#aliases)), on
2026-12-07: first in a container on the laptop, then live on gb10-2.

**On the laptop,** at 16:41Z, the config as `hosting_gateway_render` prints it ran on agentgateway
v1.8.1 without the telemetry, the database, or the UI, and with three throwaway interactive keys:
one listing all four aliases, one listing `agent` alone, and one with no `aliases` in its metadata,
which the render would refuse.

| Key | agent `/models` | vision, audio, and embedding `/models` | tokenize |
| --- | --- | --- | --- |
| all four | 200 | 200 | reached the embedding row, which answered 400 to a body sent with no JSON content type |
| `agent` alone | 200 | 403 | 403 |
| no `aliases` | 403 | 403 | 403 |

The `agent` key then sent 300 requests to embedding's `/models` and 1,250 to vision's, past
vision's interactive bucket of 1,200. Every one got 403 and none 429, and the key listing all four
still got 200 on embedding.

**Live,** gb10-2's clone checked out `a2cb2be` and ran `hosting gateway render` at 16:45:25Z, with
no `down` or `up`. The rendered config differed from the one before it only by the eight keys'
`aliases`, each agent, vision, audio, and embedding, and the five routes' rules. Torii loaded it at
16:45:27Z.

A throwaway key, consumer `alias-check` in the interactive class listing `agent` alone, was then
added to the clone's key list, uncommitted, and rendered at 16:45:49Z. Each key sent
[torii-smoke](#torii-smoke)'s `/models` and minimal requests, and one tokenize request:

```sh
printf 'Authorization: Bearer %s\n' "$(<throwaway.key)" | curl -s -H @- \
  -H 'content-type: application/json' -w ' %{http_code}\n' \
  --data '{"model":"embedding","prompt":"ping","add_special_tokens":true}' \
  http://gb10-2:3000/embedding/v1/tokenize
```

| Request | `ai-hosting`, all four aliases, 16:45:54Z | `alias-check`, `agent` alone, 16:45:52Z |
| --- | --- | --- |
| agent `/models` and chat | 200, 200 | 200, 200 |
| vision `/models` and chat | 200, 200 | 403, 403 |
| audio `/models` and chat | 200, 200 | 403, 403 |
| embedding `/models` and embeddings | 200, 200 | 403, 403 |
| tokenize | 200, a count of 3 | 403 |

The clone's committed key list was then restored and rendered at 16:45:57Z. From 16:46:00Z
`alias-check` got 401 on all nine requests, as it had on agent's `/models` before its entry was
added, and `ai-hosting` got 200 on all nine. `git status` listed no change in the clone.

- **A key reaches the aliases it lists and no other.** Each refusal's body is `authorization
  failed`. A path off the allow-list gives 403 too under an alias the key doesn't list
  (`/vision/v1/nothing`, `/embedding/v1/detokenize`), and 404 under one it does
  (`/agent/v1/metrics`).
- **An interactive key is logged under its own name.** The request log held `alias-check`'s one chat
  to a row, `default/agent` with status 200, under `alias-check`, and the access log carried
  `key_name` `alias-check` on every request it sent while its key was live, each 403 included.
- **No other consumer's key is shown live.** `capstone-data-intelligence`'s last request came at
  16:42:17Z, before the render, and from the render to 16:57:00Z the request log held no request
  from any consumer but these two. The other seven keys rest on the rendered config, where each
  lists the same four aliases as `ai-hosting`.

## gateway-frontier

The `frontier` alias ([the gateway document](../gateway.md#frontier)) on 2026-12-07: the list its
rewrite drops, its route on mock backends on the laptop, then live on gb10-2 against the `gpt-5.2`
deployment.

**The field list.** The fields vLLM's request classes define and OpenAI's request types don't, at
the rows' vLLM release and the latest openai-python. OpenAI's types declare `stream` on a subclass:

```sh
fields() {
  curl -fsSL "https://raw.githubusercontent.com/$1" |
    awk -v c="^class $2\\\\(" '$0 ~ c {f = 1; next} /^[^ ]/ {f = 0} f' |
    grep -oP '^    \K[a-z]\w*(?=: )' | grep -vx stream | sort -u
}
vllm=vllm-project/vllm/v0.34.0/vllm/entrypoints/openai
openai=openai/openai-python/v3.65.0/src/openai/types
comm -23 <(fields $vllm/chat_completion/protocol.py ChatCompletionRequest) \
  <(fields $openai/chat/completion_create_params.py CompletionCreateParamsBase) >chat
comm -23 <(fields $vllm/responses/protocol.py ResponsesRequest) \
  <(fields $openai/responses/response_create_params.py ResponseCreateParamsBase) >responses
sort -u chat responses
```

It gave 47 fields on chat and 31 on Responses, 54 in all. Five of them, `frequency_penalty`,
`logit_bias`, `presence_penalty`, `seed`, and `stop`, are Responses' alone and OpenAI's own on chat.
The template drops the other 49 on both. vLLM's `StreamOptions` adds one nested field,
`continuous_usage_stats`.

**On mock backends,** from 17:05Z, the config as `hosting_gateway_render` prints it ran on
agentgateway v1.8.1 without the telemetry, the database, or the UI, with throwaway keys, every row's
host replaced by one mock, and Azure's by another, without TLS, that recorded each body:

| Case | What the mock Azure got, or the client |
| --- | --- |
| Every field of vLLM's `ChatCompletionRequest`, then of its `ResponsesRequest` | no field of the list, nor `service_tier` or `max_tokens` |
| `max_tokens` 64; with `max_completion_tokens` 32; with `max_completion_tokens` null | `max_completion_tokens` 64; 32; 64 |
| `max_tokens` on Responses | neither it nor `max_completion_tokens` |
| `temperature` and `top_p` with no effort, `none`, or null, on chat and Responses | both kept |
| The same at `low`, on chat and Responses | both dropped |
| None of the rewritten fields | none added |
| `stream_options` of `continuous_usage_stats` alone, streaming | `include_usage` alone on chat, which the gateway adds; `{}` on Responses |
| `input` with a stored reasoning item, an encrypted one, and one of text alone | the first two, unchanged |
| A client `model` of `gpt-5-mini`: in the body, twice in the body, in the query, or sent as `text/plain` | the model `gpt-5.2` |
| GET, PUT, and DELETE on the two paths; Messages, completions, embeddings, audio, `responses/<id>`, and other paths | the client gets 404, and nothing is sent on |
| Azure answering 429, 503, 500, then 401, six requests each | each client gets that status and body with the mock's `retry-after: 17`, after one attempt, and no row gets a request |
| Azure stopped, four requests | each client gets 503, `connection timed out`, after 11 s |
| Azure holding an unstreamed reply for 400 s | 200 at 400.0 s |
| Messages, with its path opened for the test | 400, "missing field `max_tokens`" |
| The same, with the `max_tokens` rule removed too | a Responses body, `max_tokens` as `max_output_tokens`, and a thinking budget of 1,024 as `reasoning.effort` `low` with the client's `temperature` kept. The mock's bare reply then failed the translation back, 502, so the reply's form isn't shown |

**Live,** gb10-2's clone rendered `949eee4` at 17:10:52Z, then `5051b45` at 17:15:12Z, with no
`down` or `up`. Apart from the `frontier` route, the only change to the rendered config was
`frontier` in `ai-hosting`'s aliases. The requests went from the laptop under the bulk key, each
with an output bound, as [foundry-frontier-direct](#foundry-frontier-direct)'s runner sent them but
to `http://gb10-2:3000/frontier/v1`. Tokens are prompt, completion, and reasoning:

| Request | At | Tokens | Answer |
| --- | --- | --- | --- |
| chat | 17:11:23Z | 12, 8, 0 | 200, `stop` |
| chat, streamed, without asking for usage | 17:11:25Z | 12, 8, 0 | 200, the usage in the last chunk |
| chat, `tool_choice` `required` | 17:11:26Z | 128, 18, 0 | 200, `get_weather` for Oslo |
| chat, `max_tokens` 16 | 17:11:27Z | 14, 16, 0 | 200, `length` at 16 |
| chat, `max_tokens` 64 and `max_completion_tokens` 20 | 17:11:28Z | 14, 20, 0 | 200, `length` at 20 |
| chat, `temperature` 0.7 and `top_p` 0.9 | 17:11:29Z | 12, 8, 0 | 200 |
| the same, `reasoning_effort` `low` | 17:11:30Z | 12, 8, 0 | 200 |
| chat, `service_tier` `priority` | 17:11:31Z | 12, 8, 0 | 200, `service_tier` `default` |
| chat, the model `gpt-5-mini`; again with it in the query | 17:11:33Z, 17:12:10Z | 12, 8, 0 | 200, the model `gpt-5.2-2025-12-11` |
| chat, streamed, with `top_k`, `min_p`, `repetition_penalty`, `ignore_eos`, `priority`, `chat_template_kwargs`, `skip_special_tokens`, `continuous_usage_stats`, `seed`, and a null `stop` | 17:11:33Z | 12, 8, 0 | 200 |
| chat, as go-ai sends the agent row a tool's result: `reasoning_content`, effort `medium`, and sampling | 17:12:04Z | 162, 17, 0 | 200 |
| Responses | 17:11:36Z | 12, 9, 0 | 200, `completed` |
| Responses, streamed | 17:11:37Z | 12, 9, 0 | 200, the usage in the last event |
| Responses, streamed, `stream_options.continuous_usage_stats` | 17:11:38Z | 12, 9, 0 | 200 |
| Responses, sampling | 17:11:39Z | 12, 9, 0 | 200 |
| Responses, sampling, effort `low`, and `service_tier` `priority` | 17:11:40Z | 12, 9, 0 | 200, `service_tier` `default` |
| Responses, the model `gpt-5-mini`, with `max_tokens`, `top_k`, `min_p`, `ignore_eos`, `priority`, `chat_template_kwargs`, `stop`, `seed`, and both penalties | 17:11:41Z | 12, 9, 0 | 200, the model `gpt-5.2` |
| Responses, foundry-frontier-direct's `resp-reasoning`, `store` false | 17:11:44Z | 69, 59, 37 | 200, a reasoning item with 1,848 characters of `encrypted_content`, then `get_weather` |
| its follow-up, the reasoning sent back | 17:12:03Z, 17:15:24Z | 148, 39, 0 and 148, 40, 0 | 200, Tromsø's weather |

What the deployment refused, each a 400 with Azure's own body:

| Request | At | Error |
| --- | --- | --- |
| chat, `max_tokens` 1, [torii-smoke](#torii-smoke)'s request | 17:11:03Z | "Could not finish the message because max_tokens or model output limit was reached." |
| chat, `stop` | 17:12:04Z | "Unsupported parameter: 'stop' is not supported with this model." |
| chat, `logit_bias` | 17:12:05Z | "Unsupported parameter: 'logit_bias' is not supported with this model." |
| chat, `logprobs` at effort `low` | 17:12:07Z | "Unsupported parameter: 'logprobs' is not supported with this model." |
| Responses, a follow-up holding the agent row's reasoning as text, as go-ai's `resend_reasoning_text` sends it | 17:12:27Z | "Invalid 'input[1].content': array too long. Expected an array with maximum length 0, but got an array with length 1 instead." |

`logprobs` at no effort, `seed`, `n` 2, and both penalties on chat were accepted. The last refusal
is why `5051b45` drops such a reasoning item. On it, the same body, which the agent row had answered
itself, got 200 at 17:15:18Z, and so did a second session begun on the agent row, at 17:15:19Z.

**The smoke,** at 17:15:48Z on `5051b45`: torii-smoke's commands with `frontier` added to both
loops, and `max_tokens` 16 in place of 1. All five aliases' `/models` listed themselves, all five
minimal requests answered 200, and Mimir held `up` at 1 for `instance="torii:15020"`. `frontier`'s:

```sh
printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s -o /dev/null -H @- \
  -H 'content-type: application/json' -w "frontier %{http_code}\n" \
  --data '{"model":"frontier","messages":[{"role":"user","content":"ping"}],"max_tokens":16}' \
  http://gb10-2:3000/frontier/v1/chat/completions
```

**A key that doesn't list it.** A throwaway key, `alias-check`, interactive and listing `agent`
alone, was added to the clone's key list, uncommitted, and rendered at 17:15:41Z. It got 200 on
agent, and 403, `authorization failed`, on `frontier`'s `/models`, chat, and Responses. With the
committed list restored and rendered at 17:15:46Z it got 401 on all of them, and `git status` listed
no change in the clone.

- **The alias works on both formats,** streamed and not, with tool calls and encrypted reasoning,
  and takes the rows' requests. No reply carried `x-gateway-overflow`.
- **Nothing but `gpt-5.2` is reached.** Live, GET on the two paths, DELETE on Responses, and
  Messages, completions, embeddings, transcriptions, `responses/<id>`, and `metrics` each got 404,
  and no key got 401.
- **The log attributes it.** The request log held 41 rows for `default/frontier`, all under
  `ai-hosting` with provider `azure` and model `gpt-5.2`: 34 answered 200, each with its tokens,
  streamed ones included, and 7 answered 400. The 34 used 1,236 prompt and 489 completion tokens,
  which the log prices at $0.0090.
- **Another consumer's traffic held.** From `a2cb2be`'s load at 16:45:27Z, where
  [gateway-key-aliases](#gateway-key-aliases) saw no other consumer, to 17:18:00Z, the log held 21
  requests from `capstone-data-intelligence-mikoshi`, an interactive key, all from 17:12:06Z on: 16
  to agent and 5 to embedding. Every one was a 200 from its row, before and after the renders at
  17:15Z. No other consumer sent one, so the other six keys rest on the rendered config.

## gateway-overflow-v1.8.1

Overflow on agentgateway v1.8.1 with each row stopped in turn, on 2026-12-07 from 17:39:47Z to
17:46:32Z. **This is a functional check, not a load cell:** a few requests per alias, one at a time,
over a relay. It gives no load, throughput, or first-429 figures. The latest of those are v1.7.0's,
in [gateway-overflow-agent](#gateway-overflow-agent),
[gateway-overflow-vision](#gateway-overflow-vision), and
[gateway-overflow-audio](#gateway-overflow-audio). The laptop was off the hosts' LAN:
`tailscale ping gb10-2` answered via `DERP(iad)`, with "direct connection not established", before
the check and after it. The bench doesn't run over a relay
([bench/README.md](../../bench/README.md#running-a-cell)), so the requests are curl's.

gb10-2's clone was at `5051b45`. The requests ran under the bulk key, from a script, `check.sh`. For
each alias it sends the requests with the row up, renders to clear the evictions, has the row answer
one more, and stops the row. The first request after the stop is the large body, so no earlier
failure has evicted the row. It stops a row only when the request log holds nothing from another
consumer for 15 minutes and the row has no request in flight. As run, without its header:

```sh
alias=$1 host=$2 container=$3 port=$4; shift 4
out=run-$alias; mkdir "$out" || exit; log=$out/summary
say() { echo "$(date -u +%T.%3N) $*" | tee -a "$log"; }
send() { # send <name> <alias> <path> <body>
  local r m
  r=$(printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s --max-time 180 -H @- -H 'content-type: application/json' \
    --data-binary @"$4" -D "$out/$1.headers" -o "$out/$1.body" -w '%{http_code} %{time_total}s' "http://gb10-2:3000/$2/v1/$3")
  m=$(grep -i '^x-gateway-overflow' "$out/$1.headers" | tr -d '\r')
  say "$1 ($2/v1/$3, $(stat -c %s "$4") bytes) $r ${m:-no marker}"
  [[ -z $m ]]
}
quiet() {
  local n
  n=$(ssh gb10-2 "docker exec -i gateway-postgres-1 psql -U agentgateway -d agentgateway -At" <quiet.sql) && [[ $n == 0 ]] &&
    curl -sf --max-time 10 "http://$host:$port/metrics" | awk '/^vllm:num_requests_(running|waiting)\{/ {s+=$NF; f=1} END {exit !(f && s==0)}'
}
all() { local r name a p b; for r in "${requests[@]}"; do IFS=: read -r name a p b <<<"$r"; [[ $a == "$alias" || $1 == down ]] && send "$1-$name" "$a" "$p" "$b"; done; }
requests=("$@")
quiet || { say "not quiet; nothing sent"; exit 3; }
all up
ssh gb10-2 'cd ~/ai-hosting && bin/hosting gateway render >/dev/null 2>&1' || { say "render failed"; exit 1; }
say rendered; sleep 5
send up-last "$alias" chat/completions "$alias.small.json"
quiet || { say "not quiet; row not stopped"; exit 3; }
ssh "$host" "setsid nohup sh -c 'sleep 420; docker start $container' >/dev/null 2>&1 </dev/null &" || exit
restart() { ssh "$host" "docker start $container >/dev/null" || ssh "$host" "docker start $container >/dev/null"; }
trap restart EXIT; trap 'exit 130' INT TERM HUP
ssh "$host" "docker stop $container >/dev/null" || exit; say "row stopped"
all down
restart; say "row started"
for _ in $(seq 150); do curl -sf --max-time 3 "http://$host:$port/health" >/dev/null && break; sleep 2; done
curl -sf --max-time 3 "http://$host:$port/health" >/dev/null || { say "ROW NOT HEALTHY"; exit 1; }
say "row healthy"
for i in $(seq 30); do send "back-$i" "$alias" chat/completions "$alias.small.json" && break; sleep 3; done
IFS=: read -r _ _ p b <<<"${requests[0]}"; send back-large "$alias" "$p" "$b"
say done
```

where `quiet.sql` read:

```sql
SELECT count(*) FROM request_logs WHERE agentgateway_user IS DISTINCT FROM 'ai-hosting' AND completed_at > now() - interval '15 minutes';
```

```sh
./check.sh agent gb10-1 vllm-agent 8000 large:agent:chat/completions:agent.large.json \
  chat:agent:chat/completions:agent.chat.json stream:agent:chat/completions:agent.stream.json \
  frontier:frontier:chat/completions:frontier.json
./check.sh vision gb10-2 vllm-vision 8001 large:vision:chat/completions:vision.large.json \
  stream:vision:chat/completions:vision.stream.json messages:vision:messages:vision.messages.json \
  responses:vision:responses:vision.responses.json
./check.sh audio framework vllm-audio 8002 large:audio:chat/completions:audio.large.json \
  stream:audio:chat/completions:audio.stream.json
```

The bodies: `<alias>.small.json` is "Say hi." with `max_tokens` 16. `agent.large.json` is 1,500
numbered lines of text and a question about the last, with `max_tokens` 64. `agent.chat.json` asks
for a sentence in at most 128 tokens, and `agent.stream.json` is the same with
[gateway-overflow-rewrite](#gateway-overflow-rewrite)'s streaming fields. `vision.large.json` and
`vision.stream.json` are docinfer's request on row 436 of `dense-pages.jsonl`, unstreamed and
streamed, and `audio.large.json` and `audio.stream.json` docinfer's on row 1998 of
`windows-30.jsonl`, built as that cell builds them. `frontier.json` is
[gateway-frontier](#gateway-frontier)'s smoke request. The last two:

```json
{"model":"vision","max_tokens":64,"messages":[{"role":"user","content":"Name one primary color."}]}
{"model":"vision","max_output_tokens":64,"input":"Name one primary color."}
```

With the row stopped, in the order sent. The marker is the reply's `x-gateway-overflow: azure`; the
attempt is the access log's `retry.attempt`, absent when the first attempt is the one answered; the
tokens are prompt and completion:

| Request | Body, bytes | At | Status | Marker | Attempt | Tokens |
| --- | --- | --- | --- | --- | --- | --- |
| agent, large chat | 77,005 | 17:40:12Z | 200 | yes | 2 | 17,077, 64 |
| agent, chat | 114 | 17:40:13Z | 200 | yes | | 75, 63 |
| agent, chat, streamed | 228 | 17:40:14Z | 200 | yes | | 75, 58 |
| frontier, chat | 83 | 17:40:15Z | 200 | no | | 7, 4 |
| vision, a dense page | 319,263 | 17:42:52Z | 200 | yes | 2 | 948, 896 |
| vision, the page, streamed | 319,262 | 17:43:02Z | 200 | yes | 1 | 948, 1,032 |
| vision, Messages | 100 | 17:43:12Z | 400 | yes | | |
| vision, Responses | 76 | 17:43:12Z | 400 | yes | | |
| audio, a 30 s window | 1,200,139 | 17:45:07Z | 200 | yes | 2 | 357, 65 |
| audio, the window, streamed | 1,200,208 | 17:45:11Z | 200 | yes | | 357, 65 |

Each row's return:

| Alias | Row stopped | Row started | Healthy | First request after it |
| --- | --- | --- | --- | --- |
| agent | 17:40:12Z | 17:40:16Z | 17:41:19Z | 17:41:19Z, the row's, no marker |
| vision | 17:42:52Z | 17:43:12Z | 17:44:00Z | 17:44:01Z, the row's, no marker |
| audio | 17:45:07Z | 17:45:14Z | 17:46:17Z | 17:46:17Z, the row's, no marker |

- **A chat overflows on all three aliases,** streamed and not. Every chat got 200 from Azure with
  the marker, and every request with the row up got 200 from the row without it. After its restart
  each row also answered its large body again.
- **A large body is carried to Azure from a stopped row.** The first request after each stop, 77 KB,
  319 KB, and 1.2 MB, was answered by Azure on attempt 2, its third. v1.7.0 gave the client the
  row's 503 for a body over 64 KiB. The log names only the endpoint that answered. That the first
  two attempts went to the row is inferred: it is the first group, it had answered seconds before
  the stop, and it takes two failures to evict it. The [mocks](#torii-v181) counted the same two.
- **The streamed page was retried too,** once: it came 9.5 s after the first page, past the row's 5
  s eviction.
- **Vision's overflow refuses Messages and Responses.** With the row up, both got 200. With it
  stopped, Messages got the gateway's own 400, "failed to parse Messages request: missing field
  `max_tokens`", with no row in the request log. Responses got Azure's 400, "Unsupported parameter:
  'reasoning_effort'. In the Responses API, this parameter has moved to 'reasoning.effort'." The
  errors point to `vision-azure`'s rewrite, which removes `max_tokens` and sets `reasoning_effort`
  whatever the format. On a mock Azure, on 2026-12-07, v1.7.0 and v1.8.1 behaved the same: both
  answered Messages with the same 400 for the missing `max_tokens`, and both sent Azure the same
  Responses body, carrying the `reasoning_effort` Azure refuses. Neither result shows how v1.8.1
  translates a Messages request.
- **`frontier` is unaffected by a stopped row:** 200 from `gpt-5.2`, unmarked, with agent stopped.
- **No other consumer was affected.** From 17:24:22Z to the end the request log held `ai-hosting`'s
  requests alone. The last requests, from 17:46:31Z, one to each row alias, embedding included, got
  200 from the row with no marker, and the clone held no change.
- **The spend was about $0.013.** The request log prices agent, vision, and `frontier` at $0.0071.
  It has no price for audio, whose two windows, of 281 audio and 76 text tokens each, come to
  $0.0060 at prices.azure.com's $10, $0.60, and $2.40 per 1M tokens of audio input, text input, and
  text output.

## gateway-route-preference

Both routes' fallbacks live on gb10-2 on 2026-12-09 from 15:51:48Z to 15:54:57Z: `frontier` with
Azure unreachable answers from the agent row, and agent with its row stopped answers from Azure
([the gateway document](../gateway.md#azures-own-errors)). **This is a functional check, not a load
cell:** one request at a time, over a relay. The laptop was off the hosts' LAN: `tailscale ping
gb10-2` answered via `DERP(iad)`, with "direct connection not established", before the check and
after it. The relay adds to each latency below, and changes nothing else.

The agent row on gb10-1 and the vision row on gb10-2 ran vLLM v0.35.0, as the branch's class
profiles render them; gb10-2 had moved to it with `hosting engine update` just before. Both clones
were at `eb6a07b`. On gb10-2, `hosting gateway render` at 15:51:48Z, then `hosting gateway up`,
which recreated no container: Torii reloaded the config in place. `hosting gateway smoke` at
15:51:57Z passed all 17 steps, and again at 15:54:52Z.

The requests went from the laptop under the bulk key, from a script, `send.sh <name> <alias> <path>
<body>`, which records the status, the time, the side and overflow headers, and the model:

```sh
printf 'Authorization: Bearer %s\n' "$(<bulk.key)" | curl -s --max-time 180 -H @- -H 'content-type: application/json' \
  --data-binary @"$body" -D "out/$name.headers" -o "out/$name.body" -w '%{http_code} %{time_total}s' \
  "http://gb10-2:3000/$alias/v1/$path"
```

Each body is "Say hi." with a bound of 16: `max_tokens` on chat, `max_output_tokens` on Responses.

**Azure unreachable.** At 15:52:14Z the rendered `compose/torii/config.yaml`, which git ignores,
had `frontier-azure`'s `hostOverride` replaced by `192.0.2.1:443`, an address reserved for
documentation, which nothing answers; nothing committed changed, and `git status` in the clone
listed nothing. Torii logged `loaded config` at 15:52:14.5Z. `hosting gateway render` at 15:52:51Z
restored the committed render:

```sh
ssh gb10-2 'cd ~/ai-hosting/compose/torii && c=$(mktemp config.yaml.XXXXXX) &&
  sed "/- name: frontier-azure/{n;s|hostOverride: .*|hostOverride: 192.0.2.1:443|}" config.yaml >"$c" &&
  chmod 644 "$c" && mv "$c" config.yaml'
```

**The agent row stopped.** No other consumer's request was in the request log for the 15 minutes
before, and the row had none in flight. A restart was armed on gb10-1 in case the check broke off,
then disarmed once the row was back:

```sh
ssh gb10-1 "setsid nohup sh -c 'sleep 420; docker start vllm-agent' >/dev/null 2>&1 </dev/null &"
ssh gb10-1 'docker stop vllm-agent'   # 15:53:12.9Z to 15:53:16.6Z
ssh gb10-1 'docker start vllm-agent'  # 15:53:24.0Z; /health 200 at 15:54:31Z
```

In the order sent. Side and overflow are the reply's `x-gateway-side` and `x-gateway-overflow`;
the attempt is the access log's `retry.attempt`, absent when the first attempt answered; the
latency is curl's total; the tokens are prompt and completion:

| Request | At | Status | Side | Overflow | Model | Attempt | Latency | Tokens |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Both up** | | | | | | | | |
| frontier, chat | 15:52:03Z | 200 | azure | | `gpt-5.2-2025-12-11` | | 1.26 s | 9, 5 |
| frontier, Responses | 15:52:04Z | 200 | azure | | `gpt-5.2` | | 1.27 s | 9, 6 |
| agent, chat | 15:52:05Z | 200 | local | | `agent` | | 0.58 s | 70, 16 |
| **Azure unreachable** | | | | | | | | |
| frontier, chat | 15:52:24Z | 200 | local | local | `agent` | 1 | 11.61 s | 70, 16 |
| frontier, chat | 15:52:36Z | 200 | local | local | `agent` | | 0.59 s | 70, 16 |
| frontier, Responses | 15:52:36Z | 200 | local | local | `agent` | | 0.62 s | 70, 16 |
| **Committed render restored** | | | | | | | | |
| frontier, chat | 15:52:57Z | 200 | azure | | `gpt-5.2-2025-12-11` | | 1.39 s | 9, 5 |
| **Agent row stopped** | | | | | | | | |
| agent, chat | 15:53:18Z | 200 | azure | azure | `gpt-oss-120b` | 2 | 0.95 s | 70, 16 |
| agent, chat | 15:53:19Z | 200 | azure | azure | `gpt-oss-120b` | | 0.29 s | 70, 16 |
| frontier, chat | 15:53:20Z | 200 | azure | | `gpt-5.2-2025-12-11` | | 1.43 s | 9, 5 |
| **Agent row back** | | | | | | | | |
| agent, chat | 15:54:35Z | 200 | local | | `agent` | | 0.90 s | 70, 16 |

The request log's rows for the fallback requests, read from the stack's Postgres
(`attributes_json`'s `route`, `http_status`, `side`, `overflow`, `retry.attempt`,
`gen_ai.provider.name`, `gen_ai.response.model`, and `duration`):

```text
15:52:24.620 | default/frontier | 200 | local | local | 1 | custom | agent        | 11481ms
15:52:36.255 | default/frontier | 200 | local | local |   | custom | agent        | 454ms
15:52:36.898 | default/frontier | 200 | local | local |   | custom | agent        | 457ms
15:53:18.993 | default/agent    | 200 | azure | azure | 2 | azure  | gpt-oss-120b | 832ms
15:53:19.952 | default/agent    | 200 | azure | azure |   | azure  | gpt-oss-120b | 179ms
```

- **`frontier` falls back to the agent row when Azure can't be reached.** The request that met
  the unreachable host was itself answered by the row, on the retry, 11.5 s in the gateway: the
  connection's timeout, as [gateway-frontier](#gateway-frontier)'s mock gave 503 after 11 s before
  the row stood behind it. The next requests, chat and Responses, went straight to the row, Azure
  evicted, in under 0.5 s in the gateway. With the committed render back, Azure answered again.
- **agent falls back to Azure when its row is stopped,** the first request on its third attempt,
  after the row's two failed connections evicted it, as in
  [gateway-overflow-v1.8.1](#gateway-overflow-v181); the next went to Azure directly. The first
  request after the row's health came back was the row's.
- **`frontier` is unaffected by a stopped agent row:** Azure answered, without `x-gateway-overflow`.
- **The headers and the logs name the side.** Every reply from agent or `frontier` carried
  `x-gateway-side`, and each second side's reply carried `x-gateway-overflow`: `local` from
  `frontier`'s row, `azure` from agent's Azure. The access log and the request log both carry
  `side` and `overflow`.
- **No other consumer sent a request** from 15:35Z to the end. The stack was left on the committed
  render, every alias answering the smoke, and the clones held no change.
- **The spend was under $0.001:** the request log prices the window's `frontier` requests at
  $0.00056 and agent's at $0.00004.
