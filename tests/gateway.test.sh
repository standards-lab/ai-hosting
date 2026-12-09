#!/usr/bin/env bash
# Tests for Torii's config render (lib/gateway.sh, lib/gateway.jq): a copy of
# compose/torii rendered against the fixture class profiles under tests/gateway/classes, a
# fixture key list, and the overflow switches, with a stub docker in place of the pinned image.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/hosting.sh
source "$repo/lib/hosting.sh"

fixture_classes=$repo/tests/gateway/classes
interactive_key=fixture-interactive-key
bulk_key=fixture-bulk-key

# Points the render at a copy of compose/torii, with an empty key list, and the fixture class
# profiles.
use_fixtures() {
  cp -R "$repo/compose/torii" "$tmp/torii"
  rm -f "$tmp/torii/config.yaml"
  grep '^#' "$repo/compose/torii/keys.toml" >"$tmp/torii/keys.toml"
  HOSTING_GATEWAY=$tmp/torii
  HOSTING_GATEWAY_STATE=$tmp/state
  HOSTING_PROFILES=$fixture_classes
  HOSTING_ADDRESS=192.0.2.10
}

# Prints the SHA-256 hash of the key given, as lowercase hex.
hash_of() {
  printf %s "$1" | sha256sum | cut -d ' ' -f 1
}

# Writes the copy's key list: one interactive key for mikoshi, listing agent and embedding, and one
# bulk key for batch, listing vision.
write_keys() {
  cat >>"$HOSTING_GATEWAY/keys.toml" <<EOF

[[keys]]
consumer = "mikoshi"
class = "interactive"
aliases = ["agent", "embedding"]
sha256 = "$(hash_of "$interactive_key")"

[[keys]]
consumer = "batch"
class = "bulk"
aliases = ["vision"]
sha256 = "$(hash_of "$bulk_key")"
EOF
}

# Applies the yq expression given to the copy's template.
edit_template() {
  hosting_yq -i "$1" "$HOSTING_GATEWAY/config.template.yaml"
}

# Renders the copy, holding the config in out, the errors in err, and the status in status, and
# the config decoded to JSON in config.
render() {
  run hosting_gateway_render
  config=$(hosting_yq -o json '.' <<<"$out")
}

# Prints the field given of the route with the alias given, from the rendered config:
# route <alias> <jq path>.
route() {
  jq -r --arg alias "$1" ".routes[] | select(.name == \$alias) | $2" <<<"$config"
}

test_each_alias_routes_to_its_host_at_its_profile_port() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal agent "$(route agent '.backends[0].ai.groups[0].providers[0].hostOverride')" gb10-1:9100
  assert_equal vision "$(route vision '.backends[0].ai.groups[0].providers[0].hostOverride')" \
    gb10-2:9101
  assert_equal audio "$(route audio '.backends[0].ai.groups[0].providers[0].hostOverride')" \
    framework:9102
  assert_equal embedding "$(route embedding '.backends[0].ai.groups[0].providers[0].hostOverride')" \
    framework-2:9103
}

test_each_alias_models_answer_lists_the_alias_with_its_row_model_as_root() {
  local alias model
  use_fixtures
  render
  for alias in agent vision audio embedding; do
    case $alias in
      agent) model=example/agent-model ;;
      vision) model=example/vision-model-NVFP4 ;;
      audio) model=example/audio-model ;;
      embedding) model=example/embedding-model ;;
    esac
    assert_equal "$alias models" "$(route "$alias" '.policies.directResponse.conditional[0]
      | select(.condition == "request.path == \"/v1/models\"") | .body | fromjson
      | [.data[] | "\(.id) \(.root)"] | join(",")')" "$alias $model"
  done
}

test_the_tokenize_route_follows_the_embedding_row_host_and_port() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal host "$(route embedding-tokenize '[.backends[].host] | join(" ")')" framework-2:9103
}

test_each_key_carries_its_hash_consumer_class_and_aliases() {
  use_fixtures
  write_keys
  render
  assert_equal status "$status" 0
  assert_equal keys "$(jq -r '.gateways.consumer.apiKey.keys[]
    | [.keyHash, .metadata.name, .metadata.class, (.metadata.aliases | tojson)] | join(" ")' \
    <<<"$config")" \
    "sha256:$(hash_of "$interactive_key") mikoshi interactive [\"agent\",\"embedding\"]
sha256:$(hash_of "$bulk_key") batch bulk [\"vision\"]"
}

test_each_route_requires_its_alias_of_the_key() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal rules "$(jq -r '.routes[] | "\(.name) \(.policies.authorization | tojson)"' \
    <<<"$config")" 'agent {"rules":[{"require":"\"agent\" in apiKey.aliases"}]}
vision {"rules":[{"require":"\"vision\" in apiKey.aliases"}]}
audio {"rules":[{"require":"\"audio\" in apiKey.aliases"}]}
embedding {"rules":[{"require":"\"embedding\" in apiKey.aliases"}]}
embedding-tokenize {"rules":[{"require":"\"embedding\" in apiKey.aliases"}]}
frontier {"rules":[{"require":"\"frontier\" in apiKey.aliases"}]}'
}

test_a_route_added_to_the_template_gets_its_rule_beside_its_own() {
  use_fixtures
  edit_template '.routes += [{"name": "agent-tokenize", "policies": {"authorization":
    {"rules": [{"require": "request.method == \"POST\""}]}}, "backends": [{"host": "agent"}]}]'
  render
  assert_equal status "$status" 0
  assert_equal rules "$(route agent-tokenize '.policies.authorization.rules[].require')" \
    'request.method == "POST"
"agent" in apiKey.aliases'
}

test_a_route_serving_no_one_alias_is_refused() {
  use_fixtures
  edit_template '.routes += [{"name": "answer", "policies": {"directResponse": {"status": 200}}},
    {"name": "metrics", "backends": [{"host": "mimir:9009"}]},
    {"name": "both", "backends": [{"host": "agent"}, {"host": "vision"}]}]'
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/config.template.yaml: answer: a route's backends serve one alias, one of agent, vision, audio, embedding, frontier
hosting: compose/torii/config.template.yaml: metrics: a route's backends serve one alias, one of agent, vision, audio, embedding, frontier
hosting: compose/torii/config.template.yaml: both: a route's backends serve one alias, one of agent, vision, audio, embedding, frontier"
}

test_a_key_with_no_aliases_an_empty_list_or_an_unknown_alias_is_refused() {
  local n=0 aliases
  use_fixtures
  for aliases in '' 'aliases = []' 'aliases = "agent"' 'aliases = ["agent", "speech"]' \
    'aliases = ["embedding-tokenize"]'; do
    printf '\n[[keys]]\nconsumer = "c%s"\nclass = "bulk"\nsha256 = "%s"\n%s\n' "$n" \
      "$(hash_of "$n")" "$aliases" >>"$HOSTING_GATEWAY/keys.toml"
    n=$((n + 1))
  done
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/keys.toml: keys[0].aliases: required, a list of one or more of agent, vision, audio, embedding, frontier
hosting: compose/torii/keys.toml: keys[1].aliases: required, a list of one or more of agent, vision, audio, embedding, frontier
hosting: compose/torii/keys.toml: keys[2].aliases: required, a list of one or more of agent, vision, audio, embedding, frontier
hosting: compose/torii/keys.toml: keys[3].aliases[1]: \"speech\" is none of agent, vision, audio, embedding, frontier
hosting: compose/torii/keys.toml: keys[4].aliases[0]: \"embedding-tokenize\" is none of agent, vision, audio, embedding, frontier"
}

test_an_empty_key_list_renders_no_key() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal keys "$(jq -c '.gateways.consumer.apiKey.keys' <<<"$config")" "[]"
}

test_a_switch_off_drops_only_its_alias_azure_group() {
  use_fixtures
  sed -i 's/^vision = true/vision = false/' "$HOSTING_GATEWAY/overflow.toml"
  render
  assert_equal status "$status" 0
  assert_equal agent "$(route agent '[.backends[0].ai.groups[].providers[].name] | join(" ")')" \
    "agent-row agent-azure"
  assert_equal vision "$(route vision '[.backends[0].ai.groups[].providers[].name] | join(" ")')" \
    "vision-row"
  assert_equal audio "$(route audio '[.backends[0].ai.groups[].providers[].name] | join(" ")')" \
    "audio-row audio-azure"
}

test_every_switch_on_keeps_each_azure_group_and_embedding_has_one_group() {
  use_fixtures
  render
  assert_equal groups "$(jq -r '.routes[] | select(.backends[0].ai) | "\(.name) \([.backends[0].ai.groups[].providers[].name]
    | join(","))"' <<<"$config")" "agent agent-row,agent-azure
vision vision-row,vision-azure
audio audio-row,audio-azure
embedding embedding-row
frontier frontier-azure,frontier-row"
}

test_the_render_holds_no_secret() {
  use_fixtures
  write_keys
  AZURE_FOUNDRY_ACCOUNT=fixture-account run hosting_gateway_render
  assert_equal status "$status" 0
  [[ $out != *"$interactive_key"* && $out != *"$bulk_key"* ]] || fail "a key is in the render"
  [[ $out != *fixture-account* ]] || fail "the account's name is in the render"
  config=$(hosting_yq -o json '.' <<<"$out")
  # shellcheck disable=SC2016 # The config holds ${AZURE_FOUNDRY_ACCOUNT} unexpanded.
  assert_equal "azure hosts" "$(jq -r '[.routes[].backends[0].ai.groups[]?.providers[].hostOverride
    | select(contains("azure"))] | unique | join(" ")' <<<"$config")" \
    '${AZURE_FOUNDRY_ACCOUNT}.services.ai.azure.com:443'
  assert_equal "azure key" "$(jq -c '[.routes[].backends[0].ai.groups[]?.providers[].policies
    .backendAuth.key.value // empty] | unique' <<<"$config")" \
    '[{"file":"/run/secrets/azure-foundry-key"}]'
}

test_the_key_list_is_validated_with_every_error_at_once() {
  use_fixtures
  cat >>"$HOSTING_GATEWAY/keys.toml" <<EOF
note = "x"

[[keys]]
consumer = "Mikoshi"
class = "urgent"
aliases = ["agent"]
sha256 = "abc"

[[keys]]
consumer = "pi"
class = "bulk"
aliases = ["agent"]
sha256 = "$(hash_of "$bulk_key")"
key = "$bulk_key"

[[keys]]
consumer = "pi"
class = "interactive"
aliases = ["agent"]
sha256 = "$(hash_of "$bulk_key")"
EOF
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/keys.toml: note: not a key the schema defines
hosting: compose/torii/keys.toml: keys[0].consumer: required, lowercase letters, digits, and hyphens
hosting: compose/torii/keys.toml: keys[0].class: required, one of interactive, bulk
hosting: compose/torii/keys.toml: keys[0].sha256: required, 64 lowercase hex digits
hosting: compose/torii/keys.toml: keys[1].key: not a key the schema defines
hosting: compose/torii/keys.toml: keys: consumer pi is listed more than once
hosting: compose/torii/keys.toml: keys: a hash is listed more than once"
}

test_the_switches_are_validated_with_every_error_at_once() {
  use_fixtures
  cat >"$HOSTING_GATEWAY/overflow.toml" <<EOF
agent = "yes"
vision = true
embedding = true
EOF
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/overflow.toml: embedding: no alias with an Azure group behind its row; the switches are agent, vision, audio
hosting: compose/torii/overflow.toml: agent: true or false
hosting: compose/torii/overflow.toml: audio: required, true or false"
}

test_a_route_whose_alias_no_profile_has_is_refused() {
  local alias class behind
  use_fixtures
  HOSTING_PROFILES=$tmp/classes
  for alias in agent vision audio embedding; do
    for class in gb10 strix-halo; do
      mkdir -p "$tmp/classes/$class"
      hosting_yq -p toml -o toml "del(.rows[] | select(.alias == \"$alias\"))" \
        "$fixture_classes/$class/profile.toml" >"$tmp/classes/$class/profile.toml"
    done
    render
    assert_equal "$alias status" "$status" 1
    assert_equal "$alias stdout" "$out" ""
    behind=
    [[ $alias != agent ]] ||
      behind=$'\nhosting: classes: frontier: no class profile has a row with agent, the row behind it'
    assert_equal "$alias stderr" "$err" \
      "hosting: classes: $alias: no class profile has a row with this alias$behind"
  done
}

test_frontier_lists_its_deployment_and_keeps_its_azure_host() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal models "$(route frontier '.policies.directResponse.conditional[0].body | fromjson
    | [.data[] | "\(.id) \(.root)"] | join(",")')" "frontier gpt-5.2"
  # shellcheck disable=SC2016 # The config holds ${AZURE_FOUNDRY_ACCOUNT} unexpanded.
  assert_equal host "$(route frontier '.backends[0].ai.groups[0].providers[0].hostOverride')" \
    '${AZURE_FOUNDRY_ACCOUNT}.services.ai.azure.com:443'
}

test_frontier_falls_back_to_the_agent_row_at_its_host_and_port() {
  use_fixtures
  edit_template '(.routes[] | select(.name == "agent")
    | .backends[0].ai.groups[0].providers[0].hostOverride) = "gb10-3"'
  render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal row "$(route frontier '.backends[0].ai.groups[1].providers[] | [.name, .hostOverride,
    .provider.custom.model, (.provider.custom.providerOverride // "none")] | join(" ")')" \
    "frontier-row gb10-3:9100 agent none"
  assert_equal groups "$(route frontier '.backends[0].ai.groups | length')" 2
}

test_frontier_evicts_azure_on_its_first_failure_and_retries_once_on_it() {
  local failure='!has(response.code) || response.code >= 500 || response.code in [401, 403, 429]'
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal health "$(route frontier '.backends[0].ai.groups[0].providers[0].policies.health
    | tojson')" "$(jq -c --arg failure "$failure" -n '{unhealthyExpression: $failure,
      eviction: {consecutiveFailures: 1, duration: "5s"}}')"
  assert_equal retry "$(route frontier '.policies.retry | tojson')" \
    "$(jq -c --arg failure "$failure" -n '{attempts: 1, backoff: "20ms", codes: [],
      condition: $failure}')"
  assert_equal "agent health" "$(route agent '.backends[0].ai.groups[0].providers[0].policies.health
    .unhealthyExpression, .backends[0].ai.groups[0].providers[0].policies.health.eviction
    .consecutiveFailures')" "!has(response.code) || response.code == 503
2"
}

test_frontier_row_carries_the_priority_and_none_of_the_rewrite() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal row "$(route frontier '.backends[0].ai.groups[1].providers[0].policies.ai | tojson')" \
    "$(route agent '.backends[0].ai.groups[0].providers[0].policies.ai | tojson')"
  assert_equal priority "$(route frontier '.backends[0].ai.groups[1].providers[0].policies.ai
    .transformations | keys | join(" ")')" priority
  assert_equal limits "$(route frontier '.policies.localRateLimit | tojson')" \
    "$(route agent '.policies.localRateLimit | tojson')"
}

test_agent_and_frontier_replies_carry_their_side_and_second_sides_their_overflow() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal headers "$(jq -r '.routes[] | select(.name == "agent" or .name == "frontier")
    | .backends[0].ai.groups[].providers[]
    | "\(.name) \(.policies.responseHeaderModifier.set | to_entries | map("\(.key)=\(.value)")
      | join(","))"' <<<"$config")" "agent-row x-gateway-side=local
agent-azure x-gateway-side=azure,x-gateway-overflow=azure
frontier-azure x-gateway-side=azure
frontier-row x-gateway-side=local,x-gateway-overflow=local"
  assert_equal "vision and audio" "$(jq -r '.routes[] | select(.name == "vision" or .name == "audio"
    or .name == "embedding") | .backends[0].ai.groups[].providers[]
    | "\(.name) \(.policies.responseHeaderModifier.set // {} | tojson)"' <<<"$config")" \
    'vision-row {}
vision-azure {"x-gateway-overflow":"azure"}
audio-row {}
audio-azure {"x-gateway-overflow":"azure"}
embedding-row {}'
}

test_the_access_log_records_each_reply_side_and_overflow() {
  use_fixtures
  render
  assert_equal status "$status" 0
  assert_equal fields "$(jq -r '.frontendPolicies.accessLog.add | .overflow, .side' <<<"$config")" \
    'response.headers["x-gateway-overflow"]
response.headers["x-gateway-side"]'
}

test_a_frontier_switch_is_refused() {
  use_fixtures
  echo "frontier = true" >>"$HOSTING_GATEWAY/overflow.toml"
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/overflow.toml: frontier: no alias with an Azure group behind its row; the switches are agent, vision, audio"
}

test_an_alias_with_no_row_that_the_template_does_not_declare_azure_is_refused() {
  use_fixtures
  edit_template 'del(.routes[] | select(.name == "frontier")
    | .backends[0].ai.groups[0].providers[0].provider.custom.providerOverride)'
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/overflow.toml: frontier: required, true or false"
  edit_template 'del(.routes[] | select(.name == "frontier") | .backends[0].ai.groups[1])'
  render
  assert_equal "one group status" "$status" 1
  assert_equal "one group stderr" "$err" \
    "hosting: classes: frontier: no class profile has a row with this alias"
}

test_a_row_whose_alias_the_template_routes_to_azure_first_is_refused() {
  use_fixtures
  edit_template '(.routes[] | select(.name == "embedding")
    | .backends[0].ai.groups[0].providers[0].provider.custom) +=
      {"providerOverride": "azure", "model": "example"}
    | del(.routes[] | select(.name == "embedding-tokenize"))'
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: classes: embedding: a class profile has a row with this alias, which the template routes to Azure first"
}

test_an_azure_first_alias_holds_two_groups_of_one_provider_and_names_its_deployment() {
  use_fixtures
  edit_template '(.routes[] | select(.name == "frontier") | .backends[0].ai.groups) |=
    (. + [{"providers": [{"name": "third"}]}] | del(.[0].providers[0].provider.custom.model))'
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/config.template.yaml: frontier: an Azure-first alias has two groups at most, each of one provider
hosting: compose/torii/config.template.yaml: frontier: an Azure-first alias names its deployment, the provider's model"
}

test_an_azure_first_alias_with_no_row_behind_it_renders() {
  use_fixtures
  edit_template 'del(.routes[] | select(.name == "frontier") | .backends[0].ai.groups[1])'
  render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal groups "$(route frontier '[.backends[0].ai.groups[].providers[].name] | join(" ")')" \
    frontier-azure
}

test_a_row_behind_an_azure_first_alias_names_a_row_alias_as_its_host_and_model() {
  local host model
  for host in frontier gb10-1 ''; do
    use_fixtures
    if [[ -n $host ]]; then
      edit_template "(.routes[] | select(.name == \"frontier\")
        | .backends[0].ai.groups[1].providers[0].hostOverride) = \"$host\""
    else
      edit_template 'del(.routes[] | select(.name == "frontier")
        | .backends[0].ai.groups[1].providers[0].hostOverride)'
    fi
    render
    assert_equal "$host status" "$status" 1
    assert_equal "$host stdout" "$out" ""
    assert_equal "$host stderr" "$err" "hosting: compose/torii/config.template.yaml: frontier: the row behind an Azure-first alias names its alias as its host, one of agent, vision, audio, embedding"
    rm -rf "$tmp/torii"
  done
  for model in vision ''; do
    use_fixtures
    edit_template "(.routes[] | select(.name == \"frontier\")
      | .backends[0].ai.groups[1].providers[0].provider.custom.model) = \"$model\""
    render
    assert_equal "$model status" "$status" 1
    assert_equal "$model stderr" "$err" "hosting: compose/torii/config.template.yaml: frontier: the row behind an Azure-first alias names its alias as its model"
    rm -rf "$tmp/torii"
  done
}

test_a_host_backend_naming_an_alias_with_no_row_is_refused() {
  use_fixtures
  edit_template '.routes += [{"name": "frontier-tokenize", "backends": [{"host": "frontier"}]}]'
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: compose/torii/config.template.yaml: frontier-tokenize: a host backend names an alias with a row, and frontier has none"
}

test_an_invalid_class_profile_is_refused() {
  use_fixtures
  mkdir -p "$tmp/classes/gb10" "$tmp/classes/strix-halo"
  cp "$fixture_classes/gb10/profile.toml" "$tmp/classes/gb10/"
  cp "$repo/tests/profiles/fraction-over-one.toml" "$tmp/classes/strix-halo/profile.toml"
  HOSTING_PROFILES=$tmp/classes
  render
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_equal stderr "$err" "hosting: classes/strix-halo/profile.toml: rows[0].fraction: 1.2 is over 1"
}

test_a_config_that_validates_is_renamed_into_place_readable_by_the_image_user() {
  use_fixtures
  write_keys
  write_stub docker
  write_stub tailscale 'echo 192.0.2.20'
  run hosting_gateway_render_in_place
  assert_equal status "$status" 0
  assert_equal config "$(<"$HOSTING_GATEWAY/config.yaml")" "$(hosting_gateway_render)"
  assert_equal mode "$(stat -c %a "$HOSTING_GATEWAY/config.yaml")" 644
  assert_equal copies "$(find "$HOSTING_GATEWAY" -name 'config.yaml.*')" ""
  assert_contains docker "$(calls)" "docker run --rm --network none --volume $HOSTING_GATEWAY:/config:ro"
  assert_contains docker "$(calls)" ":/run/secrets/azure-foundry-key:ro --env AZURE_FOUNDRY_ACCOUNT=validate cr.agentgateway.dev/agentgateway:v"
  assert_contains docker "$(calls)" " -f /config/config.yaml."
  assert_contains docker "$(calls)" " --validate-only"
}

test_a_config_that_fails_validation_leaves_the_config_in_place() {
  use_fixtures
  echo "the config in place" >"$HOSTING_GATEWAY/config.yaml"
  write_stub docker 'echo "Error: invalid" >&2; exit 1'
  run hosting_gateway_render_in_place
  assert_equal status "$status" 1
  assert_equal stderr "$err" "Error: invalid"
  assert_equal config "$(<"$HOSTING_GATEWAY/config.yaml")" "the config in place"
  assert_equal copies "$(find "$HOSTING_GATEWAY" -name 'config.yaml.*')" ""
}

test_a_render_refusal_never_reaches_validation() {
  use_fixtures
  echo 'agent = 1' >"$HOSTING_GATEWAY/overflow.toml"
  write_stub docker
  run hosting_gateway_render_in_place
  assert_equal status "$status" 1
  assert_equal docker "$(calls)" ""
  assert_equal config "$([[ -e $HOSTING_GATEWAY/config.yaml ]] && echo present)" ""
  assert_equal copies "$(find "$HOSTING_GATEWAY" -name 'config.yaml.*')" ""
}

run_tests
