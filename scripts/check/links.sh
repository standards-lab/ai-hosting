#!/usr/bin/env bash
# The check's links step: every relative link in a tracked Markdown file resolves to a present
# file. Reads no network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

fail=0

links_without_scheme_or_anchor() {
  grep -oP '\]\(\K(?![a-z][a-z0-9+.-]*:|#)[^)\s]+' "$1"
}

check_relative_links() {
  local file dir target
  while IFS= read -r -d '' file; do
    dir=$(dirname "$file")
    while read -r target; do
      target=${target%%#*}
      [[ -z $target ]] && continue
      if [[ ! -e "$dir/$target" ]]; then
        echo "FAIL: $file: link $target does not resolve" >&2
        fail=1
      fi
    done < <(links_without_scheme_or_anchor "$file")
  done < <(git ls-files -z -- '*.md')
}

check_relative_links
exit "$fail"
