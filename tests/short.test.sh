#!/usr/bin/env bash
# Tests for bench/short.sh, a row's short level, on a copy of the clone's bench/, docs/, and class
# profiles, with guidellm and curl stubbed and GuideLLM's result written from
# tests/bench/guidellm-0.9.0-result.json: the level of the row's scenario it runs at the load
# target, a level within the host's run noise of the recorded figure with the floor met that holds
# and gives the hosting profile set moving validated_vllm, a level outside the run noise or below
# the floor that doesn't, and what it refuses before the level runs.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
# shellcheck source=lib/profile.sh
source "$repo/lib/profile.sh"

clean_metrics='vllm:prefix_cache_queries_total{engine="0"} 0.0
vllm:mm_cache_queries_total{engine="0"} 0.0'

# Copies the bench and the documents it reads into the clone, and stubs guidellm to write the
# result given, a jq filter over the 0.9.0 fixture's first level, to the path its run names.
prepare() {
  cp -R "$repo/bench" "$repo/docs" "$clone/"
  printf '%s\n' "$clean_metrics" >"$tmp/metrics"
  jq ".benchmarks |= [.[0] | ${result:-.}]" "$repo/tests/bench/guidellm-0.9.0-result.json" \
    >"$tmp/result.json"
  write_stub guidellm "for arg in \"\$@\"; do
  [[ \$arg == kind=json,path=* ]] && cp $(printf %q "$tmp/result.json") \"\${arg#kind=json,path=}\"
done"
  write_stub curl "cat $(printf %q "$tmp/metrics")"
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

with_itl() {
  result=".metrics.inter_token_latency_ms.successful.median = $1"
}

write_rows() {
  mkdir -p "$clone/.state/bench/docinfer"
  seq 1 "$2" | jq -c '{prompt: "p"}' >"$clone/.state/bench/docinfer/$1"
}

test_agent_runs_its_scenario_at_its_load_target() {
  local result
  with_itl 49.94
  agent_short
  assert_equal status "$status" 0
  assert_equal calls "$(guidellm_calls)" "guidellm run -c $clone/bench/agent-sessions.yaml --profile kind=concurrent,streams=4 --data kind=synthetic_text,turns=4,first_prompt_tokens=8192,prompt_tokens=512,output_tokens=512 --seed kind=static,value=4 --backend kind=openai_http,model=agent --tokenizer kind=huggingface_auto,model=openai/gpt-oss-120b --output kind=json,path=$tmp/out/s-4.json"
}

test_a_level_within_the_widest_run_noise_holds_and_moves_validated_vllm() {
  local result
  with_itl 50.70
  agent_short
  assert_equal status "$status" 0
  assert_equal stderr "$err" ""
  assert_contains stdout "$out" "short level: agent on gb10-1, bench/agent-sessions.yaml at 4, vLLM v0.35.0
ITL med ms: 50.70, recorded 49.94 in docs/findings/agent.md#agent-sessions: 1.52% worse, within gb10-1's run noise of 1.81%
floor: meets, recorded meets
holds: HOSTING_CLASS=gb10 hosting profile set agent validated_vllm=v0.35.0"
}

test_the_move_names_the_pin_the_level_ran_on() {
  local result
  with_itl 49.00
  sed -i 's/^VLLM_RELEASE=.*/VLLM_RELEASE=v0.36.1/' "$clone/lib/vllm.env"
  agent_short
  assert_equal status "$status" 0
  assert_contains stdout "$out" "1.88% better, within"
  assert_contains stdout "$out" "holds: HOSTING_CLASS=gb10 hosting profile set agent validated_vllm=v0.36.1"
}

test_a_level_outside_the_run_noise_does_not_hold() {
  local result
  with_itl 51.00
  agent_short
  assert_equal status "$status" 1
  assert_contains stdout "$out" "ITL med ms: 51.00, recorded 49.94 in docs/findings/agent.md#agent-sessions: 2.12% worse, outside gb10-1's run noise of 1.81%
floor: meets, recorded meets
doesn't hold: validated_vllm stays"
  [[ $out != *"profile set"* ]] || fail "a level that doesn't hold moves validated_vllm"
}

test_embedding_runs_its_rate_for_two_minutes_and_holds() {
  local result='.config.strategy = {type_: "constant", rate: 78}
    | .metrics.requests_per_second.successful.mean = 77.5
    | .metrics.prompt_tokens_per_second.successful.mean = 39600'
  short --host framework-2 --alias embedding --cell e
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=constant,rate=78 "
  assert_contains calls "$(guidellm_calls)" "--constraint kind=max_duration,seconds=120 --backend"
  assert_contains stdout "$out" "req/s: 77.500, recorded 77.963 in docs/findings/embedding.md#e5-target: 0.60% worse, within framework-2's run noise of 2.66%
floor: meets, recorded meets
holds: HOSTING_CLASS=strix-halo hosting profile set embedding validated_vllm=v0.35.0"
}

test_a_level_below_the_floor_does_not_hold() {
  local result='.config.strategy = {type_: "constant", rate: 78}
    | .metrics.requests_per_second.successful.mean = 77.5
    | .metrics.prompt_tokens_per_second.successful.mean = 4000'
  short --host framework-2 --alias embedding --cell e
  assert_equal status "$status" 1
  assert_contains stdout "$out" "within framework-2's run noise of 2.66%
floor: misses, recorded meets
doesn't hold: validated_vllm stays"
}

test_vision_reads_its_itl_and_no_floor_its_cell_does_not_record() {
  local result='.config.strategy.streams = 32
    | .metrics.inter_token_latency_ms.successful.median = 141.5
    | .requests.successful |= map(.request_end_time = .request_start_time + 140)'
  write_rows dense-pages.jsonl 120
  short --host gb10-2 --alias vision --cell v
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=concurrent,streams=32 --data kind=json_file,path=$tmp/out/v-32.jsonl"
  assert_contains calls "$(guidellm_calls)" "--constraint kind=max_duration,seconds=120 --backend"
  assert_equal "level rows" "$(wc -l <"$tmp/out/v-32.jsonl")" 120
  assert_contains stdout "$out" "ITL med ms: 141.50, recorded 141.23 in docs/findings/vision.md#dense-1120-high: 0.19% worse, within gb10-2's run noise of 1.5%
floor: misses, the recorded cell gives none
holds: HOSTING_CLASS=gb10 hosting profile set vision validated_vllm=v0.35.0"
}

test_audio_reads_its_second_half_rate_against_a_recorded_level_that_misses_the_floor() {
  # shellcheck disable=SC2016 # $s is jq's, bound in the filter.
  local result='.config.strategy.streams = 48 | .duration = 90 | .start_time as $s
    | .requests.successful = [range(99)
      | {request_start_time: $s, request_end_time: ($s + 60), input_metrics: {audio_seconds: 29}}]'
  write_rows windows-30.jsonl 600
  short --host framework --alias audio --cell a
  assert_equal status "$status" 0
  assert_contains calls "$(guidellm_calls)" "--profile kind=concurrent,streams=48 --data kind=json_file,path=$tmp/out/a-48.jsonl"
  assert_contains stdout "$out" "2nd half req/s: 2.200, recorded 2.133 in docs/findings/audio.md#audio-real-30s: 3.05% better, within framework's run noise of 4.4%
floor: misses, recorded misses
holds: HOSTING_CLASS=strix-halo hosting profile set audio validated_vllm=v0.35.0"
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
  assert_refused stderr "short: docs/hosts/gb10-3.md is not a file; a host's run noise is in its descriptor"
}

test_a_host_whose_descriptor_gives_no_run_noise_is_refused() {
  prepare
  sed -i 's/^- \*\*Within-session\*\*:.*/- **Within-session**: not measured./; /^  figure the verdict reads/d' \
    "$clone/docs/hosts/gb10-1.md"
  run_short --host gb10-1 --alias agent --cell s
  assert_refused stderr "short: docs/hosts/gb10-1.md gives no within-session run noise"
}

test_a_cell_the_load_target_does_not_cite_is_refused() {
  prepare
  sed -i 's|docs/findings/agent.md#agent-sessions|docs/findings/agent.md#agent-capacity|' \
    "$clone/bench/short.toml"
  run_short --host gb10-1 --alias agent --cell s
  assert_refused stderr "short: the agent row's load target cites no docs/findings/agent.md#agent-capacity; bench/short.toml reads its short level there"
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
usage: bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>]"
}

run_tests
