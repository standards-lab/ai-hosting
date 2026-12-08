#!/usr/bin/env bash
# Tests for the hosting key group (bin/hosting-key-*, lib/key.sh), run on a copy of the clone's
# compose project and a temporary consumer repository, with fnox stubbed to log its arguments and
# keep what it reads on stdin: issue writes the hash of the key fnox received, with its class and
# aliases, under the variable given, and the key reaches no fnox argument, output, or file but
# fnox's stdin; each refusal comes before any effect; rotate replaces the hash and keeps the
# aliases; revoke deletes exactly its consumer's entry; list names the consumers; and the render
# carries an issued key's hash and aliases.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/hosting.sh
source "$repo/lib/hosting.sh"

# Readies a copy of the compose project with an empty key list and a consumer repository, consumer,
# an age provider and no AI_GATEWAY_TOKEN, with fnox stubbed to keep its stdin in fnox-stdin.
ready() {
  cp -R "$repo/compose.yml" "$repo/compose" "$clone/"
  keys=$clone/compose/torii/keys.toml
  grep '^#' "$repo/compose/torii/keys.toml" >"$keys"
  consumer=$tmp/consumer
  mkdir -p "$consumer"
  cat >"$consumer/fnox.toml" <<'EOF'
root = true

[providers.age]
type = "age"

[providers.age.recipients]
laptop = "age1e264848005cx7h3cpzhlqcy0w5xq45gcmq7schraf7f53u5rlfqsjgpx0g"
EOF
  write_stub fnox "cat >$(printf %q "$tmp/fnox-stdin")"
}

# Prints the key the fnox stub last received on stdin.
received() {
  cat "$tmp/fnox-stdin"
}

# Prints the SHA-256 hash of the key given, as lowercase hex.
hash_of() {
  printf %s "$1" | sha256sum | cut -d ' ' -f 1
}

# Adds the variable given, with its own description, to the consumer's fnox.toml.
hold() {
  printf '\n[secrets]\n%s = { provider = "age", value = "x", description = "Its own." }\n' "$1" \
    >>"$consumer/fnox.toml"
}

# Prints the key list's entries as "consumer class aliases sha256" lines, the aliases joined by
# commas.
entries() {
  hosting_yq -p toml -o json '.' "$keys" |
    jq -r '(.keys // [])[] | "\(.consumer) \(.class) \(.aliases | join(",")) \(.sha256)"'
}

# Fails unless the command just run refused, exiting nonzero with the message given on stderr,
# with no fnox call and the key list as the copy at the path given holds it:
# assert_refused <message> <key list copy>.
assert_refused() {
  [[ $status != 0 ]] || fail "status: got 0, want nonzero"
  assert_contains stderr "$err" "$1"
  assert_equal calls "$(calls)" ""
  cmp -s "$keys" "$2" || fail "the key list changed"
}

test_issue_writes_the_hash_of_the_key_fnox_received_its_class_and_its_aliases() {
  local key
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_equal status "$status" 0
  assert_contains stdout "$out" "issued mikoshi its interactive key"
  key=$(received)
  [[ $key =~ ^[0-9a-f]{64}$ ]] || fail "the key is not 64 lowercase hex digits"
  assert_equal entries "$(entries)" "mikoshi interactive agent,embedding $(hash_of "$key")"
  assert_contains "fnox call" "$(calls)" \
    "fnox -c $consumer/fnox.toml set --provider age --description The ai-hosting model gateway's"
  assert_contains "fnox call" "$(calls)" " AI_GATEWAY_TOKEN"
  assert_contains "key list header" "$(head -n 1 "$keys")" "# The gateway's consumer keys"
}

test_issue_keeps_the_key_off_fnox_arguments_the_output_and_every_file() {
  local key file
  ready
  run_hosting key issue mikoshi bulk "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_equal status "$status" 0
  key=$(received)
  if [[ -z $key ]]; then
    fail "fnox received no key"
    return
  fi
  [[ $(calls) != *"$key"* ]] || fail "the key is in a fnox call's arguments"
  [[ $out != *"$key"* ]] || fail "the key is in stdout"
  [[ $err != *"$key"* ]] || fail "the key is in stderr"
  while IFS= read -r file; do
    [[ $file == "$tmp/fnox-stdin" ]] || fail "the key is in $file"
  done < <(grep -rlF -- "$key" "$tmp")
}

test_rotate_gives_no_description_when_the_variable_has_one() {
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  hold AI_GATEWAY_TOKEN
  rm -f "$tmp/calls"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN --rotate
  assert_equal status "$status" 0
  assert_equal "fnox call" "$(calls)" \
    "fnox -c $consumer/fnox.toml set --provider age AI_GATEWAY_TOKEN"
}

test_issue_writes_the_variable_given_and_no_other() {
  ready
  hold AI_GATEWAY_TOKEN
  run_hosting key issue mikoshi interactive "$consumer" --aliases agent --variable TORII_KEY
  assert_equal status "$status" 0
  assert_contains "fnox call" "$(calls)" "fnox -c $consumer/fnox.toml set --provider age "
  assert_equal "fnox call's variable" "$(calls | awk '{ print $NF }')" TORII_KEY
  assert_contains stdout "$out" "$consumer/fnox.toml as TORII_KEY"
}

test_issue_refuses_a_name_no_environment_variable_has_before_any_effect() {
  local name
  ready
  cp "$keys" "$tmp/keys.before"
  for name in 1TOKEN AI-GATEWAY-TOKEN 'A B' --rotate; do
    run_hosting key issue mikoshi interactive "$consumer" --variable "$name" --aliases agent
    assert_refused "variable '$name' is not letters, digits, and underscores" "$tmp/keys.before"
  done
}

test_issue_refuses_an_alias_the_template_does_not_route_before_any_effect() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,speech
  assert_refused 'key issue: aliases[1]: "speech" is none of agent, vision, audio, embedding, frontier' \
    "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,
  assert_refused 'key issue: aliases[1]: "" is none of agent, vision, audio, embedding, frontier' \
    "$tmp/keys.before"
}

test_issue_refuses_a_bad_consumer_name_before_any_effect() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue Mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "consumer 'Mikoshi' is not lowercase letters" "$tmp/keys.before"
}

test_issue_refuses_an_unknown_class_before_any_effect() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi urgent "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "class 'urgent' is none of interactive bulk" "$tmp/keys.before"
}

test_issue_refuses_a_repository_with_no_fnox_file_before_any_effect() {
  ready
  rm "$consumer/fnox.toml"
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "$consumer/fnox.toml is missing" "$tmp/keys.before"
}

test_issue_refuses_a_fnox_file_with_no_age_provider_before_any_effect() {
  ready
  echo 'root = true' >"$consumer/fnox.toml"
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "is no fnox config with exactly one age provider" "$tmp/keys.before"
}

test_issue_refuses_an_invalid_key_list_before_any_effect() {
  ready
  printf '\n[[keys]]\nconsumer = "batch"\nclass = "bulk"\naliases = ["agent"]\nsha256 = "short"\n' >>"$keys"
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "keys.toml: keys[0].sha256" "$tmp/keys.before"
}

test_issue_refuses_a_consumer_already_holding_a_key_without_rotate() {
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  rm -f "$tmp/calls"
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "mikoshi already holds a key; --rotate replaces it" "$tmp/keys.before"
}

test_issue_refuses_a_variable_the_fnox_file_already_holds_before_any_effect() {
  ready
  hold AI_GATEWAY_TOKEN
  cp "$keys" "$tmp/keys.before"
  cp "$consumer/fnox.toml" "$tmp/fnox.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  assert_refused "$consumer/fnox.toml already holds AI_GATEWAY_TOKEN" "$tmp/keys.before"
  assert_contains stderr "$err" "fnox -c $consumer/fnox.toml remove AI_GATEWAY_TOKEN"
  cmp -s "$consumer/fnox.toml" "$tmp/fnox.before" || fail "the fnox.toml changed"
}

test_rotate_refuses_a_consumer_holding_no_key() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN --rotate
  assert_refused "mikoshi holds no key to rotate" "$tmp/keys.before"
}

test_rotate_refuses_a_variable_the_fnox_file_does_not_hold() {
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN --aliases agent
  hold AI_GATEWAY_TOKEN
  rm -f "$tmp/calls"
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKN --rotate
  assert_refused "$consumer/fnox.toml holds no AI_GATEWAY_TOKN to rotate" "$tmp/keys.before"
}

test_rotate_replaces_the_hash_and_class_and_keeps_the_aliases() {
  local first second
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  first=$(received)
  hold AI_GATEWAY_TOKEN
  run_hosting key issue mikoshi bulk "$consumer" --variable AI_GATEWAY_TOKEN --rotate
  assert_equal status "$status" 0
  second=$(received)
  [[ $first != "$second" ]] || fail "the rotated key is the first one"
  assert_equal entries "$(entries)" "mikoshi bulk agent,embedding $(hash_of "$second")"
}

test_revoke_removes_exactly_that_entry() {
  local athena
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  run_hosting key issue athena bulk "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases vision,audio
  athena=$(hash_of "$(received)")
  run_hosting key issue pi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  run_hosting key revoke mikoshi
  assert_equal status "$status" 0
  assert_equal entries "$(entries | cut -d ' ' -f 1-3)" \
    $'athena bulk vision,audio\npi interactive agent,embedding'
  assert_contains "athena's hash" "$(entries)" "athena bulk vision,audio $athena"
  assert_contains "key list header" "$(head -n 1 "$keys")" "# The gateway's consumer keys"
}

test_revoke_refuses_a_consumer_holding_no_key() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key revoke mikoshi
  assert_refused "mikoshi holds no key" "$tmp/keys.before"
}

test_revoking_the_last_key_leaves_the_header_alone() {
  ready
  cp "$keys" "$tmp/keys.before"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  run_hosting key revoke mikoshi
  assert_equal status "$status" 0
  cmp -s "$keys" "$tmp/keys.before" || fail "the key list is not as it was before the issue"
}

test_list_names_each_consumer_with_its_class_and_aliases() {
  ready
  run_hosting key list
  assert_equal status "$status" 0
  assert_equal "empty list" "$out" "no consumer holds a key; hosting key issue issues one"
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  run_hosting key issue batch bulk "$consumer" --variable AI_GATEWAY_TOKEN --aliases vision
  run_hosting key list
  assert_equal status "$status" 0
  assert_equal list "$(tr -s ' ' <<<"$out")" "CONSUMER CLASS ALIASES
mikoshi interactive agent,embedding
batch bulk vision"
}

# Fails unless key issue, given mikoshi, interactive, the consumer's repository, and the options
# given, exits 2 with the message given and its usage: assert_usage <message> [option]...
assert_usage() {
  run_hosting key issue mikoshi interactive "$consumer" "${@:2}"
  assert_equal status "$status" 2
  assert_contains stderr "$err" "$1"
  assert_contains stderr "$err" "usage: hosting key issue <consumer> <class> <repository> --variable <name> (--aliases <alias>[,<alias>...] | --rotate)"
}

test_issue_has_no_default_variable_or_aliases() {
  ready
  cp "$keys" "$tmp/keys.before"
  assert_usage "key issue needs --variable" --aliases agent
  assert_usage "key issue needs --variable" --rotate
  assert_usage "key issue needs --aliases" --variable AI_GATEWAY_TOKEN
  assert_usage "key issue's --aliases takes a value" --variable AI_GATEWAY_TOKEN --aliases
  assert_usage "key issue's --aliases takes a value" --variable AI_GATEWAY_TOKEN --aliases ''
  assert_usage "key issue's --variable takes a value" --aliases agent --variable
  assert_usage "key issue --rotate keeps the key's aliases" --variable AI_GATEWAY_TOKEN \
    --aliases agent --rotate
  assert_equal calls "$(calls)" ""
  cmp -s "$keys" "$tmp/keys.before" || fail "the key list changed"
}

test_usage_errors() {
  ready
  run_hosting key issue mikoshi interactive
  assert_equal status "$status" 2
  assert_contains stderr "$err" "key issue takes a consumer, a class, and the consumer's repository"
  assert_usage "key issue takes no option --force" --force
  run_hosting key revoke
  assert_equal status "$status" 2
  run_hosting key list mikoshi
  assert_equal status "$status" 2
  assert_equal calls "$(calls)" ""
}

test_the_render_carries_an_issued_key_hash_and_aliases() {
  local key config
  ready
  run_hosting key issue mikoshi interactive "$consumer" --variable AI_GATEWAY_TOKEN \
    --aliases agent,embedding
  key=$(received)
  local HOSTING_GATEWAY=$clone/compose/torii
  local HOSTING_PROFILES=$repo/tests/gateway/classes
  run hosting_gateway_render
  assert_equal status "$status" 0
  config=$(hosting_yq -o json '.' <<<"$out")
  assert_equal keys "$(jq -r '.gateways.consumer.apiKey.keys[]
    | "\(.metadata.name) \(.metadata.class) \(.metadata.aliases | join(",")) \(.keyHash)"' <<<"$config")" \
    "mikoshi interactive agent,embedding sha256:$(hash_of "$key")"
}

run_tests
