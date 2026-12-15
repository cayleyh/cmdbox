#!/usr/bin/env bash
# test-xclaude.sh — Tests for bin/xclaude and the claude profile.

set -euo pipefail

source "$(cd -P "$(dirname "$0")" && pwd -P)/lib.sh"

echo "=== claude profile ==="

assert_ok "--profile claude runs inside WORKDIR" "$PROJ" \
  "$CMDBOX" --profile claude -- /bin/echo "ok"

assert_fail "--profile claude still blocks sibling secret" "$PROJ" \
  "$CMDBOX" --profile claude -- /bin/cat "$SIBLING_SECRET"

assert_fail "--profile claude still blocks listing HOME" "$PROJ" \
  "$CMDBOX" --profile claude -- /bin/ls "$USER_HOME"

assert_ok "--profile claude redirects CLAUDE_CODE_TMPDIR to isolated TMPDIR" "$PROJ" \
  "$CMDBOX" --profile claude -- /bin/sh -c '[ -n "$CLAUDE_CODE_TMPDIR" ] && [ "$CLAUDE_CODE_TMPDIR" = "$TMPDIR" ] && mkdir -p "$CLAUDE_CODE_TMPDIR/claude-$(id -u)"'

summary
