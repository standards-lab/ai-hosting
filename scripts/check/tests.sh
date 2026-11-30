#!/usr/bin/env bash
# The check's tests step: runs every tests/*.test.sh, each even when an earlier one fails. Reads no
# network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

fail=0
for test in tests/*.test.sh; do
  bash "$test" || fail=1
done
exit "$fail"
