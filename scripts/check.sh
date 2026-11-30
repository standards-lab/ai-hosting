#!/usr/bin/env bash
# Runs the check's five steps in order, each a script under scripts/check/ that also runs
# alone: the shellcheck, links, lints, profiles, and tests steps. Every step runs even when an
# earlier one fails, and the check exits 1 if any did. Reads no network and writes nothing.
set -uo pipefail

fail=0
for step in shellcheck links lints profiles tests; do
  bash "$(dirname "$0")/check/$step.sh" || fail=1
done
exit "$fail"
