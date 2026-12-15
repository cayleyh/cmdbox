#!/usr/bin/env bash
# test-xopencode.sh — Tests for bin/xopencode and the opencode profile.

set -euo pipefail

source "$(cd -P "$(dirname "$0")" && pwd -P)/lib.sh"

echo "=== opencode profile ==="

assert_ok "--profile opencode runs inside WORKDIR" "$PROJ" \
  "$CMDBOX" --profile opencode -- /bin/echo "ok"

assert_fail "--profile opencode still blocks sibling secret" "$PROJ" \
  "$CMDBOX" --profile opencode -- /bin/cat "$SIBLING_SECRET"

assert_fail "--profile opencode still blocks listing HOME" "$PROJ" \
  "$CMDBOX" --profile opencode -- /bin/ls "$USER_HOME"

echo ""
echo "=== xopencode server isolation ==="

# OpenCode: always runs a private --standalone server, never the shared service
FAKE_OC_BIN="$PROJ/.fake-opencode-bin"
mkdir -p "$FAKE_OC_BIN"
printf '#!/bin/sh\nprintf "%%s\\n" "$*"\n' > "$FAKE_OC_BIN/opencode"
chmod +x "$FAKE_OC_BIN/opencode"

if [ "$(cd "$PROJ" && PATH="$FAKE_OC_BIN:$PATH" "$XOPENCODE" run hi 2>/dev/null)" = "--standalone run hi" ]; then
  pass "xopencode passes --standalone to opencode"
else
  fail "xopencode did not pass --standalone to opencode"
fi

if [ "$(cd "$PROJ" && PATH="$FAKE_OC_BIN:$PATH" "$XOPENCODE" --standalone run 2>/dev/null)" = "--standalone run" ]; then
  pass "xopencode does not duplicate a user-supplied --standalone"
else
  fail "xopencode duplicated or dropped --standalone"
fi

assert_fail "xopencode rejects --server" "$PROJ" \
  env "PATH=$FAKE_OC_BIN:$PATH" "$XOPENCODE" --server http://127.0.0.1:49374
assert_fail "xopencode rejects --server=URL" "$PROJ" \
  env "PATH=$FAKE_OC_BIN:$PATH" "$XOPENCODE" run --server=http://127.0.0.1:49374
rm -rf "$FAKE_OC_BIN"

if command -v python3 >/dev/null 2>&1; then
  # A sandbox denial raises PermissionError (EPERM) whether or not anything
  # is listening, unlike ECONNREFUSED.
  OC_PORT_PROBE="import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(2)
try:
    s.connect(('127.0.0.1', 49374))
except PermissionError:
    sys.exit(0)
except OSError:
    pass
sys.exit(1)"
  assert_ok "--profile opencode blocks the OpenCode background service port" "$PROJ" \
    "$CMDBOX" --profile opencode -- python3 -c "$OC_PORT_PROBE"
  assert_fail "default profile does not block the OpenCode service port" "$PROJ" \
    "$CMDBOX" -- python3 -c "$OC_PORT_PROBE"
else
  skip "OpenCode service port test (python3 not found)"
fi

summary
