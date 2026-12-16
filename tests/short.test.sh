#!/usr/bin/env bash
# Tests for bench/short.sh, a row's short level, on a copy of the clone's bench/, docs/, and class
# profiles, with guidellm and curl stubbed and GuideLLM's result written from
# tests/bench/guidellm-0.9.0-result.json: the level of the row's scenario it runs at the load
# target for its duration, a level with no failed request on a row that answers before and after
# that holds and gives the hosting profile set moving validated_vllm, a level with failed requests
# or a row down before or after that doesn't, the level run from a client host with ssh stubbed, and
# what it refuses before the level runs.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/profile.sh
source "$repo/lib/profile.sh"

clean_metrics='vllm:prefix_cache_queries_total{engine="0"} 0.0
vllm:mm_cache_queries_total{engine="0"} 0.0'

# Copies the bench and the documents it reads into the clone, and stubs guidellm to write the
# result given, a jq filter over the 0.9.0 fixture's first level, to the path its run names. The
# curl stub answers /metrics with clean counters and /health unless $tmp/down-before exists before
# the level or $tmp/down-after after it.
prepare() {
  cp -R "$repo/bench" "$repo/docs" "$clone/"
  printf '%s\n' "$clean_metrics" >"$tmp/metrics"
  jq ".benchmarks |= [.[0] | ${result:-.}]" "$repo/tests/bench/guidellm-0.9.0-result.json" \
    >"$tmp/result.json"
  write_stub guidellm "touch $(printf %q "$tmp/ran")
for arg in \"\$@\"; do
  [[ \$arg == kind=json,path=* ]] && cp $(printf %q "$tmp/result.json") \"\${arg#kind=json,path=}\"
done"
  write_stub curl "case \"\$*\" in
  */health)
    if [[ -e $(printf %q "$tmp/ran") ]]; then down=$(printf %q "$tmp/down-after"); else down=$(printf %q "$tmp/down-before"); fi
    [[ ! -e \$down ]] || exit 7 ;;
  *) cat $(printf %q "$tmp/metrics") ;;
esac"
}

run_short() {
  run "$clone/bench/short.sh" --output "$tmp/out" "$@"
}

short() {
  prepare
  run_short "$@"
}

guidellm_calls() {
  calls | grep '^guidellm '
}

agent_short() {
  short --host gb10-1 --alias agent --cell s
}

write_rows() {
  mkdir -p "$clone/.state/bench/docinfer"
  seq 1 "$2" | jq -c '{prompt: "p"}' >"$clone/.state/bench/docinfer/$1"
}

test_agent_runs_its_scenario_at_its_load_target_for_five_minutes() {
  agent_short
  assert_equal status "$status" 0
  assert_equal calls "$(guidellm_calls)" "guidellm run -c $clone/bench/agent-sessions.yaml --profile kind=concurrent,streams=4 --data kind=synthetic_text,turns=4,first_prompt_tokens=8192,prompt_tokens=512,output_tokens=512 --seed kind=static,value=4 --constraint kind=max_duration,seconds=300 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=$tmp/out/s-4.json"
  assert_equal health "$(calls | grep -c '^curl .*http://gb10-1:8000/health$')" 2
}

test_a_level_with_no_failed_request_holds_and_moves_validated_vllm() {
  agent_short
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_equal stdout "$out" "short level: agent on gb10-1, bench/agent-sessions.yaml at 4 for 300 s, vLLM v0.35.0
$(jq -r --arg purpose agent -f "$repo/bench/levels.jq" "$tmp/out/s-4.json" | grep -A1 '^level | ')
requests: 32 successful, 0 failed, 2 in flight at the level's end
holds: HOSTING_CLASS=gb10 hosting profile set agent validated_vllm=v0.35.0"
}

test_the_figures_are_recorded_and_never_judged() {
  local result='.metrics.inter_token_latency_ms.successful.median = 400'
  agent_short
  assert_equal status "$status" 0
  assert_contains stdout "$out" " | 400.00 | "
  assert_contains stdout "$out" " | MISSES
requests: 32 successful, 0 failed, 2 in flight at the level's end
holds: "
}

test_the_move_names_the_pin_the_level_ran_on() {
  sed -i 's/^VLLM_RELEASE=.*/VLLM_RELEASE=v0.36.1/' "$clone/lib/vllm.env"
  agent_short
  assert_equal status "$status" 0
  assert_contains stdout "$out" "holds: HOSTING_CLASS=gb10 hosting profile set agent validated_vllm=v0.36.1"
}

test_a_level_with_failed_requests_does_not_hold() {
  local result='.metrics.request_totals.errored = 3'
  agent_short
  assert_equal status "$status" 1
  assert_contains stdout "$out" "requests: 32 successful, 3 failed, 2 in flight at the level's end
doesn't hold: 3 failed requests; validated_vllm stays"
  [[ $out != *"profile set"* ]] || fail "a level that doesn't hold moves validated_vllm"
}

test_a_level_with_no_successful_request_does_not_hold() {
  local result='.metrics.request_totals.successful = 0'
  agent_short
  assert_equal status "$status" 1
  assert_contains stdout "$out" "doesn't hold: no request succeeded; validated_vllm stays"
}

test_a_row_down_before_the_level_does_not_hold_and_runs_no_level() {
  prepare
  touch "$tmp/down-before"
  run_short --host gb10-1 --alias agent --cell s
  assert_equal status "$status" 1
  assert_equal stdout "$out" "short level: agent on gb10-1, bench/agent-sessions.yaml at 4 for 300 s, vLLM v0.35.0
doesn't hold: http://gb10-1:8000/health doesn't answer before the level; validated_vllm stays"
  assert_equal calls "$(guidellm_calls)" ""
}

test_a_row_down_after_the_level_does_not_hold() {
  prepare
  touch "$tmp/down-after"
  run_short --host gb10-1 --alias agent --cell s
  assert_equal status "$status" 1
  assert_contains stdout "$out" "requests: 32 successful, 0 failed, 2 in flight at the level's end
doesn't hold: http://gb10-1:8000/health doesn't answer after the level; validated_vllm stays"
  [[ $out != *"profile set"* ]] || fail "a row down after the level moves validated_vllm"
}

test_embedding_runs_its_rate_for_five_minutes() {
  local result='.config.strategy = {type_: "constant", rate: 78}'
  short --host framework-2 --alias embedding --cell e
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=constant,rate=78 "
  assert_contains calls "$(guidellm_calls)" "--constraint kind=max_duration,seconds=300 --backend"
  assert_contains stdout "$out" "holds: HOSTING_CLASS=strix-halo hosting profile set embedding validated_vllm=v0.35.0"
}

test_vision_runs_its_rows_at_32_streams_for_570_seconds() {
  local result='.config.strategy.streams = 32'
  write_rows dense-pages.jsonl 280
  short --host gb10-2 --alias vision --cell v
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=concurrent,streams=32 --data kind=json_file,path=$tmp/out/v-32.jsonl"
  assert_contains calls "$(guidellm_calls)" "--constraint kind=max_duration,seconds=570 --backend"
  assert_equal "level rows" "$(wc -l <"$tmp/out/v-32.jsonl")" 280
  assert_contains stdout "$out" "holds: HOSTING_CLASS=gb10 hosting profile set vision validated_vllm=v0.35.0"
}

test_audio_runs_its_rows_at_48_streams_for_five_minutes() {
  local result='.config.strategy.streams = 48'
  write_rows windows-30.jsonl 900
  short --host framework-1 --alias audio --cell a
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=concurrent,streams=48 --data kind=json_file,path=$tmp/out/a-48.jsonl"
  assert_contains calls "$(guidellm_calls)" "--constraint kind=max_duration,seconds=300 --backend"
  assert_equal "level rows" "$(wc -l <"$tmp/out/a-48.jsonl")" 900
  assert_contains stdout "$out" "holds: HOSTING_CLASS=strix-halo hosting profile set audio validated_vllm=v0.35.0"
}

test_client_runs_the_level_from_the_client_and_reads_its_result_here() {
  prepare
  cp "$repo/mise.bench.toml" "$clone/"
  write_stub ssh "case \${*: -1} in
  'sh -c '*) echo 1000:1000 ;;
  'tailscale ping '*) echo 'pong from gb10-1 (<address>) via <address>:41641 in 1ms' ;;
  'mktemp '*) echo /tmp/hosting-bench.abc ;;
  *' guidellm run '*) touch $(printf %q "$tmp/ran") ;;
  'docker exec '*' jq -c '*) cat $(printf %q "$tmp/result.json") ;;
  'tee '* | 'tar '*) cat >/dev/null ;;
esac"
  run_short --host gb10-1 --alias agent --cell s --client framework-2
  assert_equal status "$status" 0
  assert_equal "local guidellm runs" "$(guidellm_calls)" ""
  assert_contains calls "$(calls | grep '^ssh .* guidellm run ')" " framework-2 docker exec "
  assert_contains calls "$(calls | grep '^ssh .* guidellm run ')" "--profile kind=concurrent,streams=4 "
  assert_contains calls "$(calls | grep '^ssh .* guidellm run ')" "--constraint kind=max_duration,seconds=300 --backend"
  assert_contains stdout "$out" "short level: agent on gb10-1 from framework-2, bench/agent-sessions.yaml at 4 for 300 s, vLLM v0.35.0"
  assert_contains stdout "$out" "requests: 32 successful, 0 failed, 2 in flight at the level's end
holds: HOSTING_CLASS=gb10 hosting profile set agent validated_vllm=v0.35.0"
  assert_equal health "$(calls | grep -c '^curl .*http://gb10-1:8000/health$')" 2
}

test_client_on_the_rows_own_host_is_refused() {
  prepare
  run_short --host gb10-1 --alias agent --cell s --client gb10-1
  assert_equal status "$status" 2
  assert_contains stderr "$err" "cell: --client gb10-1 is the row's host; a level runs from another"
  assert_equal calls "$(guidellm_calls)" ""
}

assert_refused() {
  assert_equal status "$status" 2
  assert_equal stdout "$out" ""
  assert_equal "$1" "$err" "$2"
  assert_equal calls "$(calls)" ""
}

test_a_host_whose_descriptor_serves_another_alias_is_refused() {
  short --host gb10-2 --alias agent --cell s
  assert_refused stderr "short: docs/hosts/gb10-2.md gives the alias vision, not agent"
}

test_a_host_without_a_descriptor_is_refused() {
  short --host gb10-3 --alias agent --cell s
  assert_refused stderr "short: docs/hosts/gb10-3.md is not a file; a host's alias is in its descriptor"
}

test_a_short_level_without_a_duration_is_refused() {
  prepare
  hosting_yq -p toml -o toml -i 'del(.agent.seconds)' "$clone/bench/short.toml"
  run_short --host gb10-1 --alias agent --cell s
  assert_refused stderr "short: bench/short.toml: agent.seconds is not a positive whole number"
}

test_an_invalid_profile_is_refused_before_the_level_runs() {
  hosting_yq -p toml -o toml -i '.rows[0].validated_vllm = "v0.33.0"' "$clone/classes/gb10/profile.toml"
  short --host gb10-1 --alias agent --cell s
  assert_refused stderr "hosting: classes/gb10/profile.toml: rows[0].validated_vllm: v0.33.0 is older than measured_vllm, v0.34.0"
}

test_an_alias_with_no_short_level_is_refused() {
  short --host gb10-1 --alias frontier --cell s
  assert_refused stderr "short: bench/short.toml defines no short level for frontier"
}

test_a_missing_argument_is_refused() {
  short --host gb10-1 --alias agent
  assert_equal status "$status" 2
  assert_equal calls "$(calls)" ""
  assert_contains stderr "$err" "short: no --cell
usage: bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>] [--client <host>]"
}

run_tests
