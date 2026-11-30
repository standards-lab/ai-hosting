#!/usr/bin/env bash
# The check's shellcheck step: shellchecks every tracked file whose first line is a sh or bash
# shebang. Reads no network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

fail=0

shellcheck_scripts() {
  local file scripts=()
  while IFS= read -r -d '' file; do
    if head -n 1 "$file" | grep -Eq '^#!.*\b(ba)?sh\b'; then
      scripts+=("$file")
    fi
  done < <(git ls-files -z)
  if ((${#scripts[@]})); then
    shellcheck "${scripts[@]}" || fail=1
  fi
}

shellcheck_scripts
exit "$fail"
