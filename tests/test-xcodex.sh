#!/usr/bin/env bash
# test-xcodex.sh — Tests for bin/xcodex and the codex profile.

set -euo pipefail

source "$(cd -P "$(dirname "$0")" && pwd -P)/lib.sh"

echo "=== codex profile ==="

assert_ok "--profile codex runs inside WORKDIR" "$PROJ" \
  "$CMDBOX" --profile codex -- /bin/echo "ok"

assert_fail "--profile codex still blocks sibling secret" "$PROJ" \
  "$CMDBOX" --profile codex -- /bin/cat "$SIBLING_SECRET"

assert_fail "--profile codex still blocks listing HOME" "$PROJ" \
  "$CMDBOX" --profile codex -- /bin/ls "$USER_HOME"

summary
