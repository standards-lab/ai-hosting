#!/usr/bin/env bash
# cell runs one GuideLLM capacity scenario against one row, one level at a time, in the bench
# environment, writing one result JSON a level as <dir>/<cell>-<level>.json, without each request's
# body. A level is a count of streams on a concurrent scenario and a rate in requests a second on a
# constant one. Each level sends its own inputs: a level of a scenario reading a JSON file takes the
# next <rows> rows of it, and every level draws its synthetic text and images from seeds set to its
# level. --seconds sets each level's max_duration in place of the scenario's, and --requests its
# max_requests. The row is the alias's in the class profiles, its port and tokenizer read from
# there. Before the first level it refuses a row whose /metrics reads vllm:mm_cache_queries_total or
# vllm:prefix_cache_queries_total above 0: restart the row first. --gateway sends the load through
# the gateway on that host instead, with the key in AI_GATEWAY_TOKEN, and --row-down runs it with
# the row stopped, refusing a row whose /metrics answers. --client runs each level from a throwaway
# container of the pinned GuideLLM on that host instead, over its direct path to the row, copying
# each level's inputs there and its result JSON back, and removing the container, the inputs, and an
# image it pulled when it ends. It exits 2 on a refusal, and stops at the first level GuideLLM
# fails.
#
#   bench/cell.sh --host <host> --alias <alias> --scenario <file> --cell <cell> [--output <dir>]
#     [--seconds <n>] [--requests <n>] [--gateway <host> [--row-down]] [--client <host>]
#     <level>[:<rows>]...
#
# See bench/README.md.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd) || exit
# shellcheck source=lib/profile.sh
source "$root/lib/profile.sh"

usage() {
  echo "cell: $1" >&2
  echo "usage: bench/cell.sh --host <host> --alias <alias> --scenario <file> --cell <cell> [--output <dir>] [--seconds <n>] [--requests <n>] [--gateway <host> [--row-down]] [--client <host>] <level>[:<rows>]..." >&2
  exit 2
}

refuse() {
  echo "cell: $1" >&2
  exit 2
}

output=$root/.state/bench
gateway_port=3000
row_down=0
levels=()
while (($#)); do
  case $1 in
    --host | --alias | --scenario | --cell | --output | --seconds | --requests | --gateway | --client)
      (($# >= 2)) || usage "$1 needs a value"
      case $1 in
        --host) host=$2 ;;
        --alias) alias=$2 ;;
        --scenario) scenario=$2 ;;
        --cell) cell=$2 ;;
        --output) output=$2 ;;
        --seconds) seconds=$2 ;;
        --requests) requests=$2 ;;
        --gateway) gateway=$2 ;;
        --client) client=$2 ;;
      esac
      shift 2
      ;;
    --row-down)
      row_down=1
      shift
      ;;
    -*) usage "unknown option $1" ;;
    *)
      levels+=("$1")
      shift
      ;;
  esac
done

[[ -v host ]] || usage "no --host"
[[ $host =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || usage "--host $host is not a short host name"
[[ -v alias ]] || usage "no --alias"
[[ -v scenario ]] || usage "no --scenario"
[[ -v cell ]] || usage "no --cell"
[[ $cell =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage "--cell $cell is not a file name"
[[ -n $output ]] || usage "--output is empty"
[[ ! -v seconds || $seconds =~ ^[1-9][0-9]*$ ]] || usage "--seconds $seconds is not a positive whole number"
[[ ! -v requests || $requests =~ ^[1-9][0-9]*$ ]] || usage "--requests $requests is not a positive whole number"
[[ ! -v gateway || $gateway =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] ||
  usage "--gateway $gateway is not a short host name"
((!row_down)) || [[ -v gateway ]] || usage "--row-down needs --gateway"
if [[ -v client ]]; then
  [[ $client =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || usage "--client $client is not a short host name"
  [[ $client != "$host" ]] || usage "--client $client is the row's host; a level runs from another"
  [[ ! -v gateway ]] || usage "--client doesn't take --gateway"
fi
if [[ -v gateway && -z ${AI_GATEWAY_TOKEN:-} ]]; then
  usage "--gateway needs the key in AI_GATEWAY_TOKEN"
fi
((${#levels[@]})) || usage "no level"

values=() rows=()
for level in "${levels[@]}"; do
  [[ $level =~ ^([1-9][0-9]*)(:([1-9][0-9]*))?$ ]] ||
    usage "level $level is not <level> or <level>:<rows>"
  for seen in "${values[@]}"; do
    [[ $seen != "${BASH_REMATCH[1]}" ]] || usage "level $level repeats level $seen"
  done
  values+=("${BASH_REMATCH[1]}")
  rows+=("${BASH_REMATCH[3]}")
done

[[ -f $scenario ]] || refuse "scenario $scenario is not a file"
if ! spec=$(hosting_yq -p yaml -o json '.spec' "$scenario" 2>&1) ||
  ! jq -e 'type == "object"' <<<"$spec" >/dev/null; then
  refuse "scenario $scenario has no spec mapping"
fi
kind=$(jq -r '.profile.kind' <<<"$spec")
case $kind in
  concurrent) level_key=streams ;;
  constant) level_key=rate ;;
  *) refuse "scenario $scenario is not a concurrent or constant profile; a level is a count of streams or a rate" ;;
esac
unsupported=$(jq -r '[.data[]? | .kind
  | select(. != "synthetic_text" and . != "synthetic_image" and . != "json_file")]
  | unique | join(", ")' <<<"$spec")
[[ -z $unsupported ]] ||
  refuse "scenario $scenario reads $unsupported, which a level can't take distinct inputs from"
jq -e '.data | type == "array" and length > 0' <<<"$spec" >/dev/null ||
  refuse "scenario $scenario has no data"
jq -e '[.data[] | .[] | select(type == "object" or type == "array")] | length == 0' \
  <<<"$spec" >/dev/null || refuse "scenario $scenario has a data source with nested settings"
source_file=$(jq -r '[.data[] | select(.kind == "json_file") | .path] | if length > 1
  then error("more than one json_file") else .[0] // "" end' <<<"$spec") ||
  refuse "scenario $scenario reads more than one JSON file"

for i in "${!levels[@]}"; do
  if [[ -n $source_file && -z ${rows[i]} ]]; then
    usage "level ${levels[i]} gives no rows; scenario $scenario reads a JSON file"
  elif [[ -z $source_file && -n ${rows[i]} ]]; then
    usage "level ${levels[i]} gives rows; scenario $scenario reads no JSON file"
  fi
done

matches=()
for profile in "$root"/classes/*/profile.toml; do
  match=$(hosting_yq -p toml -o json '.' "$profile" | jq -c --arg alias "$alias" \
    '.rows[]? | select(.alias == $alias) | {port, tokenizer: (.source.base_model // .model)}') ||
    exit
  [[ -z $match ]] || matches+=("$match")
done
((${#matches[@]} == 1)) || refuse "alias $alias is the alias of ${#matches[@]} rows in the class profiles, not 1"
port=$(jq -r .port <<<"${matches[0]}")
tokenizer=$(jq -r .tokenizer <<<"${matches[0]}")

if [[ -n $source_file ]]; then
  [[ $source_file == /* ]] || source_file=$root/$source_file
  [[ -f $source_file ]] || refuse "the scenario's JSON file $source_file is not a file"
  available=$(wc -l <"$source_file")
  needed=0
  for n in "${rows[@]}"; do
    needed=$((needed + n))
  done
  ((needed <= available)) ||
    refuse "the levels take $needed rows, and $source_file holds $available"
fi

for n in "${values[@]}"; do
  [[ ! -e $output/$cell-$n.json ]] || refuse "$output/$cell-$n.json exists"
done

# The rows' values that name a file, an absolute path, which a level run from the client takes there.
media='.[] | strings | select(startswith("/"))'

# Prints the words given as one command line for the client's shell, single-quoting a word that
# holds anything but letters, digits, and _./:=,@+%-.
quoted() {
  local word words=()
  for word; do
    if [[ $word =~ ^[A-Za-z0-9_./:=,@+%-]+$ ]]; then
      words+=("$word")
    else
      words+=("'${word//\'/\'\\\'\'}'")
    fi
  done
  echo "${words[*]}"
}

# Runs the command given on the client.
on_client() {
  ssh -o BatchMode=yes -o ServerAliveInterval=30 "$client" "$(quoted "$@")"
}

# Prints the command given, then runs it on the client.
change_client() {
  echo "on $client: $(quoted "$@")"
  on_client "$@"
}

# Prints the command given, then runs it on the client, discarding what it prints.
change_client_quietly() {
  change_client "$@" | grep '^on '
  return "${PIPESTATUS[0]}"
}

if [[ -v client ]]; then
  image=$(
    # shellcheck source=bench/client.env
    source "$root/bench/client.env" && echo "${BENCH_CLIENT_IMAGE:-}"
  )
  [[ $image =~ ^[a-z0-9./-]+:[A-Za-z0-9._-]+$ ]] || refuse "bench/client.env gives no image"
  package=$(hosting_yq -p toml -o json '.tools["pipx:guidellm"]' "$root/mise.bench.toml" |
    jq -r 'if type == "object" then "guidellm[\(.extras // [] | join(","))]==\(.version)"
      else "guidellm==\(.)" end') && [[ $package =~ ==[0-9]+(\.[0-9]+)+$ ]] ||
    refuse "mise.bench.toml pins no GuideLLM release"
  if [[ -n $source_file ]]; then
    while IFS= read -r file; do
      [[ -f $file ]] || refuse "the levels' rows name $file, which is not a file"
    done < <(head -n "$needed" "$source_file" | jq -r "$media")
  fi
  user=$(on_client sh -c 'docker version --format "{{.Server.Version}}" >/dev/null && echo "$(id -u):$(id -g)"') &&
    [[ $user =~ ^[0-9]+:[0-9]+$ ]] || refuse "$client doesn't answer over ssh with a Docker it can use"
  ping=$(on_client tailscale ping --c 1 --timeout 5s "$host" 2>&1)
  [[ $ping == *"pong from"* && $ping != *"via DERP"* ]] ||
    refuse "$client's tailscale ping to $host doesn't answer direct; a level runs over a direct path"
  on_client getent ahostsv4 "$host" >/dev/null || refuse "$client doesn't resolve $host"
else
  command -v guidellm >/dev/null ||
    refuse "guidellm is not on PATH; run in the bench environment, MISE_ENV=bench mise exec --"
fi

row=http://$host:$port
if ((row_down)); then
  ! curl --silent --fail --max-time 5 "$row/metrics" >/dev/null ||
    refuse "$row/metrics answers; --row-down runs with the row stopped"
else
  if ! metrics=$(curl --silent --fail --max-time 5 "$row/metrics"); then
    refuse "$row/metrics doesn't answer"
  fi
  for counter in vllm:mm_cache_queries_total vllm:prefix_cache_queries_total; do
    count=$(awk -v name="$counter" '$1 == name || index($1, name "{") == 1 { sum += $NF }
      END { print sum + 0 }' <<<"$metrics")
    [[ $count == 0 ]] ||
      refuse "$row reads $counter at $count, not 0; restart the row, as hosting engine update $alias on $host does"
  done
fi

target=$row
backend=kind=openai_http,model=$alias
if [[ -v gateway ]]; then
  target=http://$gateway:$gateway_port/$alias
  printf 'Authorization: Bearer %s\n' "$AI_GATEWAY_TOKEN" |
    curl --silent --fail --max-time 5 --output /dev/null --header @- "$target/v1/models" ||
    refuse "$target/v1/models doesn't answer the key in AI_GATEWAY_TOKEN"
  export GUIDELLM__SPEC__BACKEND__API_KEY=$AI_GATEWAY_TOKEN
  backend+=,validate_backend=false
fi

constraints=()
if [[ -v seconds || -v requests ]]; then
  while IFS= read -r constraint; do
    constraints+=(--constraint "$constraint")
  done < <(jq -r --arg seconds "${seconds:-}" --arg requests "${requests:-}" '
    ([if $requests != "" then {kind: "max_requests", count: ($requests | tonumber)} else empty end,
      if $seconds != "" then {kind: "max_duration", seconds: ($seconds | tonumber)} else empty end]
    ) as $given
    | [.constraints[]? | select(.kind as $kind | [$given[].kind] | index($kind) | not)] + $given
    | .[] | to_entries | map("\(.key)=\(.value)") | join(",")' <<<"$spec")
fi

mkdir -p "$output" || exit
here=$output
scenario_path=$scenario
if [[ -v client ]]; then
  pulled=0
  on_client docker image inspect "$image" >/dev/null 2>&1 || pulled=1
  echo "on $client: mktemp -d -t hosting-bench.XXXXXX"
  remote=$(on_client mktemp -d -t hosting-bench.XXXXXX) && [[ $remote == /* ]] || exit
  container=hosting-bench-$cell-$$
  started=0
  # Removes the container, the inputs, and an image the level pulled from the client.
  leave_client() {
    if ((started)); then
      change_client_quietly docker rm --force "$container"
    fi
    change_client rm -rf "$remote"
    if ((pulled)); then
      change_client_quietly docker image rm "$image"
    fi
  }
  trap leave_client EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  here=/bench
  scenario_path=$here/scenario.yaml
  on_client tee "$remote/scenario.yaml" <"$scenario" >/dev/null || exit
  started=1
  # shellcheck disable=SC2016 # The client's shell expands it: the container takes the row's host at
  # the address the client resolves, since its own resolver doesn't reach the tailnet's names.
  {
    run='address=$(getent ahostsv4 "$1" | awk "NR == 1 { print \$1 }") && [ -n "$address" ] ||'
    run+=' exit 1; host=$1; shift; exec docker run --add-host "$host:$address" "$@"'
  }
  change_client_quietly sh -c "$run" sh "$host" --detach --name "$container" --network host \
    --volume "$remote:$here" "$image" sleep infinity || exit
  install="apt-get update -qq"
  install+=" && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ffmpeg jq"
  install+=" && pip install -q --no-cache-dir --root-user-action=ignore"
  install+=" --extra-index-url https://download.pytorch.org/whl/cpu '$package'"
  change_client_quietly docker exec "$container" sh -c "$install" || exit
fi

# The result JSON without each request's body, which holds its inputs, a page or window encoded
# whole; the figures levels.jq reads stay.
trim='del(.benchmarks[]?.requests[]?[]?.request_args)'

# Runs one level's GuideLLM, with the arguments given, here or in the client's container.
run_level() {
  if [[ -v client ]]; then
    change_client docker exec --user "$user" --env HOME=/tmp \
      --env "GUIDELLM__SPEC__BACKEND__TARGET=$target" "$container" guidellm "$@"
  else
    GUIDELLM__SPEC__BACKEND__TARGET=$target guidellm "$@"
  fi
}

first=1
for i in "${!values[@]}"; do
  n=${values[i]}
  data=()
  while IFS= read -r source; do
    data+=(--data "$source")
  done < <(jq -r --arg seed "$n" --arg path "$here/$cell-$n.jsonl" '.data[]
    | if .kind == "json_file" then .path = $path
      elif .kind == "synthetic_image" then .seed = $seed else . end
    | to_entries | map("\(.key)=\(.value)") | join(",")' <<<"$spec")
  if [[ -n $source_file ]]; then
    last=$((first + rows[i] - 1))
    sed -n "$first,${last}p" "$source_file" >"$output/$cell-$n.jsonl" || exit
    first=$((last + 1))
    if [[ -v client ]]; then
      mapfile -t files < <(jq -r "$media | ltrimstr(\"/\")" "$output/$cell-$n.jsonl")
      if ((${#files[@]})); then
        echo "on $client: ${#files[@]} files of level $n's rows to $remote"
        tar -C / -cf - "${files[@]}" | on_client tar -C "$remote" -xf - || exit
      fi
      jq -c --arg here "$here" 'map_values(if type == "string" and startswith("/")
        then $here + . else . end)' "$output/$cell-$n.jsonl" |
        on_client tee "$remote/$cell-$n.jsonl" >/dev/null || exit
    fi
  fi
  run_level run -c "$scenario_path" \
    --profile "kind=$kind,$level_key=$n" \
    "${data[@]}" \
    --seed "kind=static,value=$n" \
    "${constraints[@]}" \
    --backend "$backend" \
    --tokenizer "kind=huggingface_auto,model=$tokenizer" \
    --output "kind=json,path=$here/$cell-$n.json" || exit
  if [[ -v client ]]; then
    on_client docker exec "$container" jq -c "$trim" "$here/$cell-$n.json" \
      >"$output/$cell-$n.json" || exit
  else
    jq -c "$trim" "$output/$cell-$n.json" >"$output/$cell-$n.json.trimmed" &&
      mv "$output/$cell-$n.json.trimmed" "$output/$cell-$n.json" || exit
  fi
done
