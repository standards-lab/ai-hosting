#!/usr/bin/env bash
# The check's profiles step: validates every class profile with hosting profile validate. Reads no
# network.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit

fail=0

bin/hosting profile validate >/dev/null || fail=1
exit "$fail"
