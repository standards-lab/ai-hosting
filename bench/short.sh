#!/usr/bin/env bash
# short runs a row's short level, in the bench environment, and reports whether the row holds it:
# one level of the row's scenario at its load target, through bench/cell.sh, for the duration
# bench/short.toml gives the alias. The load target is the row's in its class profile. The row
# holds when its /health answers before and after the level, the level has a successful request,
# and no request failed; it prints the level's figures, read by bench/levels.jq, which it records
# and never judges. When the row holds, it prints the hosting profile set that moves the row's
# validated_vllm to the vLLM pin in lib/vllm.env. It exits 0 when the row holds, 1 when it doesn't,
# 2 on a refusal before the level runs, and the cell runner's status when the level fails.
# --client runs the level from a throwaway container on that host, as the cell runner's --client
# does.
#
#   bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>] [--client <host>]
#
# See bench/README.md.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd) || exit
# shellcheck source=lib/profile.sh
source "$root/lib/profile.sh"

usage() {
  echo "short: $1" >&2
  echo "usage: bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>] [--client <host>]" >&2
  exit 2
}

refuse() {
  echo "short: $1" >&2
  exit 2
}

output=$root/.state/bench
while (($#)); do
  case $1 in
    --host | --alias | --cell | --output | --client)
      (($# >= 2)) || usage "$1 needs a value"
      case $1 in
        --host) host=$2 ;;
        --alias) alias=$2 ;;
        --cell) cell=$2 ;;
        --output) output=$2 ;;
        --client) client=$2 ;;
      esac
      shift 2
      ;;
    *) usage "unknown argument $1" ;;
  esac
done

[[ -v host ]] || usage "no --host"
[[ $host =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || usage "--host $host is not a short host name"
[[ -v alias ]] || usage "no --alias"
[[ -v cell ]] || usage "no --cell"
[[ $cell =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage "--cell $cell is not a file name"
[[ -n $output ]] || usage "--output is empty"

definitions=$root/bench/short.toml
short=$(hosting_yq -p toml -o json '.' "$definitions" | jq -c --arg alias "$alias" '.[$alias] // empty') ||
  exit
[[ -n $short ]] || refuse "bench/short.toml defines no short level for $alias"
for key in purpose scenario; do
  jq -e --arg key "$key" '.[$key] | type == "string" and . != ""' <<<"$short" >/dev/null ||
    refuse "bench/short.toml: $alias.$key is not a non-empty string"
done
jq -e '.seconds | type == "number" and . >= 1 and . == floor' <<<"$short" >/dev/null ||
  refuse "bench/short.toml: $alias.seconds is not a positive whole number"
jq -e '.rows | . == null or (type == "number" and . >= 1 and . == floor)' <<<"$short" >/dev/null ||
  refuse "bench/short.toml: $alias.rows is not a positive whole number"
purpose=$(jq -r .purpose <<<"$short")
scenario=$(jq -r .scenario <<<"$short")
seconds=$(jq -r .seconds <<<"$short")
rows=$(jq -r '.rows // ""' <<<"$short")

matches=()
for profile in "$root"/classes/*/profile.toml; do
  class=$(basename "$(dirname "$profile")")
  match=$(hosting_yq -p toml -o json '.' "$profile" |
    jq -c --arg alias "$alias" --arg class "$class" '.rows[]? | select(.alias == $alias)
      | {class: $class, port, target: .load.target}') || exit
  [[ -z $match ]] && continue
  hosting_profile_validate "$profile" "classes/$class/profile.toml" || exit 2
  matches+=("$match")
done
((${#matches[@]} == 1)) ||
  refuse "alias $alias is the alias of ${#matches[@]} rows in the class profiles, not 1"
class=$(jq -r .class <<<"${matches[0]}")
port=$(jq -r .port <<<"${matches[0]}")
target=$(jq -r .target <<<"${matches[0]}")

[[ -f $root/$scenario ]] || refuse "scenario $scenario is not a file"
kind=$(hosting_yq '.spec.profile.kind' "$root/$scenario") || exit 2
case $kind in
  concurrent) [[ $target =~ ^([1-9][0-9]*)\  ]] ;;
  constant) [[ $target =~ ([1-9][0-9]*)\ requests\ a\ second ]] ;;
  *) false ;;
esac || refuse "the $alias row's load target, $target, gives no level for the $kind scenario $scenario"
level=${BASH_REMATCH[1]}

descriptor=docs/hosts/$host.md
[[ -f $root/$descriptor ]] || refuse "$descriptor is not a file; a host's alias is in its descriptor"
served=$(awk '/^## / { within = $0 == "## Alias"; next }
  within && match($0, /`[^`]+`/) { print substr($0, RSTART + 1, RLENGTH - 2); exit }' \
  "$root/$descriptor")
[[ $served == "$alias" ]] || refuse "$descriptor gives the alias ${served:-none}, not $alias"

release=$(
  # shellcheck source=lib/vllm.env
  source "$root/lib/vllm.env" && echo "${VLLM_RELEASE:-}"
)
[[ $release =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || refuse "lib/vllm.env gives no vLLM release"

health=http://$host:$port/health
answers() {
  curl --silent --fail --max-time 5 --output /dev/null "$health"
}

echo "short level: $alias on $host${client:+ from $client}, $scenario at $level for $seconds s, vLLM $release"
if ! answers; then
  echo "doesn't hold: $health doesn't answer before the level; validated_vllm stays"
  exit 1
fi

"$root/bench/cell.sh" --host "$host" --alias "$alias" --scenario "$root/$scenario" --cell "$cell" \
  --output "$output" --seconds "$seconds" ${client:+--client "$client"} "$level${rows:+:$rows}" ||
  exit

table=$(jq -r --arg purpose "$purpose" -f "$root/bench/levels.jq" "$output/$cell-$level.json") ||
  exit
figures=$(awk '/^level [|] / { print; header = 1; next } header { print; exit }' <<<"$table")
IFS=/ read -r successful failed incomplete < <(awk -F ' [|] ' 'NR == 2 { print $2 }' <<<"$figures")
if ! [[ ${successful:-} =~ ^[0-9]+$ && ${failed:-} =~ ^[0-9]+$ && ${incomplete:-} =~ ^[0-9]+$ ]]; then
  echo "short: levels.jq gives no request counts for $output/$cell-$level.json" >&2
  exit 1
fi
echo "$figures"
echo "requests: $successful successful, $failed failed, $incomplete in flight at the level's end"

up=1
answers || up=0
if ((failed > 0)); then
  echo "doesn't hold: $failed failed requests; validated_vllm stays"
elif ((successful == 0)); then
  echo "doesn't hold: no request succeeded; validated_vllm stays"
elif ((!up)); then
  echo "doesn't hold: $health doesn't answer after the level; validated_vllm stays"
else
  echo "holds: HOSTING_CLASS=$class hosting profile set $alias validated_vllm=$release"
  exit 0
fi
exit 1
