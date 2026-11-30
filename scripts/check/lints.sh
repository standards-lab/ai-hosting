#!/usr/bin/env bash
# The check's lints step: runs lint-context, lint-references, scripts/lint-secrets.sh,
# scripts/lint-bench.sh, and scripts/lint-go-ai-profiles.sh, each even when an earlier one fails.
# Reads no network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

fail=0

run_lint() {
  if ! command -v "$1" >/dev/null; then
    echo "FAIL: $1 is not on PATH; run mise install" >&2
    fail=1
    return
  fi
  "$1" || fail=1
}

run_lint lint-context
run_lint lint-references
scripts/lint-secrets.sh || fail=1
scripts/lint-bench.sh || fail=1
scripts/lint-go-ai-profiles.sh || fail=1
exit "$fail"
