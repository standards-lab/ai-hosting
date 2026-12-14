#!/usr/bin/env bash
# The gateway's stack and Torii's config: the render that fills
# compose/torii/config.template.yaml with each row's port and model from the class
# profiles, each key from keys.toml, and the switches in overflow.toml; the validation of a config
# with the pinned agentgateway image; the two together, which put a config in place, with the
# compose override holding each row host's tailnet address, only once it validates; and the
# compose stack the gateway group runs on gb10-2, its secrets read from fnox; and the smoke
# that checks the running stack under the bulk key. Sourced by lib/hosting.sh. See docs/gateway.md.

# The clone's root, holding the stack's compose.yml and fnox.toml.
HOSTING_GATEWAY_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# The directory holding Torii's Dockerfile, its config template, the key list, the
# overflow switches, and the rendered config.yaml, which the gateway's compose service mounts.
HOSTING_GATEWAY=$HOSTING_GATEWAY_ROOT/compose/torii

# The gitignored directory, 0700, holding what the stack reads that the clone commits no copy of:
# the files up writes its secrets to (hosting_gateway_up), and the render's compose override and
# env file, which hold the tailnet addresses.
HOSTING_GATEWAY_STATE=$HOSTING_GATEWAY_ROOT/.state/gateway

# Runs jq with the program given, which may call lib/profile.jq's and lib/gateway.jq's
# definitions, and the remaining arguments.
hosting_gateway_jq() {
  jq -L "$(dirname "${BASH_SOURCE[0]}")" "include \"profile\"; include \"gateway\"; $1" "${@:2}"
}

# Prints each error the jq program given yields over the JSON given as
# "hosting: <name>: <key path>: <message>", and fails if it yields any:
# hosting_gateway_report <name> <json> <program> [jq arguments].
hosting_gateway_report() {
  local errors line
  errors=$(hosting_gateway_jq "$3"' | "\(.path | key_path): \(.message)"' -r "${@:4}" <<<"$2") ||
    return
  [[ -z $errors ]] && return
  while IFS= read -r line; do
    echo "hosting: $1: $line" >&2
  done <<<"$errors"
  return 1
}

# Decodes the TOML file given to JSON, printing yq's error as "hosting: <name>: <error>" and
# failing when it doesn't parse: hosting_gateway_toml <path> <name>.
hosting_gateway_toml() {
  local json
  if ! json=$(hosting_yq -p toml -o json '.' "$1" 2>&1); then
    echo "hosting: $2: ${json#Error: }" >&2
    return 1
  fi
  echo "$json"
}

# Prints Torii's config template, compose/torii/config.template.yaml, decoded to
# JSON with its anchors expanded.
hosting_gateway_template() {
  hosting_yq -o json 'explode(.)' "$HOSTING_GATEWAY/config.template.yaml"
}

# Prints the key list at the path given, compose/torii/keys.toml when none is, decoded to
# JSON, once it validates (key_errors in lib/gateway.jq) against the key classes and aliases of the
# template given, decoded to JSON (hosting_gateway_template). Prints each error as the key list's
# and fails, printing nothing, when it is invalid: hosting_gateway_keys <template> [path].
hosting_gateway_keys() {
  local name=compose/torii/keys.toml keys
  keys=$(hosting_gateway_toml "${2:-$HOSTING_GATEWAY/keys.toml}" "$name") || return
  # shellcheck disable=SC2016 # $template is jq's, bound by --argjson.
  hosting_gateway_report "$name" "$keys" \
    'key_errors($template | key_classes; $template | routed_aliases)' \
    --argjson template "$1" || return
  echo "$keys"
}

# Prints Torii's config rendered from the template, the class profiles, the key list, and
# the overflow switches, holding each key's hash and no secret. Validates every input first,
# printing each error at once: the template's routes (route_errors in lib/gateway.jq), each serving
# one alias, the one its rendered authorization rule asks the key for; each class profile
# (hosting_profile_validate); the key list (hosting_gateway_keys); the switches, one true or false
# for each alias with an Azure group behind its row; and one row for each route's alias across the
# profiles, or none for an alias the template routes to Azure alone. Fails, printing nothing, when
# any is invalid.
hosting_gateway_render() {
  local fail=0 template rows='[]' class profile name keys overflow
  hosting_yq --version >/dev/null || return
  template=$(hosting_gateway_template) || return
  hosting_gateway_report compose/torii/config.template.yaml "$template" route_errors || fail=1
  for class in "${HOSTING_CLASSES[@]}"; do
    profile=$(hosting_profile_path "$class")
    name=classes/$class/profile.toml
    if ! hosting_profile_validate "$profile" "$name"; then
      fail=1
      continue
    fi
    rows=$(hosting_yq -p toml -o json '.' "$profile" |
      jq --argjson rows "$rows" '$rows + [.rows[] | {alias, port, model}]') || return
  done
  keys=$(hosting_gateway_keys "$template") || fail=1
  name=compose/torii/overflow.toml
  if overflow=$(hosting_gateway_toml "$HOSTING_GATEWAY/overflow.toml" "$name"); then
    # shellcheck disable=SC2016 # $template is jq's, bound by --argjson.
    hosting_gateway_report "$name" "$overflow" 'overflow_errors($template | switchable)' \
      --argjson template "$template" || fail=1
  else
    fail=1
  fi
  if ((fail == 0)); then
    # shellcheck disable=SC2016 # $rows is jq's, bound by --argjson.
    hosting_gateway_report classes "$template" 'row_errors($rows)' --argjson rows "$rows" ||
      fail=1
  fi
  ((fail == 0)) || return 1
  echo "# Torii's config, rendered by lib/gateway.sh from config.template.yaml."
  echo "# See docs/gateway.md"
  # shellcheck disable=SC2016 # $rows, $keys, and $overflow are jq's, bound by --argjson.
  hosting_gateway_jq 'render($rows; $keys; $overflow)' --argjson rows "$rows" \
    --argjson keys "$keys" --argjson overflow "$overflow" <<<"$template" |
    hosting_yq -p json -o yaml '.'
}

# Prints the image Torii's Dockerfile pins.
hosting_gateway_image() {
  sed -n 's/^FROM //p' "$HOSTING_GATEWAY/Dockerfile"
}

# Validates the config at the path given with the pinned agentgateway image's --validate-only, on
# no network, changing nothing: the config's directory is mounted read-only, each file it reads
# from (a `file:` value) is an empty stand-in, and each ${VAR} it expands is set to a placeholder.
# Prints agentgateway's refusal and fails when the config is invalid.
hosting_gateway_validate() {
  local dir file json path variable options=() stand_in status
  dir=$(cd "$(dirname "$1")" && pwd) || return
  file=$(basename "$1")
  json=$(hosting_yq -o json '.' "$1") || return
  stand_in=$(mktemp) || return
  chmod 644 "$stand_in"
  while IFS= read -r path; do
    options+=(--volume "$stand_in:$path:ro")
  done < <(jq -r '[.. | objects | .file? | strings] | unique[]' <<<"$json")
  while IFS= read -r variable; do
    options+=(--env "$variable=validate")
  done < <(grep -oP '\$\{\K[A-Za-z_][A-Za-z0-9_]*(?=\})' "$1" | sort -u)
  status=0
  docker run --rm --network none --volume "$dir:/config:ro" "${options[@]}" \
    "$(hosting_gateway_image)" -f "/config/$file" --validate-only || status=$?
  rm -f "$stand_in"
  return "$status"
}

# Renders Torii's config (hosting_gateway_render) into a copy beside config.yaml, readable
# by the image's uid 65532, validates the copy (hosting_gateway_validate), writes the compose
# override and env file holding the addresses its row hosts and the gateway publish on
# (hosting_gateway_addresses, after hosting_tailnet_address), and only then renames the copy to
# config.yaml, so Torii never reads an unvalidated config. Fails, removing the copy and
# leaving config.yaml, the override, and the env file as they were, when the render, the
# validation, or an address lookup does.
hosting_gateway_render_in_place() {
  local copy
  copy=$(mktemp "$HOSTING_GATEWAY/config.yaml.XXXXXX") || return
  chmod 644 "$copy"
  if hosting_gateway_render >"$copy" && hosting_gateway_validate "$copy" &&
    hosting_gateway_addresses "$copy"; then
    mv "$copy" "$HOSTING_GATEWAY/config.yaml"
    return
  fi
  rm -f "$copy"
  return 1
}

# Refuses, before anything touches Docker, a host whose class (hosting_class) isn't gb10, the
# class of gb10-2, where the gateway's stack runs.
hosting_gateway_host() {
  hosting_class || return
  if [[ $HOSTING_CLASS != gb10 ]]; then
    echo "hosting: the gateway's stack runs on gb10-2, a gb10 host, and this host is" \
      "$HOSTING_CLASS" >&2
    return 1
  fi
}

# Prints each row host the config at the path given names, one a line, sorted: each route's
# provider hostOverride and host backend host, without its port, leaving out the Azure hosts, which
# ${AZURE_FOUNDRY_ACCOUNT} opens; frontendPolicies' telemetry hosts aren't row hosts.
hosting_gateway_hosts() {
  local json
  json=$(hosting_yq -o json '.' "$1") || return
  jq -r '[.routes[]? | .. | objects | (.hostOverride?, .host?) | strings
    | select(startswith("$") | not)
    | sub(":[0-9]+$"; "")] | unique[]' <<<"$json"
}

# Writes the stack's compose override and env file into HOSTING_GATEWAY_STATE from the config at
# the path given, after hosting_tailnet_address: the override, compose.override.yml, gives
# Torii an extra_hosts entry for each row host the config names (hosting_gateway_hosts);
# the env file, compose.env, sets GATEWAY_ADDRESS, where the consumer port and the two UIs are
# published, to this host's tailnet address. That one lookup also serves the row host this host is,
# by its short name; tailscale gives each other host's. Prints no address, and fails, writing
# neither file, when a host has none. See docs/gateway.md, "Operating the stack on gb10-2".
hosting_gateway_addresses() {
  local hosts host address entries=() override env
  hosts=$(hosting_gateway_hosts "$1") || return
  for host in $hosts; do
    address=$HOSTING_ADDRESS
    if [[ $host != "${HOSTNAME%%.*}" ]]; then
      address=$(tailscale ip -4 "$host" 2>/dev/null | head -n 1) || address=
    fi
    if [[ -z $address ]]; then
      echo "hosting: tailscale ip -4 $host gives no tailnet IPv4 address for $host, a row host" \
        "the gateway's config names; is it on the tailnet?" >&2
      return 1
    fi
    entries+=("      $host: \"$address\"")
  done
  mkdir -p "$HOSTING_GATEWAY_STATE" || return
  chmod 700 "$HOSTING_GATEWAY_STATE" || return
  override=$(mktemp "$HOSTING_GATEWAY_STATE/compose.override.yml.XXXXXX") || return
  env=$(mktemp "$HOSTING_GATEWAY_STATE/compose.env.XXXXXX") || return
  {
    echo "# The gateway's compose override, written by hosting gateway render: each row host's"
    echo "# tailnet address. See docs/gateway.md"
    echo "services:"
    echo "  torii:"
    if ((${#entries[@]})); then
      echo "    extra_hosts:"
      printf '%s\n' "${entries[@]}"
    else
      echo "    extra_hosts: {}"
    fi
  } >"$override"
  echo "GATEWAY_ADDRESS=$HOSTING_ADDRESS" >"$env"
  mv "$override" "$HOSTING_GATEWAY_STATE/compose.override.yml"
  mv "$env" "$HOSTING_GATEWAY_STATE/compose.env"
}

# Runs docker compose with the arguments given on the gateway's stack, the clone's compose.yml,
# with the render's override and env file (hosting_gateway_addresses) when they are present.
hosting_gateway_compose() {
  local options=(--file "$HOSTING_GATEWAY_ROOT/compose.yml")
  if [[ -f $HOSTING_GATEWAY_STATE/compose.override.yml ]]; then
    options+=(--file "$HOSTING_GATEWAY_STATE/compose.override.yml")
  fi
  if [[ -f $HOSTING_GATEWAY_STATE/compose.env ]]; then
    options+=(--env-file "$HOSTING_GATEWAY_STATE/compose.env")
  fi
  docker compose "${options[@]}" "$@"
}

# Prints the secret with the name given from the clone's fnox.toml, refusing when fnox gives
# none, as on a host holding no age identity among its recipients. See context/secrets.md.
hosting_gateway_secret() {
  local value
  if ! value=$(fnox -c "$HOSTING_GATEWAY_ROOT/fnox.toml" get "$1") || [[ -z $value ]]; then
    echo "hosting: fnox gives no $1 from $HOSTING_GATEWAY_ROOT/fnox.toml; it decrypts it only" \
      "on a host holding an age identity among its recipients" >&2
    return 1
  fi
  printf '%s' "$value"
}

# Writes the value given to the file given in HOSTING_GATEWAY_STATE, which a service's compose file
# mounts: 0644, so the container's uid reads it, in the 0700 directory. Leaves a file that already
# holds the value as it is, and puts a new one in place by rename. The value reaches no command's
# arguments: hosting_gateway_secret_file <name> <value>. See docs/gateway.md, "Secrets and
# Postgres".
hosting_gateway_secret_file() {
  local path=$HOSTING_GATEWAY_STATE/$1 file
  mkdir -p "$HOSTING_GATEWAY_STATE" || return
  chmod 700 "$HOSTING_GATEWAY_STATE" || return
  if [[ -f $path && $(<"$path") == "$2" ]]; then
    return
  fi
  file=$(mktemp "$path.XXXXXX") || return
  printf '%s' "$2" >"$file" && chmod 644 "$file" && mv "$file" "$path"
}

# Prints the bcrypt hash of the password given under the setting given, a salt with its cost or a
# whole hash, which a right password gives back; prints nothing for a setting that isn't bcrypt's.
# The host's perl makes it with crypt(3), and the password reaches no command's arguments:
# hosting_gateway_crypt <password> <setting>.
hosting_gateway_crypt() {
  [[ $2 == \$2b\$* ]] || return 0
  # shellcheck disable=SC2016 # The variables are perl's.
  printf '%s\0%s' "$1" "$2" |
    perl -0 -e 'chomp(my ($password, $setting) = <STDIN>); print crypt($password, $setting) // ""'
}

# Writes the password file of Torii's UI, torii-ui/htpasswd in HOSTING_GATEWAY_STATE, whose
# directory compose/torii.yml mounts: the user admin, with the bcrypt hash of the password given.
# Leaves a file that already takes the password as it is, so Torii reloads only on a change. Fails
# when the host's perl gives no bcrypt hash. See docs/gateway.md, "Secrets and Postgres".
hosting_gateway_ui_file() {
  local directory=$HOSTING_GATEWAY_STATE/torii-ui setting hash=''
  mkdir -p "$directory" || return
  chmod 755 "$directory" || return
  if [[ -f $directory/htpasswd ]]; then
    setting=$(<"$directory/htpasswd")
    setting=${setting#admin:}
    hash=$(hosting_gateway_crypt "$1" "$setting") || return
  fi
  if [[ -z $hash || $hash != "$setting" ]]; then
    setting=$(head -c 16 /dev/urandom | base64 | tr + . | tr -d '=\n') || return
    hash=$(hosting_gateway_crypt "$1" "\$2b\$10\$$setting") || return
  fi
  if [[ $hash != \$2b\$10\$* ]]; then
    echo "hosting: this host's perl gives no bcrypt hash for Torii's UI password" >&2
    return 1
  fi
  hosting_gateway_secret_file torii-ui/htpasswd "admin:$hash"
}

# Builds and starts the stack, waiting for it: refuses unless the render
# (hosting_gateway_render_in_place) has put the config, the override, and the env file in place,
# and a config that puts no login on Torii's UI; reads the Foundry key and account and the two UIs'
# passwords from fnox (hosting_gateway_secret), refusing before it writes anything when one is
# missing; writes the key's and Grafana's secret files (hosting_gateway_secret_file) and the
# password file of Torii's UI (hosting_gateway_ui_file); then runs compose with the account in its
# environment, which no key or password enters, the stamp of Grafana's secret file, its time of
# change, so that a changed password recreates Grafana, and buildx's default attestations off. See
# docs/gateway.md, "Operating the stack on gb10-2".
hosting_gateway_up() {
  local file key account ui_password grafana_password stamp
  for file in "$HOSTING_GATEWAY/config.yaml" "$HOSTING_GATEWAY_STATE/compose.override.yml" \
    "$HOSTING_GATEWAY_STATE/compose.env"; do
    if [[ ! -f $file ]]; then
      echo "hosting: $file is missing; hosting gateway render writes it" >&2
      return 1
    fi
  done
  if ! hosting_yq -o json '.' "$HOSTING_GATEWAY/config.yaml" |
    jq -e '.ui.policies.basicAuth.htpasswd.file' >/dev/null 2>&1; then
    echo "hosting: $HOSTING_GATEWAY/config.yaml puts no login on Torii's UI; hosting gateway" \
      "render writes it" >&2
    return 1
  fi
  key=$(hosting_gateway_secret AZURE_FOUNDRY_KEY) || return
  account=$(hosting_gateway_secret AZURE_FOUNDRY_ACCOUNT) || return
  ui_password=$(hosting_gateway_secret GATEWAY_UI_PASSWORD) || return
  grafana_password=$(hosting_gateway_secret GRAFANA_ADMIN_PASSWORD) || return
  hosting_gateway_secret_file azure-foundry-key "$key" || return
  hosting_gateway_secret_file grafana-admin-password "$grafana_password" || return
  hosting_gateway_ui_file "$ui_password" || return
  stamp=$(stat -c %.Y "$HOSTING_GATEWAY_STATE/grafana-admin-password") || return
  AZURE_FOUNDRY_ACCOUNT=$account GRAFANA_ADMIN_PASSWORD_STAMP=$stamp \
    BUILDX_NO_DEFAULT_ATTESTATIONS=1 hosting_gateway_compose up --detach --wait --build
}

# Prints a table of the stack's containers, each service's container, state, and status, then
# flags Torii and Grafana, the containers bound to gb10-2's tailnet address, each when it is
# stranded (hosting_observe_stranded). Fails when the stack has no container, any is not running,
# or Torii or Grafana is missing or stranded, and when Docker does.
hosting_gateway_status() {
  local containers service name state status ids rows address published networks flag flags=() \
    fail=0
  containers=$(hosting_gateway_compose ps --all \
    --format '{{.Service}}'$'\t''{{.Name}}'$'\t''{{.State}}'$'\t''{{.Status}}') || return
  if [[ -z $containers ]]; then
    echo "the gateway's stack has no container; hosting gateway up starts it"
    return 1
  fi
  printf '%-16s %-30s %-10s %s\n' SERVICE CONTAINER STATE STATUS
  while IFS=$'\t' read -r service name state status; do
    printf '%-16s %-30s %-10s %s\n' "$service" "$name" "$state" "$status"
    [[ $state == running ]] || fail=1
  done <<<"$containers"
  ids=$(hosting_gateway_compose ps --all --quiet torii grafana) || return
  [[ -n $ids ]] || return 1
  # shellcheck disable=SC2086 # One container ID a word.
  rows=$(hosting_observe_inspect com.docker.compose.service $ids) || return
  (($(wc -l <<<"$rows") == 2)) || fail=1
  while IFS=$'\t' read -r _ _ name state address published networks; do
    [[ $state == running ]] || continue
    if flag=$(hosting_observe_stranded "$name" "$address" "$published" "$networks" \
      "hosting gateway up"); then
      flags+=("$flag")
      fail=1
    fi
  done <<<"$rows"
  if ((${#flags[@]})); then
    hosting_observe_flags "${flags[@]}"
  fi
  return "$fail"
}

# Prints one line of the smoke's report, the step given passing or failing with the reason given:
# hosting_gateway_smoke_line <pass|FAIL> <step> <reason>.
hosting_gateway_smoke_line() {
  printf '%-4s  %s: %s\n' "$1" "$2" "$3"
}

# Sends one request to Torii's consumer port under the key given, the key on curl's standard input
# and on no command line, writing the reply's body to the file given and printing its HTTP status,
# 000 when none came: a GET, or a POST of the JSON given:
# hosting_gateway_request <key> <url> <body file> [json].
hosting_gateway_request() {
  local options=(--silent --max-time 120 --output "$3" --write-out '%{http_code}' --header @-)
  if (($# > 3)); then
    options+=(--header 'content-type: application/json' --data "$4")
  fi
  printf 'Authorization: Bearer %s\n' "$1" | curl "${options[@]}" "$2" || true
}

# Prints the target the Collector scrapes Torii's stats port at, its agentgateway job's, from
# compose/otel-collector/otel-collector.yaml.
hosting_gateway_stats_target() {
  hosting_yq '.receivers["prometheus/agentgateway"].config.scrape_configs[]
    | select(.job_name == "agentgateway") | .static_configs[].targets[]' \
    "$HOSTING_GATEWAY_ROOT/compose/otel-collector/otel-collector.yaml"
}

# Runs the gateway's smoke on the running stack and prints one line a step, passing or failing
# with its reason: the stack's status (hosting_gateway_status); each alias's /models and its
# minimal request (smoke_requests in lib/gateway.jq) under the bulk key, AI_GATEWAY_TOKEN from
# fnox; those requests in the request log, under the key's consumer; and `up` at 1 in Mimir for
# the Collector's scrape of Torii's stats port (hosting_gateway_stats_target). Before its first
# request it refuses a clone the render hasn't written the config and env file into, and a key
# fnox doesn't give, the rendered config holds no entry for, or that doesn't list every alias the
# config routes. Fails when any step does; prints no key. See docs/gateway.md, "Operating the
# stack on gb10-2".
hosting_gateway_smoke() {
  local file address json requests aliases target key hash entry consumer missing since dir \
    request alias path body code ids reason log statuses up fail=0
  for file in "$HOSTING_GATEWAY/config.yaml" "$HOSTING_GATEWAY_STATE/compose.env"; do
    if [[ ! -f $file ]]; then
      echo "hosting: $file is missing; hosting gateway render writes it" >&2
      return 1
    fi
  done
  address=$(sed -n 's/^GATEWAY_ADDRESS=//p' "$HOSTING_GATEWAY_STATE/compose.env")
  if [[ -z $address ]]; then
    echo "hosting: $HOSTING_GATEWAY_STATE/compose.env sets no GATEWAY_ADDRESS; hosting gateway" \
      "render writes it" >&2
    return 1
  fi
  json=$(hosting_yq -o json '.' "$HOSTING_GATEWAY/config.yaml") || return
  requests=$(hosting_gateway_jq 'smoke_requests[]' -c <<<"$json") || return
  aliases=$(hosting_gateway_jq '[smoke_requests[].alias]' -c <<<"$json") || return
  if [[ -z $requests ]]; then
    echo "hosting: $HOSTING_GATEWAY/config.yaml routes no alias" >&2
    return 1
  fi
  target=$(hosting_gateway_stats_target) || return
  key=$(hosting_gateway_secret AI_GATEWAY_TOKEN) || return
  hash=$(printf '%s' "$key" | sha256sum | cut -d ' ' -f 1)
  # shellcheck disable=SC2016 # $hash is jq's, bound by --arg.
  entry=$(hosting_gateway_jq 'hashed_key($hash)' -c --arg hash "$hash" <<<"$json") || return
  if [[ -z $entry ]]; then
    echo "hosting: the rendered config holds no key for AI_GATEWAY_TOKEN, the bulk key fnox gives" >&2
    return 1
  fi
  consumer=$(jq -r '.consumer' <<<"$entry")
  # shellcheck disable=SC2016 # $aliases is jq's, bound by --argjson.
  missing=$(jq -r --argjson aliases "$aliases" '$aliases - .aliases | join(", ")' <<<"$entry")
  if [[ -n $missing ]]; then
    echo "hosting: AI_GATEWAY_TOKEN, $consumer's key, doesn't list $missing" >&2
    return 1
  fi

  since=$(date -u '+%Y-%m-%d %H:%M:%S+00')
  dir=$(mktemp -d) || return
  if hosting_gateway_status >/dev/null; then
    hosting_gateway_smoke_line pass status "every container is running and neither Torii nor Grafana is\
 stranded"
  else
    hosting_gateway_smoke_line FAIL status \
      "a container isn't running or Torii or Grafana is stranded; hosting gateway status shows which"
    fail=1
  fi
  while IFS= read -r request; do
    alias=$(jq -r '.alias' <<<"$request")
    code=$(hosting_gateway_request "$key" "http://$address:3000/$alias/v1/models" "$dir/body")
    ids=$(jq -r '[.data[]?.id] | join(",")' "$dir/body" 2>/dev/null) || ids=
    if [[ $code == 200 && ,$ids, == *",$alias,"* ]]; then
      hosting_gateway_smoke_line pass "$alias /models" "200, listing $alias"
    else
      reason="answered $code"
      [[ $code != 200 ]] || reason="200, listing ${ids:-nothing}, not $alias"
      hosting_gateway_smoke_line FAIL "$alias /models" "$reason"
      fail=1
    fi
  done <<<"$requests"
  while IFS= read -r request; do
    alias=$(jq -r '.alias' <<<"$request")
    path=$(jq -r '.path' <<<"$request")
    body=$(jq -c '.body' <<<"$request")
    rm -f "$dir/body"
    code=$(hosting_gateway_request "$key" "http://$address:3000$path" "$dir/body" "$body")
    if [[ $code == 200 ]]; then
      hosting_gateway_smoke_line pass "$alias request" "200 on ${path#/"$alias"}"
    else
      reason=$(jq -r '.error.message? // empty' "$dir/body" 2>/dev/null) || reason=
      hosting_gateway_smoke_line FAIL "$alias request" \
        "answered $code on ${path#/"$alias"}${reason:+: $reason}"
      fail=1
    fi
  done <<<"$requests"
  rm -rf "$dir"

  if log=$(hosting_gateway_compose exec -T postgres psql -U agentgateway -d agentgateway -At \
    -F ' ' -c "SELECT attributes_json->>'route', http_status FROM request_logs
      WHERE agentgateway_user = '$consumer' AND started_at >= '$since'"); then
    while IFS= read -r alias; do
      statuses=$(awk -v route="default/$alias" '$1 == route { print $2 }' <<<"$log" |
        sort -u | paste -sd ,)
      if [[ ,$statuses, == *,200,* ]]; then
        hosting_gateway_smoke_line pass "$alias request log" "logged under $consumer, 200"
        continue
      fi
      reason="no row under $consumer since $since"
      [[ -z $statuses ]] || reason="logged under $consumer with $statuses, no 200"
      hosting_gateway_smoke_line FAIL "$alias request log" "$reason"
      fail=1
    done < <(jq -r '.[]' <<<"$aliases")
  else
    hosting_gateway_smoke_line FAIL "request log" "the query in the stack's Postgres failed"
    fail=1
  fi

  # shellcheck disable=SC2016 # $target is jq's, bound by --arg.
  if up=$(hosting_gateway_compose exec -T grafana curl --silent --max-time 10 \
    'http://mimir:9009/prometheus/api/v1/query?query=up%7Bjob%3D%22agentgateway%22%7D') &&
    jq -e --arg target "$target" \
      'any(.data.result[]; .metric.instance == $target and .value[1] == "1")' \
      <<<"$up" >/dev/null 2>&1; then
    hosting_gateway_smoke_line pass scrape "Mimir holds up at 1 for $target"
  else
    hosting_gateway_smoke_line FAIL scrape "Mimir holds no up at 1 for $target"
    fail=1
  fi
  return "$fail"
}
