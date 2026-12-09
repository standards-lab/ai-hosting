#!/usr/bin/env bash
# short runs a row's short level, in the bench environment, and reports whether the row holds it:
# one level of the row's scenario at its load target, through bench/cell.sh, read by
# bench/levels.jq against the figure the findings cell its load target cites records at that
# level. The level, scenario, cell, and figure are the alias's in bench/short.toml; the load target
# is the row's in its class profile; the run noise is the widest within-session spread the host's
# descriptor, docs/hosts/<host>.md, gives. The row holds when its figure is within the run noise of
# the recorded one, or better, and its floor verdict is the recorded level's or better; then it
# prints the hosting profile set that moves the row's validated_vllm to the vLLM pin in
# lib/vllm.env. It exits 0 when the row holds, 1 when it doesn't, 2 on a refusal before the level
# runs, and the cell runner's status when the level fails.
#
#   bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>]
#
# See bench/README.md.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd) || exit
# shellcheck source=lib/profile.sh
source "$root/lib/profile.sh"

usage() {
  echo "short: $1" >&2
  echo "usage: bench/short.sh --host <host> --alias <alias> --cell <cell> [--output <dir>]" >&2
  exit 2
}

refuse() {
  echo "short: $1" >&2
  exit 2
}

output=$root/.state/bench
while (($#)); do
  case $1 in
    --host | --alias | --cell | --output)
      (($# >= 2)) || usage "$1 needs a value"
      case $1 in
        --host) host=$2 ;;
        --alias) alias=$2 ;;
        --cell) cell=$2 ;;
        --output) output=$2 ;;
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
for key in purpose scenario cell column figure better; do
  jq -e --arg key "$key" '.[$key] | type == "string" and . != ""' <<<"$short" >/dev/null ||
    refuse "bench/short.toml: $alias.$key is not a non-empty string"
done
purpose=$(jq -r .purpose <<<"$short")
scenario=$(jq -r .scenario <<<"$short")
findings=$(jq -r .cell <<<"$short")
column=$(jq -r .column <<<"$short")
figure=$(jq -r .figure <<<"$short")
better=$(jq -r .better <<<"$short")
seconds=$(jq -r '.seconds // ""' <<<"$short")
rows=$(jq -r '.rows // ""' <<<"$short")
label=$(jq -r '.row // ""' <<<"$short")
[[ $better == lower || $better == higher ]] ||
  refuse "bench/short.toml: $alias.better is $better, not lower or higher"
[[ $findings =~ ^(docs/findings/[a-z]+\.md)#([a-z0-9-]+)$ ]] ||
  refuse "bench/short.toml: $alias.cell $findings is not docs/findings/<purpose>.md#<cell>"
findings_file=${BASH_REMATCH[1]}
anchor=${BASH_REMATCH[2]}

matches=()
for profile in "$root"/classes/*/profile.toml; do
  class=$(basename "$(dirname "$profile")")
  match=$(hosting_yq -p toml -o json '.' "$profile" |
    jq -c --arg alias "$alias" --arg class "$class" '.rows[]? | select(.alias == $alias)
      | {class: $class, target: .load.target, source: .load.source}') || exit
  [[ -z $match ]] && continue
  hosting_profile_validate "$profile" "classes/$class/profile.toml" || exit 2
  matches+=("$match")
done
((${#matches[@]} == 1)) ||
  refuse "alias $alias is the alias of ${#matches[@]} rows in the class profiles, not 1"
class=$(jq -r .class <<<"${matches[0]}")
target=$(jq -r .target <<<"${matches[0]}")
cited=$(jq -r .source <<<"${matches[0]}")

[[ $cited == *"$findings_file"* && $cited =~ \#$anchor([^a-z0-9-]|$) ]] ||
  refuse "the $alias row's load target cites no $findings; bench/short.toml reads its short level there"

[[ -f $root/$scenario ]] || refuse "scenario $scenario is not a file"
kind=$(hosting_yq '.spec.profile.kind' "$root/$scenario") || exit 2
case $kind in
  concurrent) [[ $target =~ ^([1-9][0-9]*)\  ]] ;;
  constant) [[ $target =~ ([1-9][0-9]*)\ requests\ a\ second ]] ;;
  *) false ;;
esac || refuse "the $alias row's load target, $target, gives no level for the $kind scenario $scenario"
level=${BASH_REMATCH[1]}
label=${label:-$level}

[[ -f $root/$findings_file ]] || refuse "$findings_file is not a file"
recorded=$(awk -v anchor="$anchor" -v column="$column" -v label="$label" '
  function cells(line, out,   n, i, parts) {
    n = split(line, parts, "|")
    for (i = 2; i < n; i++) {
      gsub(/^ +| +$/, "", parts[i])
      out[i - 1] = parts[i]
    }
    return n - 2
  }
  /^## / { section = substr($0, 4); gsub(/ /, "-", section); within = tolower(section) == anchor; table = 0; next }
  !within { next }
  !/^\|/ { table = 0; next }
  table == 0 {
    split("", header)
    width = cells($0, header)
    at = 0; floor = 0
    for (i = 1; i <= width; i++) {
      if (header[i] == column) at = i
      if (header[i] == "Floor") floor = i
    }
    table = 1
    next
  }
  table == 1 { table = 2; next }
  at && cells($0, row) && row[1] == label {
    value = row[at]
    gsub(/,/, "", value)
    print value "\t" (floor ? tolower(row[floor]) : "-")
    exit
  }' "$root/$findings_file")
[[ $recorded =~ ^[0-9]+(\.[0-9]+)?$'\t'(meets|misses|-)$ ]] ||
  refuse "$findings holds no $column for $label in a table"
recorded_figure=${recorded%%$'\t'*}
recorded_floor=${recorded#*$'\t'}

descriptor=docs/hosts/$host.md
[[ -f $root/$descriptor ]] || refuse "$descriptor is not a file; a host's run noise is in its descriptor"
served=$(awk '/^## / { within = $0 == "## Alias"; next }
  within && match($0, /`[^`]+`/) { print substr($0, RSTART + 1, RLENGTH - 2); exit }' \
  "$root/$descriptor")
[[ $served == "$alias" ]] || refuse "$descriptor gives the alias ${served:-none}, not $alias"
noise=$(awk '/^## / { within = $0 == "## Run noise"; item = 0; next }
  !within { next }
  /^- / { item = index($0, "- **Within-session**:") == 1 }
  /^$/ { item = 0 }
  item {
    line = $0
    while (match(line, /[0-9]+(\.[0-9]+)?%/)) {
      n = substr(line, RSTART, RLENGTH - 1) + 0
      if (n > widest) widest = n
      line = substr(line, RSTART + RLENGTH)
    }
  }
  END { if (widest > 0) print widest }' "$root/$descriptor")
[[ -n $noise ]] || refuse "$descriptor gives no within-session run noise"

release=$(
  # shellcheck source=lib/vllm.env
  source "$root/lib/vllm.env" && echo "${VLLM_RELEASE:-}"
)
[[ $release =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || refuse "lib/vllm.env gives no vLLM release"

args=(--host "$host" --alias "$alias" --scenario "$root/$scenario" --cell "$cell" --output "$output")
[[ -z $seconds ]] || args+=(--seconds "$seconds")
"$root/bench/cell.sh" "${args[@]}" "$level${rows:+:$rows}" || exit

table=$(jq -r --arg purpose "$purpose" -f "$root/bench/levels.jq" "$output/$cell-$level.json") ||
  exit
read -r measured verdict < <(awk -F ' [|] ' -v figure="$figure" '
  /^level [|] / { for (i = 1; i <= NF; i++) if ($i == figure) at = i; header = 1; next }
  header && at { print $at, $NF; exit }' <<<"$table")
[[ -n ${measured:-} ]] || refuse "levels.jq gives no $figure for $output/$cell-$level.json"
verdict=${verdict,,}

echo "short level: $alias on $host, $scenario at $level, vLLM $release"
awk -v measured="$measured" -v recorded="$recorded_figure" -v better="$better" \
  -v noise="$noise" -v figure="$figure" -v findings="$findings" -v host="$host" \
  -v verdict="$verdict" -v recorded_floor="$recorded_floor" '
  BEGIN {
    held = measured ~ /^[0-9]+(\.[0-9]+)?$/
    if (held) {
      worse = better == "lower" ? (measured - recorded) / recorded : (recorded - measured) / measured
      worse *= 100
      held = worse <= noise + 1e-9
      gap = worse > 0 ? sprintf("%.2f%% worse", worse) : sprintf("%.2f%% better", -worse)
    } else gap = "no reading"
    printf "%s: %s, recorded %s in %s: %s, %s %s'\''s run noise of %s%%\n", figure, measured,
      recorded, findings, gap, (held ? "within" : "outside"), host, noise
    if (recorded_floor == "-") {
      printf "floor: %s, the recorded cell gives none\n", verdict
    } else {
      printf "floor: %s, recorded %s\n", verdict, recorded_floor
      if (recorded_floor == "meets" && verdict != "meets") held = 0
    }
    exit !held
  }'
held=$?
if ((held == 0)); then
  echo "holds: HOSTING_CLASS=$class hosting profile set $alias validated_vllm=$release"
else
  echo "doesn't hold: validated_vllm stays"
  exit 1
fi
