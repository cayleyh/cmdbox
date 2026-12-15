#!/usr/bin/env bash
# test-xnetwork.sh — Tests for bin/xnetwork.

set -euo pipefail

source "$(cd -P "$(dirname "$0")" && pwd -P)/lib.sh"

echo "=== xnetwork ==="

assert_ok "xnetwork runs CLI commands inside WORKDIR without needing --" "$PROJ" \
  "$XNETWORK" /bin/sh -c 'echo offline > xnet.txt && [ "$(cat xnet.txt)" = "offline" ] && rm -f xnet.txt'

assert_fail "xnetwork blocks reading sibling secret" "$PROJ" \
  "$XNETWORK" /bin/cat "$SIBLING_SECRET"

assert_fail "xnetwork blocks listing HOME" "$PROJ" \
  "$XNETWORK" /bin/ls "$USER_HOME"

if command -v python3 >/dev/null 2>&1; then
  PY_BIN="$(command -v python3)"
  assert_fail "xnetwork blocks IP networking" "$PROJ" \
    "$XNETWORK" "$PY_BIN" -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.settimeout(2); s.connect(('127.0.0.1', 9))"
else
  assert_fail "xnetwork blocks curl outbound network" "$PROJ" \
    "$XNETWORK" /usr/bin/curl -sS --max-time 2 http://127.0.0.1:9
fi

if (cd "$PROJ" && "$XNETWORK" --print-profile | grep -q 'network : disabled'); then
  pass "xnetwork --print-profile confirms network is disabled"
else
  fail "xnetwork --print-profile did not report network disabled"
fi

assert_ok "xnetwork --strict runs core tools in WORKDIR" "$PROJ" \
  "$XNETWORK" --strict /bin/echo "ok"

assert_fail "xnetwork with no args exits non-zero" "$PROJ" \
  "$XNETWORK"

make_fake_brew

assert_ok "Homebrew symlink + pkgshare layout works for xnetwork" "$PROJ" \
  "$FAKE_BREW_BIN/xnetwork" /bin/echo "cellar xnet ok"

assert_fail "Homebrew symlink + pkgshare layout enforces sibling confinement" "$PROJ" \
  "$FAKE_BREW_BIN/xnetwork" /bin/cat "$SIBLING_SECRET"

summary
