#!/usr/bin/env bash
# The check runs its five steps in order, each runnable alone: scripts/check/shellcheck.sh, every
# tracked sh or bash script passes shellcheck; scripts/check/links.sh, every relative Markdown link
# resolves; scripts/check/lints.sh, lint-context, lint-references, lint-secrets, lint-bench, and
# lint-go-ai-profiles pass; scripts/check/profiles.sh, hosting profile validate passes on every
# class profile; and scripts/check/tests.sh, every tests/*.test.sh passes. Every step runs even
# when an earlier one fails, and the check exits 1 if any step fails. Reads no network and writes
# nothing.
set -uo pipefail

fail=0
for step in shellcheck links lints profiles tests; do
  bash "$(dirname "$0")/check/$step.sh" || fail=1
done
exit "$fail"
