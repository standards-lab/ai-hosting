#!/usr/bin/env bash
# The gateway's mock harness, the offline proof of agent's and frontier's routes: runs the
# gateway's config as hosting_gateway_render prints it on the pinned agentgateway image, against one mock
# (tests/gateway-mocks/) for every row host and one for every Azure host, without TLS, the
# telemetry, the database, or the UI, under two throwaway keys, one of each class. It prints one
# line an assertion, passing or failing with its reason: agent answers from its row, then from
# Azure after the row's two 503s; frontier answers from Azure, and falls back to the agent row on
# no reply, a 5xx, 429, 401, or 403, the failing request itself carried to the row and Azure
# evicted, but passes Azure's 400 on; the row gets frontier's request as model agent with its key
# class's vLLM priority and none of the rewrite; and each reply carries its side and overflow
# headers. Every port is bound to 127.0.0.1; the config, the throwaway Azure key, each reply, and
# each container's log go to .state/gateway-mocks/, and the containers and their network are
# removed on exit, the mock's image kept. Reads no fnox and no network beyond Docker's registry
# pulls; exits 1 if any assertion fails.
# See docs/gateway.md
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=lib/hosting.sh
source lib/hosting.sh

state=$PWD/.state/gateway-mocks
name=gateway-mocks-$$
mock_image=ai-hosting-gateway-mock
fail=0

# shellcheck disable=SC2329 # The EXIT trap runs it.
cleanup() {
  local container
  for container in gateway row azure; do
    docker logs "$name-$container" >"$state/$container.log" 2>&1 || true
    docker rm -f "$name-$container" >/dev/null 2>&1 || true
  done
  docker network rm "$name" >/dev/null 2>&1 || true
}

rm -rf "$state"
mkdir -p "$state/config" "$state/replies"
chmod 755 "$state/config"
trap cleanup EXIT

new_key() {
  printf 'mock-%s-%s' "$1" "$(od -An -tx1 -N24 /dev/urandom | tr -d ' \n')"
}

declare -A keys=([interactive]=$(new_key interactive) [bulk]=$(new_key bulk)) address=()
printf '%s' "$(new_key azure)" >"$state/config/azure-foundry-key"
chmod 644 "$state/config/azure-foundry-key"

rendered=$(hosting_gateway_render | hosting_yq -o json '.')
# shellcheck disable=SC2016 # $interactive and $bulk are jq's, bound by --arg.
jq --arg interactive "$(printf '%s' "${keys[interactive]}" | sha256sum | cut -d ' ' -f 1)" \
  --arg bulk "$(printf '%s' "${keys[bulk]}" | sha256sum | cut -d ' ' -f 1)" '
  ([.gateways.consumer.apiKey.keys[].metadata.aliases[]] | unique) as $aliases
  | del(.config.database, .frontendPolicies.tracing, .frontendPolicies.accessLog.otlp,
        .frontendPolicies.accessLog.database, .gateways.ui, .ui)
  | .gateways.consumer.apiKey.keys = [
      {keyHash: "sha256:\($interactive)",
       metadata: {name: "mock-interactive", class: "interactive", aliases: $aliases}},
      {keyHash: "sha256:\($bulk)", metadata: {name: "mock-bulk", class: "bulk", aliases: $aliases}}]
  | walk(if type == "object" and has("hostOverride") then
      .hostOverride |= (if startswith("$") then "azure:8000" else "row:8000" end)
      | del(.policies.backendTLS)
    else . end)
  | .routes[].backends[] |= if has("host") then .host = "row:8000" else . end' \
  <<<"$rendered" | hosting_yq -p json -o yaml '.' >"$state/config/config.yaml"
chmod 644 "$state/config/config.yaml"

docker build --quiet --tag "$mock_image" tests/gateway-mocks >/dev/null
docker network create "$name" >/dev/null
for mock in row azure; do
  docker run --detach --name "$name-$mock" --network "$name" --network-alias "$mock" \
    --publish 127.0.0.1::8000 "$mock_image" "$mock" >/dev/null
done
docker run --detach --name "$name-gateway" --network "$name" --publish 127.0.0.1::3000 \
  --volume "$state/config/config.yaml:/config/config.yaml:ro" \
  --volume "$state/config/azure-foundry-key:/run/secrets/azure-foundry-key:ro" \
  "$(hosting_gateway_image)" -f /config/config.yaml >/dev/null

published() {
  docker port "$name-$1" "$2/tcp" | head -n 1
}

address[row]=$(published row 8000)
address[azure]=$(published azure 8000)

fresh_gateway() {
  docker restart --time 0 "$name-gateway" >/dev/null
  address[gateway]=$(published gateway 3000)
  for _ in $(seq 1 100); do
    if [[ $(printf 'Authorization: Bearer %s\n' "${keys[bulk]}" | curl --silent --output /dev/null \
      --write-out '%{http_code}' --header @- "http://${address[gateway]}/agent/v1/models") == 200 ]]; then
      return
    fi
    sleep 0.2
  done
  echo "gateway-mocks: the gateway didn't answer within 20 s; $state/gateway.log holds its log" >&2
  exit 1
}

mocks() {
  local mock target=$1
  for mock in row azure; do
    curl --silent --fail --output /dev/null --request POST "http://${address[$mock]}/mock/reset"
  done
  shift
  curl --silent --fail --output /dev/null --header 'content-type: application/json' \
    --data "$(jq -cn '{statuses: $ARGS.positional | map(tonumber)}' --args "$@")" \
    "http://${address[$target]}/mock/replies"
}

received() {
  curl --silent --fail "http://${address[$1]}/mock/received"
}

ask() {
  printf 'Authorization: Bearer %s\n' "${keys[$2]}" | curl --silent --max-time 60 \
    --dump-header "$state/replies/$1.headers" --output "$state/replies/$1.body" \
    --write-out '%{http_code}' --header @- --header 'content-type: application/json' \
    --data "$4" "http://${address[gateway]}/$3/v1/chat/completions" || true
}

header() {
  tr -d '\r' <"$state/replies/$1.headers" |
    awk -v name="$2" 'tolower($1) == tolower(name) ":" { sub(/^[^:]*: */, ""); print }'
}

answered_by() {
  jq -r '.choices[0].message.content // empty | sub("^pong from "; "")' \
    "$state/replies/$1.body" 2>/dev/null || true
}

report() {
  printf '%-4s  %s: %s\n' "$1" "$2" "$3"
}

expect() {
  if [[ $2 == "$3" ]]; then
    report pass "$1" "${2:-none}"
  else
    report FAIL "$1" "expected ${2:-none}, got ${3:-none}"
    fail=1
  fi
}

reply() {
  expect "$1: status" "$4" "$3"
  expect "$1: answered by" "$5" "$(answered_by "$2")"
  expect "$1: x-gateway-side" "$6" "$(header "$2" x-gateway-side)"
  expect "$1: x-gateway-overflow" "$7" "$(header "$2" x-gateway-overflow)"
}

counts() {
  expect "$1: requests to the row, to Azure" "$2, $3" \
    "$(received row | jq length), $(received azure | jq length)"
}

chat='{"model":"agent","messages":[{"role":"user","content":"ping"}],"max_tokens":16}'
frontier='{"model":"frontier","messages":[{"role":"user","content":"ping"}],"max_tokens":16}'

fresh_gateway
mocks row
code=$(ask agent-row interactive agent "$chat")
reply "agent, the row up" agent-row "$code" 200 row local ""
counts "agent, the row up" 1 0

mocks row 503 503
code=$(ask agent-overflow interactive agent "$chat")
reply "agent, the row at 503 twice" agent-overflow "$code" 200 azure azure azure
counts "agent, the row at 503 twice" 2 1

fresh_gateway
mocks azure
code=$(ask frontier-azure bulk frontier "$frontier")
reply "frontier, Azure up" frontier-azure "$code" 200 azure azure ""
counts "frontier, Azure up" 0 1

for failure in 0 500 502 503 429 401 403; do
  what="Azure at $failure"
  [[ $failure != 0 ]] || what="Azure giving no reply"
  fresh_gateway
  mocks azure "$failure"
  code=$(ask "frontier-$failure" bulk frontier "$frontier")
  reply "frontier, $what" "frontier-$failure" "$code" 200 row local local
  counts "frontier, $what" 1 1
  code=$(ask "frontier-$failure-next" bulk frontier "$frontier")
  reply "frontier, the request after $what" "frontier-$failure-next" "$code" 200 row local local
  counts "frontier, the request after $what" 2 1
done

fresh_gateway
mocks azure 400
code=$(ask frontier-400 bulk frontier "$frontier")
expect "frontier, Azure at 400: status" 400 "$code"
expect "frontier, Azure at 400: the body, Azure's unchanged" \
  "$(jq -c . <<<'{"error":{"message":"azure answered 400","type":"mock","code":"400"}}')" \
  "$(jq -c . "$state/replies/frontier-400.body" 2>/dev/null || true)"
counts "frontier, Azure at 400" 0 1
code=$(ask frontier-400-next bulk frontier "$frontier")
reply "frontier, the request after Azure at 400" frontier-400-next "$code" 200 azure azure ""
counts "frontier, the request after Azure at 400" 0 2

rich='{"model":"frontier","messages":[{"role":"user","content":"ping"}],"max_tokens":16,
  "temperature":0.7,"top_p":0.9,"reasoning_effort":"low","top_k":5,"ignore_eos":true,
  "service_tier":"priority","chat_template_kwargs":{"enable_thinking":false},"stop":["\n"]}'
for class in interactive bulk; do
  priority=0
  [[ $class == interactive ]] || priority=10
  fresh_gateway
  mocks azure 503
  code=$(ask "frontier-row-$class" "$class" frontier "$rich")
  expect "frontier's row request, $class: status" 200 "$code"
  sent=$(received row | jq -c '.[-1]')
  expect "frontier's row request, $class: path" /v1/chat/completions "$(jq -r .path <<<"$sent")"
  expect "frontier's row request, $class: model" agent "$(jq -r .body.model <<<"$sent")"
  expect "frontier's row request, $class: vLLM priority" "$priority" \
    "$(jq -r .body.priority <<<"$sent")"
  expect "frontier's row request, $class: the client's body, no rewrite" \
    "$(jq -cS '.model = "agent"' <<<"$rich")" "$(jq -cS '.body | del(.priority)' <<<"$sent")"
  expect "frontier's Azure request, $class: rewritten, max_tokens moved and top_k dropped" \
    "16 null null" "$(received azure | jq -r '.[-1].body
      | "\(.max_completion_tokens) \(.max_tokens) \(.top_k)"')"
done

exit "$fail"
