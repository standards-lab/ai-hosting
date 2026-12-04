#!/usr/bin/env bash
# The check's shellcheck step: shellchecks every tracked file whose first line is a sh or bash
# shebang. Reads no network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

scripts=()
while IFS= read -r -d '' file; do
  if grep -Eq '^#!.*\b(ba)?sh\b' < <(head -n 1 "$file"); then
    scripts+=("$file")
  fi
done < <(git ls-files -z)
((${#scripts[@]} == 0)) || shellcheck "${scripts[@]}"
