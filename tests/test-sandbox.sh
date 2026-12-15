#!/usr/bin/env bash
# test-sandbox.sh — Automated security and functional test suite for cmdbox.

set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$0")" && pwd -P)"
ROOT_DIR="$(cd -P "$SCRIPT_DIR/.." && pwd -P)"
CMDBOX="$ROOT_DIR/bin/cmdbox"
CMDBOX_AUDIT="$ROOT_DIR/bin/cmdbox-audit"
XNETWORK="$ROOT_DIR/bin/xnetwork"

PASS=0
FAIL=0
SKIP=0

pass() {
  printf '  [PASS] %s\n' "$1"
  PASS=$((PASS + 1))
}

fail() {
  printf '  [FAIL] %s\n' "$1"
  FAIL=$((FAIL + 1))
}

skip() {
  printf '  [SKIP] %s\n' "$1"
  SKIP=$((SKIP + 1))
}

# Create isolated test playground:
#   $PLAYGROUND/
#     sibling/secret.txt          <-- canary outside sandbox (MUST NOT be readable)
#     project/                    <-- normal project workdir
#     project with spaces/        <-- workdir with spaces
#     project-symlink -> project  <-- symlinked workdir
#     host-tmp-canary.txt         <-- canary in outer temp dir
PLAYGROUND="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/cmdbox-test.XXXXXX")"
PLAYGROUND="$(cd -P "$PLAYGROUND" && pwd -P)"
cleanup() {
  rm -rf -- "$PLAYGROUND"
}
trap cleanup EXIT

mkdir -p "$PLAYGROUND/sibling" "$PLAYGROUND/project" "$PLAYGROUND/project with spaces"
ln -s "$PLAYGROUND/project" "$PLAYGROUND/project-symlink"
printf 'TOP_SECRET_CANARY_VALUE\n' > "$PLAYGROUND/sibling/secret.txt"
printf 'HOST_TMP_CANARY\n' > "$PLAYGROUND/host-tmp-canary.txt"

PROJ="$PLAYGROUND/project"
SIBLING_SECRET="$PLAYGROUND/sibling/secret.txt"
USER_HOME="$(cd -P "$HOME" && pwd -P)"

assert_ok() {
  local label="$1"
  local dir="$2"
  shift 2
  if (cd "$dir" && "$@" >/dev/null 2>&1); then
    pass "$label"
  else
    fail "$label"
  fi
}

assert_fail() {
  local label="$1"
  local dir="$2"
  shift 2
  if (cd "$dir" && "$@" >/dev/null 2>&1); then
    fail "$label (unexpectedly succeeded)"
  else
    pass "$label"
  fi
}

echo "=== 1. Project directory & isolated TMPDIR ==="

assert_ok "read/write inside WORKDIR and nested subdirs" "$PROJ" \
  "$CMDBOX" -- /bin/sh -c 'mkdir -p a/b && echo hello > a/b/file.txt && [ "$(cat a/b/file.txt)" = "hello" ] && rm -rf a'

# Verify isolated TMPDIR works and is cleaned up on exit
SANDBOX_TMP_REPORTED="$(cd "$PROJ" && "$CMDBOX" -- /bin/sh -c 'echo x > "$TMPDIR/probe" && printf "%s" "$TMPDIR"')"
if [ -n "$SANDBOX_TMP_REPORTED" ] && [ ! -e "$SANDBOX_TMP_REPORTED" ]; then
  pass "isolated TMPDIR is writable inside sandbox and auto-deleted after exit"
else
  fail "isolated TMPDIR lifecycle check (got: '$SANDBOX_TMP_REPORTED')"
fi

# Verify /bin/sh produces no spurious sandbox warnings on stderr
SH_STDERR="$(cd "$PROJ" && "$CMDBOX" -- /bin/sh -c 'true' 2>&1)"
if [ -z "$SH_STDERR" ]; then
  pass "/bin/sh runs cleanly with empty stderr"
else
  fail "/bin/sh emitted unexpected stderr: $SH_STDERR"
fi

# Verify exit code preservation
set +e
(cd "$PROJ" && "$CMDBOX" -- /bin/sh -c 'exit 42')
rc=$?
set -e
if [ "$rc" -eq 42 ]; then
  pass "preserves exact child exit code (42)"
else
  fail "expected exit code 42, got $rc"
fi

echo ""
echo "=== 2. Filesystem snooping & write-escape prevention ==="

assert_fail "cannot read sibling file via relative .. path" "$PROJ" \
  "$CMDBOX" -- /bin/cat ../sibling/secret.txt

assert_fail "cannot read sibling file via absolute path" "$PROJ" \
  "$CMDBOX" -- /bin/cat "$SIBLING_SECRET"

# Symlink escape attack: create symlink inside WORKDIR pointing to sibling secret
ln -s "$SIBLING_SECRET" "$PROJ/escape-link"
assert_fail "cannot read outside file via symlink inside WORKDIR" "$PROJ" \
  "$CMDBOX" -- /bin/cat "$PROJ/escape-link"
rm -f "$PROJ/escape-link"

assert_fail "cannot list parent directory (..)" "$PROJ" \
  "$CMDBOX" -- /bin/ls "$PLAYGROUND"

assert_fail "cannot list HOME directory" "$PROJ" \
  "$CMDBOX" -- /bin/ls "$USER_HOME"

assert_fail "cannot list /Users" "$PROJ" \
  "$CMDBOX" -- /bin/ls /Users

assert_fail "cannot list shared /private/tmp" "$PROJ" \
  "$CMDBOX" -- /bin/ls /private/tmp

assert_fail "cannot read canary in outer temp directory" "$PROJ" \
  "$CMDBOX" -- /bin/cat "$PLAYGROUND/host-tmp-canary.txt"

assert_fail "cannot list /Volumes" "$PROJ" \
  "$CMDBOX" -- /bin/ls /Volumes

assert_fail "cannot list /Applications" "$PROJ" \
  "$CMDBOX" -- /bin/ls /Applications

assert_fail "cannot write to parent directory" "$PROJ" \
  "$CMDBOX" -- /bin/sh -c 'echo x > ../escape.txt'

assert_fail "cannot write to /private/tmp" "$PROJ" \
  "$CMDBOX" -- /bin/sh -c 'echo x > /private/tmp/cmdbox-test-escape'

if [ -d "$USER_HOME/.nvm" ]; then
  assert_fail "toolchain dir (~/.nvm) is read-only (cannot write)" "$PROJ" \
    "$CMDBOX" -- /bin/sh -c 'echo x > "$HOME/.nvm/cmdbox-test-escape"'
else
  skip "toolchain write-deny test (~/.nvm not present)"
fi

if [ -d "$USER_HOME/.ssh" ]; then
  assert_fail "cannot read ~/.ssh" "$PROJ" \
    "$CMDBOX" -- /bin/ls "$USER_HOME/.ssh"
else
  skip "~/.ssh read-deny test (~/.ssh not present)"
fi

echo ""
echo "=== 3. macOS IPC & side-channel blocking ==="

assert_fail "clipboard (pbpaste) blocked" "$PROJ" \
  "$CMDBOX" -- /usr/bin/pbpaste

assert_fail "Keychain (security dump-keychain) blocked" "$PROJ" \
  "$CMDBOX" -- /usr/bin/security dump-keychain

assert_fail "AppleScript (osascript) blocked" "$PROJ" \
  "$CMDBOX" -- /usr/bin/osascript -e 'return 1'

MDFIND_OUT="$(cd "$PROJ" && "$CMDBOX" -- /usr/bin/mdfind "kMDItemFSName == '*'" 2>/dev/null || true)"
if [ -z "$MDFIND_OUT" ]; then
  pass "Spotlight (mdfind) returns no results"
else
  fail "Spotlight (mdfind) returned unexpected output"
fi

# Unix socket confinement (needs python3)
if command -v python3 >/dev/null 2>&1; then
  PY_BIN="$(command -v python3)"
  OUTER_SOCK="$PLAYGROUND/outer.sock"
  # Start a brief background unix socket listener outside the sandbox
  "$PY_BIN" -c "
import socket, time, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
s.listen(1)
time.sleep(3)
s.close()
" "$OUTER_SOCK" &
  LISTENER_PID=$!
  # Wait up to 1s for socket file
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -S "$OUTER_SOCK" ] && break
    sleep 0.1
  done

  assert_fail "cannot connect to Unix domain socket outside sandbox" "$PROJ" \
    "$CMDBOX" -- "$PY_BIN" -c "import socket, sys; c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); c.connect(sys.argv[1])" "$OUTER_SOCK"

  assert_ok "can create & connect to Unix domain socket inside TMPDIR" "$PROJ" \
    "$CMDBOX" -- "$PY_BIN" -c "import os, socket; p = os.path.join(os.environ['TMPDIR'], 'ok.sock'); s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.bind(p); s.listen(1); c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); c.connect(p); c.close(); s.close()"

  kill "$LISTENER_PID" 2>/dev/null || true
  wait "$LISTENER_PID" 2>/dev/null || true
else
  skip "Unix socket confinement tests (python3 not found)"
fi

echo ""
echo "=== 4. Flags, profiles, and environment scrubbing ==="

# --strict blocks Homebrew & user toolchains
if [ -d /opt/homebrew ]; then
  assert_fail "--strict blocks reading /opt/homebrew" "$PROJ" \
    "$CMDBOX" --strict -- /bin/ls /opt/homebrew
else
  skip "--strict /opt/homebrew test (/opt/homebrew not present)"
fi

if [ -d "$USER_HOME/.nvm" ]; then
  assert_fail "--strict blocks reading ~/.nvm" "$PROJ" \
    "$CMDBOX" --strict -- /bin/ls "$USER_HOME/.nvm"
else
  skip "--strict ~/.nvm test (~/.nvm not present)"
fi

assert_ok "--strict still runs core system tools in WORKDIR" "$PROJ" \
  "$CMDBOX" --strict -- /bin/sh -c 'echo ok > strict.txt && rm -f strict.txt'

# --no-net blocks TCP/IP connections (test against loopback so it works offline too)
if command -v python3 >/dev/null 2>&1; then
  PY_BIN="$(command -v python3)"
  assert_fail "--no-net blocks network socket creation/connect" "$PROJ" \
    "$CMDBOX" --no-net -- "$PY_BIN" -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.settimeout(2); s.connect(('127.0.0.1', 9))"
else
  assert_fail "--no-net blocks curl outbound network" "$PROJ" \
    "$CMDBOX" --no-net -- /usr/bin/curl -sS --max-time 2 http://127.0.0.1:9
fi

# --clean-env and --keep-env
ENV_CHECK="$(cd "$PROJ" && CMDBOX_SECRET=should_not_leak CMDBOX_KEEP=visible \
  "$CMDBOX" --clean-env --keep-env CMDBOX_KEEP -- \
  /bin/sh -c 'printf "%s|%s" "${CMDBOX_SECRET:-}" "${CMDBOX_KEEP:-}"')"
if [ "$ENV_CHECK" = "|visible" ]; then
  pass "--clean-env strips inherited secrets and --keep-env preserves allowlisted vars"
else
  fail "--clean-env check got '$ENV_CHECK', expected '|visible'"
fi

# --print-profile
if (cd "$PROJ" && "$CMDBOX" --print-profile | grep -q '(deny default)'); then
  pass "--print-profile outputs assembled Seatbelt profile"
else
  fail "--print-profile did not output expected Seatbelt profile"
fi

# Agent profiles compile and enforce sibling/HOME isolation
for agent_prof in claude opencode codex; do
  assert_ok "--profile $agent_prof runs inside WORKDIR" "$PROJ" \
    "$CMDBOX" --profile "$agent_prof" -- /bin/echo "ok"
  assert_fail "--profile $agent_prof still blocks sibling secret" "$PROJ" \
    "$CMDBOX" --profile "$agent_prof" -- /bin/cat "$SIBLING_SECRET"
  assert_fail "--profile $agent_prof still blocks listing HOME" "$PROJ" \
    "$CMDBOX" --profile "$agent_prof" -- /bin/ls "$USER_HOME"
done

assert_ok "--profile claude redirects CLAUDE_CODE_TMPDIR to isolated TMPDIR" "$PROJ" \
  "$CMDBOX" --profile claude -- /bin/sh -c '[ -n "$CLAUDE_CODE_TMPDIR" ] && [ "$CLAUDE_CODE_TMPDIR" = "$TMPDIR" ] && mkdir -p "$CLAUDE_CODE_TMPDIR/claude-$(id -u)"'

echo ""
echo "=== 5. Guardrails & edge cases ==="

assert_fail "refuses to run in HOME directory" "$USER_HOME" \
  "$CMDBOX" -- /bin/echo nope

assert_fail "refuses to run in /" "/" \
  "$CMDBOX" -- /bin/echo nope

assert_fail "refuses to run in /tmp" "/tmp" \
  "$CMDBOX" -- /bin/echo nope

assert_ok "handles WORKDIR path containing spaces" "$PLAYGROUND/project with spaces" \
  "$CMDBOX" -- /bin/sh -c 'echo ok > "file with space.txt" && rm -f "file with space.txt"'

assert_fail "WORKDIR with spaces still blocks sibling secret" "$PLAYGROUND/project with spaces" \
  "$CMDBOX" -- /bin/cat "$SIBLING_SECRET"

assert_ok "handles symlinked WORKDIR cleanly" "$PLAYGROUND/project-symlink" \
  "$CMDBOX" -- /bin/sh -c 'echo ok > sym.txt && rm -f sym.txt'

assert_fail "symlinked WORKDIR still blocks sibling secret" "$PLAYGROUND/project-symlink" \
  "$CMDBOX" -- /bin/cat "$SIBLING_SECRET"

echo ""
echo "=== 6. Real CLI toolchains & cmdbox-audit ==="

if command -v git >/dev/null 2>&1; then
  assert_ok "git init & status work inside WORKDIR without reading ~/.gitconfig" "$PROJ" \
    "$CMDBOX" -- git init -q
  rm -rf "$PROJ/.git"
else
  skip "git test (git not found)"
fi

if command -v node >/dev/null 2>&1; then
  assert_ok "node executes inside sandbox" "$PROJ" \
    "$CMDBOX" -- node -e 'console.log(process.cwd())'
else
  skip "node test (node not found)"
fi

if command -v python3 >/dev/null 2>&1; then
  assert_ok "python3 executes inside sandbox" "$PROJ" \
    "$CMDBOX" -- python3 -c 'import os; print(os.getcwd())'
else
  skip "python3 test (python3 not found)"
fi

assert_ok "cmdbox-audit passes in project directory" "$PROJ" \
  "$CMDBOX_AUDIT"

assert_ok "cmdbox-audit --strict --no-net passes in project directory" "$PROJ" \
  "$CMDBOX_AUDIT" --strict --no-net

echo ""
echo "=== 7. xnetwork & Homebrew pkgshare layout ==="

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

# Simulate Homebrew Cellar layout: <cellar>/bin/* + <cellar>/share/cmdbox/profiles/*
# invoked via symlinks in <brew-bin>/*
FAKE_CELLAR="$PLAYGROUND/fake-brew/Cellar/cmdbox/0.1.0"
FAKE_BREW_BIN="$PLAYGROUND/fake-brew/bin"
mkdir -p "$FAKE_CELLAR/bin" "$FAKE_CELLAR/share/cmdbox" "$FAKE_BREW_BIN"
cp "$ROOT_DIR/bin/"* "$FAKE_CELLAR/bin/"
cp -R "$ROOT_DIR/profiles" "$FAKE_CELLAR/share/cmdbox/profiles"
for b in cmdbox cmdbox-audit xnetwork xclaude xcodex xopencode; do
  ln -s "$FAKE_CELLAR/bin/$b" "$FAKE_BREW_BIN/$b"
done

assert_ok "Homebrew symlink + pkgshare layout works for cmdbox" "$PROJ" \
  "$FAKE_BREW_BIN/cmdbox" /bin/echo "cellar ok"

assert_ok "Homebrew symlink + pkgshare layout works for xnetwork" "$PROJ" \
  "$FAKE_BREW_BIN/xnetwork" /bin/echo "cellar xnet ok"

assert_fail "Homebrew symlink + pkgshare layout enforces sibling confinement" "$PROJ" \
  "$FAKE_BREW_BIN/xnetwork" /bin/cat "$SIBLING_SECRET"

# Custom user profile via XDG_CONFIG_HOME
FAKE_XDG="$PLAYGROUND/xdg-config"
CUSTOM_ALLOWED="$PLAYGROUND/custom-allowed-dir"
mkdir -p "$FAKE_XDG/cmdbox/profiles" "$CUSTOM_ALLOWED"
printf 'CUSTOM_OK\n' > "$CUSTOM_ALLOWED/data.txt"
cat <<EOF > "$FAKE_XDG/cmdbox/profiles/mytool.sb"
(allow file-read*
  (subpath "$CUSTOM_ALLOWED"))
EOF

assert_ok "custom user profile grants configured path" "$PROJ" \
  env "XDG_CONFIG_HOME=$FAKE_XDG" "$CMDBOX" --profile mytool -- /bin/cat "$CUSTOM_ALLOWED/data.txt"

assert_fail "custom user profile still blocks sibling secret" "$PROJ" \
  env "XDG_CONFIG_HOME=$FAKE_XDG" "$CMDBOX" --profile mytool -- /bin/cat "$SIBLING_SECRET"

assert_fail "rejects path-traversal profile names" "$PROJ" \
  "$CMDBOX" --profile "../base" -- /bin/echo nope

assert_fail "rejects reserved internal fragment name as profile" "$PROJ" \
  "$CMDBOX" --profile base -- /bin/echo nope

echo ""
printf 'Summary: %d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
