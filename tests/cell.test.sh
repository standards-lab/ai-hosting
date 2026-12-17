#!/usr/bin/env bash
# Tests for bench/cell.sh, the bench cell runner, with guidellm and curl stubbed: the GuideLLM run
# it starts for each level, streams or a rate, the rows and seeds each level takes, the duration and
# request count it sets, the row's cache counters it reads before the first level, the load sent
# through the gateway with a key, each level run from a container on a client host with ssh stubbed,
# and what it refuses before any request.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"

clean_metrics='# HELP vllm:prefix_cache_queries_total Prefix cache queries.
vllm:prefix_cache_queries_total{engine="0",model_name="openai/gpt-oss-120b"} 0.0
vllm:prefix_cache_hits_total{engine="0",model_name="openai/gpt-oss-120b"} 0.0
vllm:mm_cache_queries_total{engine="0",model_name="openai/gpt-oss-120b"} 0.0'

# Runs the cell runner with guidellm and curl stubbed: guidellm writes $tmp/result.json, a result
# with one request and its body unless the test wrote another, to the path its run names.
run_cell() {
  [[ -e $tmp/result.json ]] ||
    echo '{"benchmarks": [{"requests": {"successful": [{"request_id": "r", "request_args": "body"}]}}]}' \
      >"$tmp/result.json"
  write_stub guidellm "for arg in \"\$@\"; do
  [[ \$arg != kind=json,path=* ]] || cp $(printf %q "$tmp/result.json") \"\${arg#kind=json,path=}\"
done
${guidellm_body:-}"
  write_stub curl "case \"\$*\" in
  *//gateway.example/*) cat >$(printf %q "$tmp/header"); [[ -e $(printf %q "$tmp/gateway-up") ]] || exit 22 ;;
  *) cat $(printf %q "$tmp/metrics") 2>/dev/null || exit 22 ;;
esac"
  run "$repo/bench/cell.sh" "$@"
}

gateway_key=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef

gateway_cell() {
  AI_GATEWAY_TOKEN=$gateway_key run_cell --host gb10-2 --alias vision \
    --scenario "$repo/bench/vision-capacity.yaml" --cell g --output "$tmp/out" --gateway https://gateway.example "$@"
}

serve_metrics() {
  printf '%s\n' "$1" >"$tmp/metrics"
}

agent_cell() {
  run_cell --host gb10-1 --alias agent --scenario "$repo/bench/agent-capacity.yaml" --cell c \
    --output "$tmp/out" "$@"
}

guidellm_calls() {
  calls | grep '^guidellm '
}

write_rows_scenario() {
  seq 1 "$1" | jq -c '{prompt: "p", audio: "a\(.).wav"}' >"$tmp/rows.jsonl"
  cat >"$tmp/rows.yaml" <<EOF
spec:
  backend:
    kind: openai_http
    request_format: /v1/chat/completions
  profile:
    kind: concurrent
    streams: [2, 4]
  data:
    - kind: json_file
      path: $tmp/rows.jsonl
EOF
}

test_each_level_runs_alone_against_the_rows_port_alias_and_tokenizer() {
  serve_metrics "$clean_metrics"
  agent_cell 4 8
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal calls "$(calls)" "curl --silent --fail --max-time 5 http://gb10-1:8000/metrics
guidellm run -c $repo/bench/agent-capacity.yaml --profile kind=concurrent,streams=4 --data kind=synthetic_text,prompt_tokens=65536,output_tokens=256 --seed kind=static,value=4 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=$tmp/out/c-4.json
guidellm run -c $repo/bench/agent-capacity.yaml --profile kind=concurrent,streams=8 --data kind=synthetic_text,prompt_tokens=65536,output_tokens=256 --seed kind=static,value=8 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=$tmp/out/c-8.json"
}

test_a_levels_result_keeps_everything_but_each_requests_body() {
  serve_metrics "$clean_metrics"
  jq -n '{benchmarks: [{metrics: {m: 1}, requests: {
    successful: [{request_id: "a", request_args: "page", request_latency: 2}],
    incomplete: [{request_id: "b", request_args: "window"}], errored: []}}]}' >"$tmp/result.json"
  agent_cell 4
  assert_equal status "$status" 0
  assert_equal result "$(jq -c . "$tmp/out/c-4.json")" \
    '{"benchmarks":[{"metrics":{"m":1},"requests":{"successful":[{"request_id":"a","request_latency":2}],"incomplete":[{"request_id":"b"}],"errored":[]}}]}'
  assert_equal "files left" "$(ls "$tmp/out")" "c-4.json"
}

test_guidellm_runs_against_the_rows_address() {
  serve_metrics "$clean_metrics"
  local guidellm_body
  # shellcheck disable=SC2016 # The stub expands the target when GuideLLM would read it.
  guidellm_body='echo "target $GUIDELLM__SPEC__BACKEND__TARGET" >>'"$(printf %q "$tmp/calls")"
  agent_cell 8
  assert_contains calls "$(calls)" "target http://gb10-1:8000"
}

test_a_vision_level_draws_its_image_from_a_seed_of_its_streams() {
  serve_metrics "$clean_metrics"
  run_cell --host gb10-2 --alias vision --scenario "$repo/bench/vision-capacity.yaml" --cell v \
    --output "$tmp/out" 4 16
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls | sed -n 1p)" "--data kind=synthetic_text,prompt_tokens=200 --data kind=synthetic_image,resolution=1440p,format=jpeg,output_tokens=100,seed=4 --seed kind=static,value=4"
  assert_contains calls "$(guidellm_calls | sed -n 2p)" "seed=16 --seed kind=static,value=16"
  assert_contains calls "$(guidellm_calls)" "--tokenizer kind=huggingface_auto,model=google/gemma-4-26B-A4B-it"
  assert_contains calls "$(calls)" "curl --silent --fail --max-time 5 http://gb10-2:8001/metrics"
}

test_each_level_of_a_json_scenario_takes_the_next_rows() {
  serve_metrics "$clean_metrics"
  write_rows_scenario 6
  run_cell --host framework-1 --alias audio --scenario "$tmp/rows.yaml" --cell a --output "$tmp/out" \
    2:2 4:3
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls | sed -n 1p)" "--data kind=json_file,path=$tmp/out/a-2.jsonl --seed"
  assert_contains calls "$(guidellm_calls | sed -n 2p)" "--data kind=json_file,path=$tmp/out/a-4.jsonl --seed"
  assert_equal "level 2 rows" "$(jq -r .audio "$tmp/out/a-2.jsonl" | paste -sd ' ')" "a1.wav a2.wav"
  assert_equal "level 4 rows" "$(jq -r .audio "$tmp/out/a-4.jsonl" | paste -sd ' ')" \
    "a3.wav a4.wav a5.wav"
}

test_a_level_of_a_constant_scenario_is_its_rate() {
  serve_metrics "$clean_metrics"
  run_cell --host framework-2 --alias embedding --scenario "$repo/bench/embedding-rate.yaml" \
    --cell e --output "$tmp/out" 78
  assert_equal status "$status" 0
  assert_equal calls "$(guidellm_calls)" "guidellm run -c $repo/bench/embedding-rate.yaml --profile kind=constant,rate=78 --data kind=synthetic_text,prompt_tokens=510 --seed kind=static,value=78 --backend kind=openai_http,model=embedding --tokenizer kind=huggingface_auto,model=intfloat/multilingual-e5-large --output kind=json,path=$tmp/out/e-78.json"
}

test_seconds_replaces_the_scenarios_duration_and_keeps_its_other_constraints() {
  serve_metrics "$clean_metrics"
  agent_cell --seconds 600 4
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--seed kind=static,value=4 --constraint kind=max_requests,count=8 --constraint kind=max_duration,seconds=600 --backend"
  rm -f "$tmp/calls"
  run_cell --host gb10-1 --alias agent --scenario "$repo/bench/agent-sessions.yaml" --cell s \
    --output "$tmp/out" --seconds 900 4
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--seed kind=static,value=4 --constraint kind=max_duration,seconds=900 --backend"
  assert_equal "constraints" "$(guidellm_calls | grep -o -- '--constraint' | wc -l)" 1
}

test_requests_replaces_the_scenarios_request_count() {
  serve_metrics "$clean_metrics"
  agent_cell --requests 3 4
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--seed kind=static,value=4 --constraint kind=max_duration,seconds=570 --constraint kind=max_requests,count=3 --backend"
  assert_equal "constraints" "$(guidellm_calls | grep -o -- '--constraint' | wc -l)" 2
  rm -f "$tmp/calls" "$tmp"/out/*
  agent_cell --requests 300 --seconds 90 4
  assert_contains calls "$(guidellm_calls)" "--seed kind=static,value=4 --constraint kind=max_requests,count=300 --constraint kind=max_duration,seconds=90 --backend"
}

test_gateway_sends_the_load_through_the_gateway_with_the_key_off_the_command_line() {
  serve_metrics "$clean_metrics"
  touch "$tmp/gateway-up"
  local guidellm_body
  # shellcheck disable=SC2016 # The stub expands the variables when GuideLLM would read them.
  guidellm_body='echo "target $GUIDELLM__SPEC__BACKEND__TARGET key $GUIDELLM__SPEC__BACKEND__API_KEY" >>'"$(printf %q "$tmp/calls")"
  gateway_cell 4
  assert_equal status "$status" 0
  assert_contains calls "$(calls)" "curl --silent --fail --max-time 5 http://gb10-2:8001/metrics"
  assert_contains calls "$(calls)" "curl --silent --fail --max-time 5 --output /dev/null --header @- https://gateway.example/vision/v1/models"
  assert_equal header "$(cat "$tmp/header")" "Authorization: Bearer $gateway_key"
  assert_contains calls "$(calls)" "target https://gateway.example/vision key $gateway_key"
  assert_contains calls "$(guidellm_calls)" "--backend kind=openai_http,model=vision,validate_backend=false --tokenizer"
  assert_equal "key on a command line" "$(calls | grep -E '^(curl|guidellm) ' | grep -c "$gateway_key")" 0
}

test_gateway_refuses_a_key_the_gateway_does_not_answer() {
  serve_metrics "$clean_metrics"
  gateway_cell 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: https://gateway.example/vision/v1/models doesn't answer the key in AI_GATEWAY_TOKEN"
  assert_equal "guidellm runs" "$(guidellm_calls)" ""
}

test_row_down_runs_only_with_the_row_stopped() {
  touch "$tmp/gateway-up"
  gateway_cell --row-down 4
  assert_equal status "$status" 0
  assert_equal "guidellm runs" "$(guidellm_calls | wc -l)" 1
  rm -f "$tmp/calls" "$tmp"/out/*
  serve_metrics "$clean_metrics"
  gateway_cell --row-down 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: http://gb10-2:8001/metrics answers; --row-down runs with the row stopped"
  assert_equal "guidellm runs" "$(guidellm_calls)" ""
}

test_gateway_needs_a_key_and_row_down_needs_gateway() {
  AI_GATEWAY_TOKEN='' run_cell --host gb10-2 --alias vision \
    --scenario "$repo/bench/vision-capacity.yaml" --cell g --gateway https://gateway.example 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: --gateway needs the key in AI_GATEWAY_TOKEN"
  agent_cell --row-down 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: --row-down needs --gateway"
  assert_equal calls "$(calls)" ""
}

test_a_counter_the_row_does_not_expose_counts_as_zero() {
  serve_metrics 'vllm:num_requests_running{engine="0"} 0.0'
  agent_cell 8
  assert_equal status "$status" 0
  assert_equal "guidellm runs" "$(guidellm_calls | wc -l)" 1
}

test_a_row_whose_cache_counters_are_not_zero_is_refused() {
  local counter
  for counter in vllm:prefix_cache_queries_total vllm:mm_cache_queries_total; do
    rm -f "$tmp/calls"
    serve_metrics "$clean_metrics
$counter{engine=\"1\",model_name=\"openai/gpt-oss-120b\"} 2048.0"
    agent_cell 8
    assert_equal "status for $counter" "$status" 2
    assert_contains "stderr for $counter" "$err" "cell: http://gb10-1:8000 reads $counter at 2048, not 0; restart the row"
    assert_equal "guidellm runs for $counter" "$(guidellm_calls)" ""
  done
}

test_a_row_whose_metrics_do_not_answer_is_refused() {
  agent_cell 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: http://gb10-1:8000/metrics doesn't answer"
  assert_equal "guidellm runs" "$(guidellm_calls)" ""
}

test_a_failed_level_stops_the_cell() {
  serve_metrics "$clean_metrics"
  local guidellm_body='exit 3'
  agent_cell 4 8
  assert_equal status "$status" 3
  assert_equal "guidellm runs" "$(guidellm_calls | wc -l)" 1
}

test_a_missing_argument_is_refused() {
  local args=(--host gb10-1 --alias agent --scenario "$repo/bench/agent-capacity.yaml" --cell c)
  local i
  for i in 0 2 4 6; do
    run_cell "${args[@]:0:i}" "${args[@]:i+2}" 8
    assert_equal "status without ${args[i]}" "$status" 2
    assert_contains "stderr without ${args[i]}" "$err" "cell: no ${args[i]}"
  done
  run_cell "${args[@]}"
  assert_equal "status without a level" "$status" 2
  assert_contains "stderr without a level" "$err" "cell: no level"
  assert_equal calls "$(calls)" ""
}

test_a_malformed_argument_is_refused() {
  local host level
  for host in gb10-1.example http://gb10-1 gb10-1:8000 ''; do
    run_cell --host "$host" --alias agent --scenario "$repo/bench/agent-capacity.yaml" --cell c 8
    assert_equal "status for host [$host]" "$status" 2
    assert_contains "stderr for host [$host]" "$err" "is not a short host name"
  done
  run_cell --host gb10-1 --alias agent --scenario "$repo/bench/agent-capacity.yaml" --cell ../c 8
  assert_equal "status for cell ../c" "$status" 2
  assert_contains "stderr for cell ../c" "$err" "--cell ../c is not a file name"
  for level in 0 x 8: 8:0 :4 -8; do
    agent_cell "$level"
    assert_equal "status for level [$level]" "$status" 2
  done
  agent_cell 8x
  assert_contains stderr "$err" "cell: level 8x is not <level> or <level>:<rows>"
  agent_cell 4 8 4
  assert_equal "status for a repeated level" "$status" 2
  assert_contains stderr "$err" "cell: level 4 repeats level 4"
  for seconds in 0 -1 1.5 x; do
    agent_cell --seconds "$seconds" 8
    assert_equal "status for --seconds [$seconds]" "$status" 2
    assert_contains "stderr for --seconds [$seconds]" "$err" "cell: --seconds $seconds is not a positive whole number"
    agent_cell --requests "$seconds" 8
    assert_contains "stderr for --requests [$seconds]" "$err" "cell: --requests $seconds is not a positive whole number"
  done
  for host in gb10-2 gateway.example https://gateway.example/agent https:// ''; do
    AI_GATEWAY_TOKEN=$gateway_key agent_cell --gateway "$host" 8
    assert_equal "status for gateway [$host]" "$status" 2
    assert_contains "stderr for gateway [$host]" "$err" "--gateway $host is not http:// or https:// and a host, with no path"
  done
  assert_equal calls "$(calls)" ""
}

test_an_unknown_option_or_one_without_its_value_is_refused() {
  agent_cell --rate 8 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: unknown option --rate"
  run_cell --host gb10-1 --alias agent --cell
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: --cell needs a value"
  assert_equal calls "$(calls)" ""
}

test_rows_must_match_whether_the_scenario_reads_a_json_file() {
  agent_cell 8:100
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: level 8:100 gives rows; scenario $repo/bench/agent-capacity.yaml reads no JSON file"
  write_rows_scenario 6
  run_cell --host framework-1 --alias audio --scenario "$tmp/rows.yaml" --cell a 2:2 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: level 4 gives no rows; scenario $tmp/rows.yaml reads a JSON file"
  assert_equal calls "$(calls)" ""
}

test_levels_taking_more_rows_than_the_file_holds_are_refused() {
  write_rows_scenario 6
  run_cell --host framework-1 --alias audio --scenario "$tmp/rows.yaml" --cell a 2:4 4:3
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: the levels take 7 rows, and $tmp/rows.jsonl holds 6"
  assert_equal calls "$(calls)" ""
}

test_a_scenario_whose_levels_cannot_take_distinct_inputs_is_refused() {
  run_cell --host framework-1 --alias audio --scenario "$repo/bench/audio.yaml" --cell a 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "reads huggingface"
  run_cell --host framework-2 --alias embedding --scenario "$repo/bench/embedding-rate-sweep.yaml" \
    --cell e 4
  assert_equal status "$status" 2
  assert_contains stderr "$err" "is not a concurrent or constant profile"
  run_cell --host gb10-1 --alias agent --scenario "$tmp/absent.yaml" --cell c 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: scenario $tmp/absent.yaml is not a file"
  assert_equal calls "$(calls)" ""
}

test_an_alias_no_class_profile_serves_is_refused() {
  run_cell --host gb10-1 --alias chat --scenario "$repo/bench/agent-capacity.yaml" --cell c 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: alias chat is the alias of 0 rows in the class profiles, not 1"
  assert_equal calls "$(calls)" ""
}

test_a_level_whose_result_exists_is_refused() {
  mkdir -p "$tmp/out"
  touch "$tmp/out/c-8.json"
  agent_cell 4 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: $tmp/out/c-8.json exists"
  assert_equal calls "$(calls)" ""
}

test_outside_the_bench_environment_it_refuses() {
  local dir dirs path=$stubs
  write_stub curl
  IFS=: read -ra dirs <<<"$base_path"
  for dir in "${dirs[@]}"; do
    [[ -x $dir/guidellm ]] || path+=:$dir
  done
  PATH=$path run "$repo/bench/cell.sh" --host gb10-1 --alias agent \
    --scenario "$repo/bench/agent-capacity.yaml" --cell c --output "$tmp/out" 8
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: guidellm is not on PATH"
  assert_equal calls "$(calls)" ""
}

# Stubs ssh as the client host: Docker usable unless $tmp/no-docker exists, a direct path to the
# row unless $tmp/relayed does, the row's host resolved unless $tmp/unresolved does, the client's
# image absent unless $tmp/image-present does, the inputs written to $tmp/remote/ and the files
# copied listed in $tmp/copied, GuideLLM's run failing when $tmp/level-fails exists, and its result
# read as $tmp/result.json.
stub_client() {
  mkdir -p "$tmp/remote"
  echo '{"benchmarks": []}' >"$tmp/result.json"
  write_stub ssh "command=\${*: -1}
case \$command in
  'sh -c '*'docker version'*) [[ ! -e $(printf %q "$tmp/no-docker") ]] || exit 1; echo 1000:1000 ;;
  'getent ahostsv4 '*) [[ ! -e $(printf %q "$tmp/unresolved") ]] || exit 2; echo '<address> STREAM gb10-1' ;;
  'tailscale ping '*)
    if [[ -e $(printf %q "$tmp/relayed") ]]; then echo 'pong from gb10-1 (<address>) via DERP(fra) in 40ms'; exit 1; fi
    echo 'pong from gb10-1 (<address>) via <address>:41641 in 1ms' ;;
  'docker image inspect '*) [[ -e $(printf %q "$tmp/image-present") ]] ;;
  'mktemp '*) echo /tmp/hosting-bench.abc ;;
  'tee '*) cat >$(printf %q "$tmp/remote")/\"\${command##*/}\" ;;
  'tar '*) tar -tf - >>$(printf %q "$tmp/copied") ;;
  *' guidellm run '*) [[ ! -e $(printf %q "$tmp/level-fails") ]] || exit 3 ;;
  'docker exec '*' jq -c '*) cat $(printf %q "$tmp/result.json") ;;
esac"
}

client_calls() {
  calls | sed -n 's/^ssh -o BatchMode=yes -o ServerAliveInterval=30 framework-2 //p'
}

# The script the client's shell runs to start the container with the row's host at the address the
# client resolves.
# shellcheck disable=SC2016 # The client's shell expands it.
run_script='address=$(getent ahostsv4 "$1" | awk "NR == 1 { print \$1 }") && [ -n "$address" ] || exit 1; host=$1; shift; exec docker run --add-host "$host:$address" "$@"'

# Writes the rows scenario's file of <count> rows, each naming its own audio file under
# $tmp/media/, which exists unless its number is among those given: media_rows <count> [<n>...].
media_rows() {
  local count=$1 n
  shift
  write_rows_scenario 0
  mkdir -p "$tmp/media"
  seq 1 "$count" | jq -c --arg dir "$tmp/media" '{prompt: "p", audio: "\($dir)/a\(.).wav"}' \
    >"$tmp/rows.jsonl"
  for n in $(seq 1 "$count"); do
    [[ " $* " == *" $n "* ]] || touch "$tmp/media/a$n.wav"
  done
}

test_client_runs_each_level_in_a_container_on_the_client_and_brings_its_result_back() {
  serve_metrics "$clean_metrics"
  stub_client
  agent_cell --client framework-2 4 8
  assert_equal status "$status" 0
  assert_equal "local guidellm runs" "$(guidellm_calls)" ""
  local container run
  container=$(client_calls | sed -n 's/^.* sh gb10-1 --detach --name \([^ ]*\) .*/\1/p')
  [[ $container == hosting-bench-c-[0-9]* ]] || fail "container name: got [$container]"
  run="docker exec --user 1000:1000 --env HOME=/tmp --env GUIDELLM__SPEC__BACKEND__TARGET=http://gb10-1:8000 $container guidellm run -c /bench/scenario.yaml"
  assert_equal "client calls" "$(client_calls)" "sh -c 'docker version --format \"{{.Server.Version}}\" >/dev/null && echo \"\$(id -u):\$(id -g)\"'
tailscale ping --c 1 --timeout 5s gb10-1
getent ahostsv4 gb10-1
docker image inspect python:3.15.3-slim
mktemp -d -t hosting-bench.XXXXXX
tee /tmp/hosting-bench.abc/scenario.yaml
sh -c '$run_script' sh gb10-1 --detach --name $container --network host --volume /tmp/hosting-bench.abc:/bench python:3.15.3-slim sleep infinity
docker exec $container sh -c 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ffmpeg jq && pip install -q --no-cache-dir --root-user-action=ignore --extra-index-url https://download.pytorch.org/whl/cpu '\''guidellm[vision,audio]==0.9.0'\'''
$run --profile kind=concurrent,streams=4 --data kind=synthetic_text,prompt_tokens=65536,output_tokens=256 --seed kind=static,value=4 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=/bench/c-4.json
docker exec $container jq -c 'del(.benchmarks[]?.requests[]?[]?.request_args)' /bench/c-4.json
$run --profile kind=concurrent,streams=8 --data kind=synthetic_text,prompt_tokens=65536,output_tokens=256 --seed kind=static,value=8 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=/bench/c-8.json
docker exec $container jq -c 'del(.benchmarks[]?.requests[]?[]?.request_args)' /bench/c-8.json
docker rm --force $container
rm -rf /tmp/hosting-bench.abc
docker image rm python:3.15.3-slim"
  assert_equal scenario "$(cat "$tmp/remote/scenario.yaml")" "$(cat "$repo/bench/agent-capacity.yaml")"
  assert_equal "level 4 result" "$(cat "$tmp/out/c-4.json")" '{"benchmarks": []}'
  assert_equal "level 8 result" "$(cat "$tmp/out/c-8.json")" '{"benchmarks": []}'
  assert_contains stdout "$out" " sh gb10-1 --detach --name $container "
  assert_contains stdout "$out" "on framework-2: docker image rm python:3.15.3-slim"
}

test_client_leaves_an_image_the_level_did_not_pull() {
  serve_metrics "$clean_metrics"
  stub_client
  touch "$tmp/image-present"
  agent_cell --client framework-2 4
  assert_equal status "$status" 0
  assert_equal "image removed" "$(client_calls | grep -c '^docker image rm ')" 0
  assert_equal "last call" "$(client_calls | tail -n 1)" "rm -rf /tmp/hosting-bench.abc"
}

test_client_copies_each_levels_rows_and_the_files_they_name() {
  serve_metrics "$clean_metrics"
  media_rows 5
  stub_client
  run_cell --host framework-1 --alias audio --scenario "$tmp/rows.yaml" --cell a --output "$tmp/out" \
    --client framework-2 2:2 4:3
  assert_equal status "$status" 0
  assert_equal copied "$(cat "$tmp/copied")" "${tmp#/}/media/a1.wav
${tmp#/}/media/a2.wav
${tmp#/}/media/a3.wav
${tmp#/}/media/a4.wav
${tmp#/}/media/a5.wav"
  assert_equal "level 4 rows there" "$(jq -r .audio "$tmp/remote/a-4.jsonl" | paste -sd ' ')" \
    "/bench$tmp/media/a3.wav /bench$tmp/media/a4.wav /bench$tmp/media/a5.wav"
  assert_equal "level 4 rows here" "$(jq -r .audio "$tmp/out/a-4.jsonl" | paste -sd ' ')" \
    "$tmp/media/a3.wav $tmp/media/a4.wav $tmp/media/a5.wav"
  assert_contains calls "$(client_calls)" " --data kind=json_file,path=/bench/a-4.jsonl --seed"
  assert_contains stdout "$out" "on framework-2: 3 files of level 4's rows to /tmp/hosting-bench.abc"
}

test_client_removes_what_it_left_when_a_level_fails() {
  serve_metrics "$clean_metrics"
  stub_client
  touch "$tmp/level-fails"
  agent_cell --client framework-2 4 8
  assert_equal status "$status" 3
  assert_equal "levels run" "$(client_calls | grep -c ' guidellm run ')" 1
  assert_equal "results brought back" "$(client_calls | grep -c ' jq -c ')" 0
  assert_equal "last calls" "$(client_calls | tail -n 3 | sed 's/hosting-bench-c-[0-9]*/<container>/')" \
    "docker rm --force <container>
rm -rf /tmp/hosting-bench.abc
docker image rm python:3.15.3-slim"
}

assert_client_refused() {
  assert_equal status "$status" 2
  assert_contains stderr "$err" "$1"
  assert_equal "changes on the client" "$(client_calls | grep -cE '^(mktemp|docker run|tee|tar) |exec docker run')" 0
  assert_equal "guidellm runs" "$(guidellm_calls)" ""
}

test_client_refuses_the_rows_own_host_and_the_gateway() {
  serve_metrics "$clean_metrics"
  stub_client
  agent_cell --client gb10-1 4
  assert_client_refused "cell: --client gb10-1 is the row's host; a level runs from another"
  touch "$tmp/gateway-up"
  AI_GATEWAY_TOKEN=$gateway_key run_cell --host gb10-2 --alias vision \
    --scenario "$repo/bench/vision-capacity.yaml" --cell g --gateway https://gateway.example --client framework-2 4
  assert_client_refused "cell: --client doesn't take --gateway"
  assert_equal calls "$(calls)" ""
}

test_client_refuses_a_host_without_docker() {
  serve_metrics "$clean_metrics"
  stub_client
  touch "$tmp/no-docker"
  agent_cell --client framework-2 4
  assert_client_refused "cell: framework-2 doesn't answer over ssh with a Docker it can use"
}

test_client_refuses_a_relayed_path_to_the_row() {
  serve_metrics "$clean_metrics"
  stub_client
  touch "$tmp/relayed"
  agent_cell --client framework-2 4
  assert_client_refused "cell: framework-2's tailscale ping to gb10-1 doesn't answer direct; a level runs over a direct path"
  [[ $err != *"<address>"* ]] || fail "the refusal prints the ping's addresses"
}

test_client_refuses_a_row_host_the_client_does_not_resolve() {
  serve_metrics "$clean_metrics"
  stub_client
  touch "$tmp/unresolved"
  agent_cell --client framework-2 4
  assert_client_refused "cell: framework-2 doesn't resolve gb10-1"
}

test_client_runs_the_container_with_the_rows_host_at_the_address_the_client_resolves() {
  serve_metrics "$clean_metrics"
  stub_client
  agent_cell --client framework-2 4
  local script
  script=$(client_calls | sed -n "s/^sh -c '\\(.*\\)' sh gb10-1 --detach .*/\\1/p")
  mkdir -p "$tmp/fake"
  cat >"$tmp/fake/getent" <<'EOF'
#!/usr/bin/env bash
echo "<address> STREAM $2"
EOF
  cat >"$tmp/fake/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*"
EOF
  chmod +x "$tmp/fake/getent" "$tmp/fake/docker"
  assert_equal "docker run" "$(PATH=$tmp/fake:$PATH sh -c "$script" sh gb10-1 --detach x)" \
    "docker run --add-host gb10-1:<address> --detach x"
}

test_client_refuses_rows_naming_a_missing_file() {
  serve_metrics "$clean_metrics"
  media_rows 4 3
  stub_client
  run_cell --host framework-1 --alias audio --scenario "$tmp/rows.yaml" --cell a --output "$tmp/out" \
    --client framework-2 2:3
  assert_client_refused "cell: the levels' rows name $tmp/media/a3.wav, which is not a file"
  assert_equal calls "$(calls)" ""
}

run_tests
