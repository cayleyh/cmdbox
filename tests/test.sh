#!/usr/bin/env bash
# test.sh — Run every command's test script in order and report the results.

set -uo pipefail

TESTS_DIR="$(cd -P "$(dirname "$0")" && pwd -P)"
SCRIPTS=(
  test-cmdbox.sh
  test-cmdbox-audit.sh
  test-xnetwork.sh
  test-xclaude.sh
  test-xcodex.sh
  test-xopencode.sh
)

FAILED=()
for script in "${SCRIPTS[@]}"; do
  printf '\n##### %s #####\n' "$script"
  if ! "$TESTS_DIR/$script"; then
    FAILED+=("$script")
  fi
done

echo ""
if [ "${#FAILED[@]}" -gt 0 ]; then
  printf 'FAILED: %s\n' "${FAILED[@]}"
  exit 1
fi
echo "All test scripts passed."
