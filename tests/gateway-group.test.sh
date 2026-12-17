#!/usr/bin/env bash
# Tests for the hosting gateway group (bin/hosting-gateway-*) and what a deployment sources from
# lib/gateway.sh, run on a copy of the clone's gateway directory, with docker and fnox stubbed:
# render puts a config in place only once it validates, on a host of any class and with no address
# lookup; validate changes nothing; a missing secret is refused by name; and the UI's password
# hashes to bcrypt off every command line.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/hosting.sh
source "$repo/lib/hosting.sh"

in_place="the config in place"

# Readies a copy of the gateway's directory with no rendered config, on a host of no class, with
# docker and tailscale stubbed: docker's validation fails when HOSTING_TEST_INVALID is set.
ready() {
  cp -R "$repo/gateway" "$clone/"
  config=$clone/gateway/config.yaml
  rm -f "$config"
  unset HOSTING_CLASS HOSTING_TEST_INVALID
  write_stub tailscale
  # shellcheck disable=SC2016 # The stub expands the variable.
  write_stub docker 'if [[ -n ${HOSTING_TEST_INVALID:-} ]]; then echo "Error: invalid" >&2; exit 1; fi'
}

test_render_puts_a_validated_config_in_place_and_looks_up_no_address() {
  ready
  run_hosting gateway render
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal stdout "$out" "rendered $config"
  assert_contains config "$(<"$config")" "hostOverride: gb10-1:"
  assert_equal "the UI's login" "$(hosting_yq '.ui.policies.basicAuth.mode' "$config")" strict
  assert_equal "commands run" "$(calls | cut -d ' ' -f 1-2)" "docker run"
  assert_contains docker "$(calls)" " --validate-only"
}

test_render_leaves_the_config_in_place_when_validation_fails() {
  ready
  echo "$in_place" >"$config"
  export HOSTING_TEST_INVALID=1
  run_hosting gateway render
  assert_equal status "$status" 1
  assert_equal stderr "$err" "Error: invalid"
  assert_equal config "$(<"$config")" "$in_place"
  assert_equal copies "$(find "$clone/gateway" -name 'config.yaml.*')" ""
}

test_validate_checks_the_rendered_config_and_changes_nothing() {
  ready
  echo "ui: {}" >"$config"
  run_hosting gateway validate
  assert_equal status "$status" 0
  assert_equal stdout "$out" "$config is valid"
  assert_contains docker "$(calls)" \
    "docker run --rm --network none --volume $clone/gateway:/config:ro"
  assert_equal config "$(<"$config")" "ui: {}"
  export HOSTING_TEST_INVALID=1
  run_hosting gateway validate
  assert_equal "invalid status" "$status" 1
  assert_equal "invalid stderr" "$err" "Error: invalid"
}

test_validate_refuses_without_a_rendered_config() {
  ready
  run_hosting gateway validate
  assert_equal status "$status" 1
  assert_equal stderr "$err" "hosting: $config is missing; hosting gateway render writes it"
  assert_equal calls "$(calls)" ""
}

test_each_verb_refuses_an_argument() {
  local verb
  ready
  for verb in render validate; do
    run_hosting gateway "$verb" now
    assert_equal "$verb status" "$status" 2
    assert_contains "$verb stderr" "$err" "gateway $verb takes no argument"
  done
  assert_equal calls "$(calls)" ""
}

test_a_secret_is_printed_and_a_missing_one_refused_by_name() {
  write_stub fnox 'echo fixture-value'
  run hosting_gateway_secret AZURE_FOUNDRY_ACCOUNT
  assert_equal status "$status" 0
  assert_equal stdout "$out" fixture-value
  write_stub fnox 'exit 1'
  run hosting_gateway_secret AZURE_FOUNDRY_KEY
  assert_equal "missing status" "$status" 1
  assert_equal "missing stdout" "$out" ""
  assert_contains "missing stderr" "$err" "hosting: fnox gives no AZURE_FOUNDRY_KEY"
}

test_the_password_hash_is_bcrypt_another_tool_agrees_with() {
  # shellcheck disable=SC2016 # The dollar signs are the hash's.
  local hash='$2b$10$9JZywBNkuaJiLLBaMuhl4.6CpXfAt2I17kpSRRxA8E529mPSDXkja'
  assert_equal "the right password" "$(hosting_gateway_crypt fixture-ui-password "$hash")" "$hash"
  [[ $(hosting_gateway_crypt another "$hash") != "$hash" ]] || fail "a wrong password matched"
}

run_tests
