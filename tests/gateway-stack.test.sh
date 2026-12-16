#!/usr/bin/env bash
# Tests for the hosting gateway group (bin/hosting-gateway-*, lib/gateway.sh), run on a copy of the
# clone's compose project and class profiles, with docker, fnox, and tailscale stubbed to log their
# calls, docker answering from a fake stack and validating every config, and curl answering as
# Torii: each verb refuses a host that isn't gb10 before any docker call, render puts the config
# and the addresses in place only once both are good and commits no address, up keeps the Foundry
# key and the UIs' passwords off every command line and out of compose's environment and applies a
# changed password, down, reset, and status act on the stack as they say, and smoke names each
# failing step and keeps the bulk key off every command line and out of its output.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/hosting.sh
source "$repo/lib/hosting.sh"

foundry_key=fixture-foundry-key
foundry_account=fixture-account
bulk_key=fixture-bulk-key
ui_password=fixture-ui-password
grafana_password=fixture-grafana-password
# shellcheck disable=SC2016 # The dollar signs are the hash's.
ui_password_hash='$2b$10$9JZywBNkuaJiLLBaMuhl4.6CpXfAt2I17kpSRRxA8E529mPSDXkja'
rendered_config="ui: {policies: {basicAuth: {htpasswd: {file: /run/torii-ui/htpasswd}}}}"

# Readies a gb10 host named gb10-2 holding a copy of the compose project, with docker, fnox, and
# tailscale stubbed: tailscale gives this host 192.0.2.10 and each other row host its own address,
# and fails for any host HOSTING_TEST_OFFLINE names; fnox gives the fixture secrets (give_secrets);
# docker compose answers ps from the fake stack and exec from the fake request log and Mimir, and
# docker run, the validation, fails when HOSTING_TEST_INVALID is set.
ready_host() {
  cp -R "$repo/compose.yml" "$repo/compose" "$clone/"
  rm -f "$clone/compose/torii/config.yaml"
  state=$clone/.state/gateway
  export HOSTING_CLASS=gb10 HOSTNAME=gb10-2 HOSTING_TEST_DOCKER=$tmp/docker
  unset HOSTING_TEST_INVALID HOSTING_TEST_OFFLINE
  mkdir -p "$HOSTING_TEST_DOCKER"
  write_stub docker "$(
    cat <<'EOF'
case $1 in
  compose)
    [[ " $* " != *" up "* ]] || env >"$HOSTING_TEST_DOCKER/up-env"
    if [[ $* == *" exec -T postgres psql "* ]]; then
      cat "$HOSTING_TEST_DOCKER/log"
    elif [[ $* == *" exec -T grafana curl "* ]]; then
      cat "$HOSTING_TEST_DOCKER/mimir"
    elif [[ $* == *"ps --all --quiet torii grafana" ]]; then
      cat "$HOSTING_TEST_DOCKER/id" 2>/dev/null || true
    elif [[ $* == *"ps --all --format"* ]]; then
      cat "$HOSTING_TEST_DOCKER/ps" 2>/dev/null || true
    fi
    ;;
  container) cat "$HOSTING_TEST_DOCKER/inspect" ;;
  run)
    if [[ -n ${HOSTING_TEST_INVALID:-} ]]; then
      echo "Error: invalid" >&2
      exit 1
    fi
    ;;
esac
EOF
  )"
  write_stub tailscale "$(
    cat <<'EOF'
case ${3:-} in
  '') echo 192.0.2.10 ;;
  "${HOSTING_TEST_OFFLINE:-}") exit 1 ;;
  gb10-1) echo 192.0.2.11 ;;
  gb10-2) echo 192.0.2.10 ;;
  framework-1) echo 192.0.2.12 ;;
  framework-2) echo 192.0.2.13 ;;
  *) exit 1 ;;
esac
EOF
  )"
  give_secrets
}

# Stubs fnox to give every secret its fixture value, except the one named, if any.
give_secrets() {
  write_stub fnox "$(
    cat <<EOF
case \${4:-} in
  ${1:-none}) exit 1 ;;
  AZURE_FOUNDRY_KEY) echo $foundry_key ;;
  AZURE_FOUNDRY_ACCOUNT) echo $foundry_account ;;
  AI_GATEWAY_TOKEN) echo $bulk_key ;;
  GATEWAY_UI_PASSWORD) echo $ui_password ;;
  GRAFANA_ADMIN_PASSWORD) echo $grafana_password ;;
  *) exit 1 ;;
esac
EOF
  )"
}

# Writes what a render leaves: the config, the compose override, and the env file.
rendered() {
  mkdir -p "$state"
  echo "$rendered_config" >"$clone/compose/torii/config.yaml"
  echo "the override" >"$state/compose.override.yml"
  echo "GATEWAY_ADDRESS=192.0.2.10" >"$state/compose.env"
}

# Sets the fake stack: one tab-separated ps line a container given, as
# <service> <name> <state> <status>, and the inspect of Torii and Grafana, each running with the
# count of networks given: stack <torii networks> <grafana networks>
# [<service> <name> <state> <status>]...
stack() {
  local networks=("$1" "$2")
  shift 2
  while (($# >= 4)); do
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$HOSTING_TEST_DOCKER/ps"
    shift 4
  done
  printf '%s\n' 0123456789abcdef fedcba9876543210 >"$HOSTING_TEST_DOCKER/id"
  jq -n --argjson torii "${networks[0]}" --argjson grafana "${networks[1]}" '
    def container($id; $service; $networks; $ports):
      ($ports | with_entries(.value = [{HostIp: "192.0.2.10", HostPort: .value}])) as $bound
      | {Id: $id, Name: "/gateway-\($service)-1", State: {Status: "running"},
         Config: {Labels: {"com.docker.compose.service": $service}},
         HostConfig: {PortBindings: $bound},
         NetworkSettings: {Ports: $bound,
           Networks: (if $networks == 0 then {} else {gateway_default: {}} end)}};
    [container("0123456789abcdef"; "torii"; $torii; {"3000/tcp": "3000", "3001/tcp": "3001"}),
     container("fedcba9876543210"; "grafana"; $grafana; {"3000/tcp": "3002"})]' \
    >"$HOSTING_TEST_DOCKER/inspect"
}

docker_calls() {
  calls | grep '^docker' || true
}

compose_call() {
  echo "docker compose --file $clone/compose.yml --file $state/compose.override.yml" \
    "--env-file $state/compose.env $*"
}

test_every_verb_refuses_a_host_that_isnt_gb10_before_docker() {
  local verb
  ready_host
  rendered
  for verb in render validate up down reset status smoke; do
    HOSTING_CLASS=strix-halo run_hosting gateway "$verb"
    assert_equal "$verb status" "$status" 1
    assert_equal "$verb stderr" "$err" \
      "hosting: the gateway's stack runs on gb10-2, a gb10 host, and this host is strix-halo"
  done
  unset HOSTING_CLASS
  run_hosting gateway status
  assert_equal "unknown class status" "$status" 1
  assert_contains "unknown class stderr" "$err" "this host is no known class"
  assert_equal calls "$(calls)" ""
}

test_render_puts_the_config_override_and_env_file_in_place() {
  ready_host
  run_hosting gateway render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal stdout "$out" "rendered $clone/compose/torii/config.yaml;\
 hosting gateway up starts the stack on it"
  assert_contains config "$(<"$clone/compose/torii/config.yaml")" "hostOverride: gb10-1:"
  assert_equal "the UI's login" "$(hosting_yq '.ui.policies.basicAuth.mode' \
    "$clone/compose/torii/config.yaml")" strict
  assert_contains docker "$(docker_calls)" " --validate-only"
  assert_equal hosts "$(hosting_yq -o json '.services.torii.extra_hosts' \
    "$state/compose.override.yml" | jq -r 'to_entries[] | "\(.key) \(.value)"')" \
    "framework-1 192.0.2.12
framework-2 192.0.2.13
gb10-1 192.0.2.11
gb10-2 192.0.2.10"
  assert_equal env "$(<"$state/compose.env")" "GATEWAY_ADDRESS=192.0.2.10"
  assert_equal "state mode" "$(stat -c %a "$state")" 700
  assert_equal "lookups" "$(calls | grep '^tailscale')" "tailscale ip -4
tailscale ip -4 framework-1
tailscale ip -4 framework-2
tailscale ip -4 gb10-1"
}

test_render_commits_no_address() {
  ready_host
  run_hosting gateway render
  assert_equal status "$status" 0
  [[ $out$err != *192.0.2.* ]] || fail "render printed an address"
  assert_equal "files outside .state" \
    "$(grep -rl '192\.0\.2\.' "$clone" --exclude-dir=.state || true)" ""
}

test_render_leaves_everything_in_place_when_validation_fails() {
  ready_host
  rendered
  export HOSTING_TEST_INVALID=1
  run_hosting gateway render
  assert_equal status "$status" 1
  assert_equal stderr "$err" "Error: invalid"
  assert_equal config "$(<"$clone/compose/torii/config.yaml")" "$rendered_config"
  assert_equal override "$(<"$state/compose.override.yml")" "the override"
  assert_equal copies "$(find "$clone/compose/torii" -name 'config.yaml.*')" ""
  assert_equal state "$(find "$state" -type f -printf '%f\n' | sort)" "compose.env
compose.override.yml"
}

test_render_leaves_everything_in_place_when_a_row_host_has_no_address() {
  ready_host
  export HOSTING_TEST_OFFLINE=framework-1
  run_hosting gateway render
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: tailscale ip -4 framework-1 gives no tailnet IPv4 address\
 for framework-1, a row host the gateway's config names; is it on the tailnet?"
  assert_equal config "$([[ -e $clone/compose/torii/config.yaml ]] && echo present)" ""
  assert_equal override "$(find "$state" -type f 2>/dev/null)" ""
  assert_equal copies "$(find "$clone/compose/torii" -name 'config.yaml.*')" ""
}

test_render_refuses_a_host_with_no_tailnet_address_before_docker() {
  ready_host
  write_stub tailscale 'exit 1'
  run_hosting gateway render
  assert_equal status "$status" 1
  assert_contains stderr "$err" "gives this host no tailnet IPv4 address"
  assert_equal docker "$(docker_calls)" ""
}

test_validate_checks_the_rendered_config_and_changes_nothing() {
  ready_host
  rendered
  run_hosting gateway validate
  assert_equal status "$status" 0
  assert_contains docker "$(docker_calls)" \
    "docker run --rm --network none --volume $clone/compose/torii:/config:ro"
  assert_contains docker "$(docker_calls)" " -f /config/config.yaml --validate-only"
  assert_equal config "$(<"$clone/compose/torii/config.yaml")" "$rendered_config"
  export HOSTING_TEST_INVALID=1
  run_hosting gateway validate
  assert_equal "invalid status" "$status" 1
  assert_equal "invalid stderr" "$err" "Error: invalid"
}

test_validate_refuses_without_a_rendered_config() {
  ready_host
  run_hosting gateway validate
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: $clone/compose/torii/config.yaml is missing;\
 hosting gateway render writes it"
  assert_equal docker "$(docker_calls)" ""
}

test_up_refuses_without_a_rendered_config() {
  ready_host
  run_hosting gateway up
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: $clone/compose/torii/config.yaml is missing;\
 hosting gateway render writes it"
  assert_equal calls "$(calls)" ""
  assert_equal secret "$(find "$clone" -name azure-foundry-key)" ""
}

test_up_writes_the_key_file_and_starts_the_stack_with_the_account() {
  local secret
  ready_host
  rendered
  write_stub perl "exec $(type -P perl) \"\$@\""
  run_hosting gateway up
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal "key file" "$(<"$state/azure-foundry-key")" "$foundry_key"
  assert_equal "key mode" "$(stat -c %a "$state/azure-foundry-key")" 644
  assert_equal "state mode" "$(stat -c %a "$state")" 700
  assert_equal docker "$(docker_calls)" "$(compose_call up --detach --wait --build)"
  assert_contains calls "$(calls)" "perl "
  assert_contains env "$(<"$HOSTING_TEST_DOCKER/up-env")" "AZURE_FOUNDRY_ACCOUNT=$foundry_account"
  assert_contains env "$(<"$HOSTING_TEST_DOCKER/up-env")" "BUILDX_NO_DEFAULT_ATTESTATIONS=1"
  for secret in "$foundry_key" "$ui_password" "$grafana_password"; do
    [[ $(calls) != *"$secret"* ]] || fail "$secret is on a command line"
    [[ $(<"$HOSTING_TEST_DOCKER/up-env") != *"$secret"* ]] ||
      fail "$secret is in compose's environment"
    [[ $out$err != *"$secret"* ]] || fail "up printed $secret"
  done
}

# Succeeds when the password file up wrote for Torii's UI holds admin under the password given.
ui_accepts() {
  local line hash
  line=$(<"$state/torii-ui/htpasswd")
  hash=${line#admin:}
  [[ $line == admin:\$2b\$* && $(hosting_gateway_crypt "$1" "$hash") == "$hash" ]]
}

# Prints the stamp of Grafana's password that up last gave compose.
stamp() {
  sed -n 's/^GRAFANA_ADMIN_PASSWORD_STAMP=//p' "$HOSTING_TEST_DOCKER/up-env"
}

test_up_writes_each_uis_password() {
  ready_host
  rendered
  run_hosting gateway up
  assert_equal status "$status" 0
  ui_accepts "$ui_password" || fail "Torii's password file doesn't take the password"
  ! ui_accepts another || fail "Torii's password file takes another password"
  assert_equal "htpasswd mode" "$(stat -c %a "$state/torii-ui/htpasswd")" 644
  assert_equal "htpasswd directory mode" "$(stat -c %a "$state/torii-ui")" 755
  assert_equal "Grafana's file" "$(<"$state/grafana-admin-password")" "$grafana_password"
  assert_equal "Grafana's mode" "$(stat -c %a "$state/grafana-admin-password")" 644
  assert_equal "files holding the UI password" "$(grep -rl "$ui_password" "$state")" ""
  assert_equal "leftovers" "$(find "$state" -name '*.??????')" ""
}

test_up_keeps_a_bcrypt_hash_another_tool_made_of_the_password() {
  ready_host
  rendered
  mkdir -p "$state/torii-ui"
  printf 'admin:%s' "$ui_password_hash" >"$state/torii-ui/htpasswd"
  run_hosting gateway up
  assert_equal status "$status" 0
  assert_equal htpasswd "$(<"$state/torii-ui/htpasswd")" "admin:$ui_password_hash"
}

test_up_refuses_when_perl_gives_no_bcrypt_hash() {
  ready_host
  rendered
  write_stub perl 'cat >/dev/null'
  run_hosting gateway up
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: this host's perl gives no bcrypt hash for Torii's\
 UI password"
  assert_equal docker "$(docker_calls)" ""
  assert_equal htpasswd "$(find "$state/torii-ui" -type f)" ""
}

test_up_takes_the_config_render_writes() {
  ready_host
  run_hosting gateway render
  run_hosting gateway up
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
}

test_up_leaves_an_unchanged_password_and_applies_a_changed_one() {
  local htpasswd first
  ready_host
  rendered
  run_hosting gateway up
  htpasswd=$(<"$state/torii-ui/htpasswd")
  first=$(stamp)
  [[ -n $first ]] || fail "up gives compose no stamp"
  run_hosting gateway up
  assert_equal "unchanged htpasswd" "$(<"$state/torii-ui/htpasswd")" "$htpasswd"
  assert_equal "unchanged stamp" "$(stamp)" "$first"
  ui_password=changed-ui-password grafana_password=changed-grafana-password give_secrets
  run_hosting gateway up
  assert_equal status "$status" 0
  ui_accepts changed-ui-password || fail "Torii's password file doesn't take the new password"
  ! ui_accepts "$ui_password" || fail "Torii's password file still takes the old password"
  assert_equal "Grafana's file" "$(<"$state/grafana-admin-password")" changed-grafana-password
  [[ $(stamp) != "$first" ]] || fail "Grafana's changed password keeps its stamp"
}

test_up_refuses_when_a_password_is_missing() {
  local name
  ready_host
  rendered
  for name in GATEWAY_UI_PASSWORD GRAFANA_ADMIN_PASSWORD; do
    give_secrets "$name"
    run_hosting gateway up
    assert_equal "$name status" "$status" 1
    assert_contains "$name stderr" "$err" "hosting: fnox gives no $name from $clone/fnox.toml"
  done
  assert_equal docker "$(docker_calls)" ""
  assert_equal state "$(find "$state" -type f -printf '%f\n' | sort)" "compose.env
compose.override.yml"
}

test_up_refuses_a_config_rendered_without_the_uis_login() {
  ready_host
  rendered
  echo "ui: {gateways: ui}" >"$clone/compose/torii/config.yaml"
  run_hosting gateway up
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: $clone/compose/torii/config.yaml puts no login on Torii's\
 UI; hosting gateway render writes it"
  assert_equal calls "$(calls)" ""
}

# Prints where the stack's compose files publish each port, as <address>:<host port>, with
# GATEWAY_ADDRESS as the caller sets it, expanded by the shell, whose form compose's is.
published_ports() {
  local port
  hosting_yq -o json '.' "$repo"/compose/*.yml | jq -r '.services[].ports // [] | .[]' |
    while IFS= read -r port; do
      eval "port=\"$port\""
      echo "${port%:*}"
    done | sort
}

test_every_port_publishes_on_the_gateways_address_or_loopback() {
  assert_equal "with the address" "$(GATEWAY_ADDRESS=192.0.2.10 published_ports)" "192.0.2.10:3000
192.0.2.10:3001
192.0.2.10:3002"
  assert_equal "without the address" "$(unset GATEWAY_ADDRESS && published_ports)" "127.0.0.1:3000
127.0.0.1:3001
127.0.0.1:3002"
}

test_up_refuses_when_fnox_gives_no_key() {
  ready_host
  rendered
  write_stub fnox 'exit 1'
  run_hosting gateway up
  assert_equal status "$status" 1
  assert_contains stderr "$err" "hosting: fnox gives no AZURE_FOUNDRY_KEY from $clone/fnox.toml"
  assert_equal docker "$(docker_calls)" ""
  assert_equal secret "$([[ -e $state/azure-foundry-key ]] && echo present)" ""
}

test_down_keeps_the_volumes_and_reset_drops_them() {
  ready_host
  rendered
  run_hosting gateway down
  assert_equal "down status" "$status" 0
  run_hosting gateway reset
  assert_equal "reset status" "$status" 0
  assert_equal docker "$(docker_calls)" "$(compose_call down)
$(compose_call down --volumes)"
}

test_status_shows_a_running_stack() {
  ready_host
  stack 1 1 torii gateway-torii-1 running "Up 2 hours" \
    postgres gateway-postgres-1 running "Up 2 hours (healthy)"
  run_hosting gateway status
  assert_equal status "$status" 0
  assert_equal stdout "$out" "$(printf '%-16s %-30s %-10s %s\n' SERVICE CONTAINER STATE STATUS \
    torii gateway-torii-1 running "Up 2 hours" \
    postgres gateway-postgres-1 running "Up 2 hours (healthy)")"
}

test_status_flags_a_stranded_torii() {
  ready_host
  stack 0 1 torii gateway-torii-1 running "Up 2 hours"
  run_hosting gateway status
  assert_equal status "$status" 1
  assert_contains stdout "$out" "gateway-torii-1 is stranded: it is on no network, so\
 192.0.2.10:3000 is published nowhere; hosting gateway up reattaches it"
}

test_status_flags_a_stranded_grafana() {
  ready_host
  stack 1 0 torii gateway-torii-1 running "Up 2 hours" \
    grafana gateway-grafana-1 running "Up 2 hours (healthy)"
  run_hosting gateway status
  assert_equal status "$status" 1
  assert_contains stdout "$out" "gateway-grafana-1 is stranded: it is on no network, so\
 192.0.2.10:3002 is published nowhere; hosting gateway up reattaches it"
  [[ $out != *"gateway-torii-1 is stranded"* ]] || fail "status flagged Torii"
}

test_status_fails_when_grafana_is_missing() {
  ready_host
  stack 1 1 torii gateway-torii-1 running "Up 2 hours"
  sed -i 2d "$HOSTING_TEST_DOCKER/id"
  jq '.[:1]' "$HOSTING_TEST_DOCKER/inspect" >"$tmp/inspect"
  mv "$tmp/inspect" "$HOSTING_TEST_DOCKER/inspect"
  run_hosting gateway status
  assert_equal status "$status" 1
}

test_status_fails_on_a_stopped_service_or_no_stack() {
  ready_host
  stack 1 1 torii gateway-torii-1 running "Up 2 hours" \
    postgres gateway-postgres-1 exited "Exited (1) 2 minutes ago"
  run_hosting gateway status
  assert_equal "stopped status" "$status" 1
  rm "$HOSTING_TEST_DOCKER/ps" "$HOSTING_TEST_DOCKER/id"
  run_hosting gateway status
  assert_equal "empty status" "$status" 1
  assert_equal "empty stdout" "$out" "the gateway's stack has no container; hosting gateway up\
 starts it"
}

# Readies a host for the smoke: ready_host, with the bulk key's hash in place of ai-hosting's in
# the key list, the config rendered, the stack running, the request log holding a 200 for each
# alias, Mimir holding up at 1 for Torii's stats port, and the stub call log emptied; curl answers
# as Torii, 503 with an error for any alias named in $HOSTING_TEST_DOCKER/down, and logs the
# headers it reads from its standard input.
smoke_host() {
  local hash alias
  ready_host
  hash=$(printf '%s' "$bulk_key" | sha256sum | cut -d ' ' -f 1)
  sed -i "/^consumer = \"ai-hosting\"/,/^sha256/ s/^sha256 = .*/sha256 = \"$hash\"/" \
    "$clone/compose/torii/keys.toml"
  run_hosting gateway render
  assert_equal "render status" "$status" 0
  stack 1 1 torii gateway-torii-1 running "Up 2 hours"
  for alias in agent vision audio embedding frontier; do
    echo "default/$alias 200" >>"$HOSTING_TEST_DOCKER/log"
  done
  echo '{"data": {"result": [{"metric": {"instance": "torii:15020"}, "value": [0, "1"]}]}}' \
    >"$HOSTING_TEST_DOCKER/mimir"
  write_stub curl "$(
    cat <<'EOF'
cat >>"$HOSTING_TEST_DOCKER/curl-headers"
while (($#)); do
  [[ $1 == --output ]] && output=$2
  url=$1
  shift
done
path=${url#http://*/}
alias=${path%%/*}
if grep -qx "$alias" "$HOSTING_TEST_DOCKER/down" 2>/dev/null; then
  echo '{"error": {"message": "the row is down"}}' >"$output"
  printf 503
elif [[ $path == */models ]]; then
  echo "{\"data\": [{\"id\": \"$alias\"}]}" >"$output"
  printf 200
else
  echo '{}' >"$output"
  printf 200
fi
EOF
  )"
  rm -f "$tmp/calls"
}

test_smoke_passes_every_step_on_a_running_stack() {
  local alias
  smoke_host
  run_hosting gateway smoke
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal "steps" "$(wc -l <<<"$out")" 17
  assert_equal "failures" "$(grep -c '^FAIL' <<<"$out")" 0
  assert_contains stdout "$out" "pass  status: every container is running"
  for alias in agent vision audio frontier; do
    assert_contains stdout "$out" "pass  $alias /models: 200, listing $alias"
    assert_contains stdout "$out" "pass  $alias request: 200 on /v1/chat/completions"
    assert_contains stdout "$out" "pass  $alias request log: logged under ai-hosting, 200"
  done
  assert_contains stdout "$out" "pass  embedding request: 200 on /v1/embeddings"
  assert_contains stdout "$out" "pass  scrape: Mimir holds up at 1 for torii:15020"
  assert_contains curl "$(calls | grep '^curl')" \
    '"messages":[{"role":"user","content":"ping"}],"max_tokens":16} http://192.0.2.10:3000/frontier/v1/chat/completions'
  assert_contains curl "$(calls | grep '^curl')" \
    '"max_tokens":1} http://192.0.2.10:3000/agent/v1/chat/completions'
  assert_contains curl "$(calls | grep '^curl')" \
    '--data {"model":"embedding","input":"ping"} http://192.0.2.10:3000/embedding/v1/embeddings'
  assert_contains headers "$(<"$HOSTING_TEST_DOCKER/curl-headers")" \
    "Authorization: Bearer $bulk_key"
  assert_contains log "$(calls)" "WHERE agentgateway_user = 'ai-hosting' AND started_at >= '"
  [[ $(calls) != *"$bulk_key"* ]] || fail "the key is on a command line"
  [[ $out$err != *"$bulk_key"* ]] || fail "smoke printed the key"
}

test_smoke_names_a_failing_alias_and_exits_nonzero() {
  smoke_host
  echo vision >"$HOSTING_TEST_DOCKER/down"
  sed -i 's|^default/vision 200$|default/vision 503|' "$HOSTING_TEST_DOCKER/log"
  run_hosting gateway smoke
  assert_equal status "$status" 1
  assert_equal failures "$(grep '^FAIL' <<<"$out")" \
    "FAIL  vision /models: answered 503
FAIL  vision request: answered 503 on /v1/chat/completions: the row is down
FAIL  vision request log: logged under ai-hosting with 503, no 200"
  assert_contains stdout "$out" "pass  agent request: 200 on /v1/chat/completions"
}

test_smoke_fails_the_scrape_and_status_steps() {
  smoke_host
  echo '{"data": {"result": [{"metric": {"instance": "torii:15020"}, "value": [0, "0"]}]}}' \
    >"$HOSTING_TEST_DOCKER/mimir"
  sed -i 's/running\tUp 2 hours$/exited\tExited (1)/' "$HOSTING_TEST_DOCKER/ps"
  run_hosting gateway smoke
  assert_equal status "$status" 1
  assert_equal failures "$(grep '^FAIL' <<<"$out")" "FAIL  status: a container isn't running or\
 Torii or Grafana is stranded; hosting gateway status shows which
FAIL  scrape: Mimir holds no up at 1 for torii:15020"
}

test_smoke_refuses_without_the_bulk_key_before_any_request() {
  smoke_host
  write_stub fnox 'exit 1'
  run_hosting gateway smoke
  assert_equal status "$status" 1
  assert_equal stdout "$out" ""
  assert_contains stderr "$err" "hosting: fnox gives no AI_GATEWAY_TOKEN from $clone/fnox.toml"
  assert_equal calls "$(calls | grep -v '^fnox')" ""
}

test_smoke_refuses_a_key_the_config_holds_no_entry_for() {
  smoke_host
  write_stub fnox 'echo another-key'
  run_hosting gateway smoke
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: the rendered config holds no key for AI_GATEWAY_TOKEN,\
 the bulk key fnox gives"
  assert_equal calls "$(calls | grep -v '^fnox')" ""
}

test_smoke_refuses_without_a_rendered_config() {
  ready_host
  run_hosting gateway smoke
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: $clone/compose/torii/config.yaml is missing;\
 hosting gateway render writes it"
  assert_equal calls "$(calls)" ""
}

run_tests
