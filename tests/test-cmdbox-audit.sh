#!/usr/bin/env bash
# test-cmdbox-audit.sh — Tests for bin/cmdbox-audit.

set -euo pipefail

source "$(cd -P "$(dirname "$0")" && pwd -P)/lib.sh"

echo "=== cmdbox-audit ==="

assert_ok "cmdbox-audit passes in project directory" "$PROJ" \
  "$CMDBOX_AUDIT"

assert_ok "cmdbox-audit --strict --no-net passes in project directory" "$PROJ" \
  "$CMDBOX_AUDIT" --strict --no-net

summary
