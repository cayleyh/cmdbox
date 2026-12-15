# lib.sh — Shared helpers and test playground for the cmdbox test scripts.
#
# Source from a test script; call `summary` as its last line.

LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -P "$LIB_DIR/.." && pwd -P)"
CMDBOX="$ROOT_DIR/bin/cmdbox"
CMDBOX_AUDIT="$ROOT_DIR/bin/cmdbox-audit"
XNETWORK="$ROOT_DIR/bin/xnetwork"
XCLAUDE="$ROOT_DIR/bin/xclaude"
XCODEX="$ROOT_DIR/bin/xcodex"
XOPENCODE="$ROOT_DIR/bin/xopencode"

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

# Simulate Homebrew Cellar layout: <cellar>/bin/* + <cellar>/share/cmdbox/profiles/*
# invoked via symlinks in $FAKE_BREW_BIN/*
make_fake_brew() {
  local cellar="$PLAYGROUND/fake-brew/Cellar/cmdbox/0.1.0"
  local b
  FAKE_BREW_BIN="$PLAYGROUND/fake-brew/bin"
  mkdir -p "$cellar/bin" "$cellar/share/cmdbox" "$FAKE_BREW_BIN"
  cp "$ROOT_DIR/bin/"* "$cellar/bin/"
  cp -R "$ROOT_DIR/profiles" "$cellar/share/cmdbox/profiles"
  for b in cmdbox cmdbox-audit xnetwork xclaude xcodex xopencode; do
    ln -s "$cellar/bin/$b" "$FAKE_BREW_BIN/$b"
  done
}

summary() {
  echo ""
  printf 'Summary: %d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
  [ "$FAIL" -eq 0 ]
}
