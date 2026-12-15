# cmdbox

A lightweight, auditable set of scripts for running semi-trusted CLI programs and AI coding agents inside macOS's built-in Seatbelt sandbox (`/usr/bin/sandbox-exec`), confined to the **current project directory and its subdirectories**.

## Install

### Option 1: Homebrew (from this local directory)

Modern Homebrew installs local formulas through a local tap (a git repo). From this directory:

```zsh
# Tap this local directory and install
brew tap local/cmdbox "$(pwd)"
brew install --HEAD local/cmdbox/cmdbox
```

This installs `cmdbox`, `cmdbox-audit`, `xnetwork`, `xclaude`, `xcodex`, and `xopencode` onto your `PATH` (in `/opt/homebrew/bin`).

To pull in later local commits:

```zsh
brew update && brew reinstall local/cmdbox/cmdbox
```

To uninstall:

```zsh
brew uninstall cmdbox && brew untap local/cmdbox
```

*(Tip for active local editing: instead of `brew tap`, you can symlink the tap directory so `brew reinstall local/cmdbox/cmdbox` reads commits straight from this folder without needing `brew update`:)*

```zsh
mkdir -p "$(brew --repository)/Library/Taps/local"
ln -s "$(pwd)" "$(brew --repository)/Library/Taps/local/homebrew-cmdbox"
brew install --HEAD local/cmdbox/cmdbox
```

### Option 2: Direct `PATH` (no Homebrew)

Add `bin/` directly to your `PATH` (for example in `~/.zshrc`):

```zsh
export PATH="/Users/username/path/to/cmdbox/bin:$PATH"
```

## Usage

Run any command confined to the current project directory:

```zsh
cd /path/to/your/project

# Offline sandbox (restricted filesystem + NO network)
xnetwork python3 script.py
xnetwork npm test
xnetwork --strict /bin/sh -c 'ls -la'
xnetwork --clean-env python3 untrusted.py

# Standard sandbox (current dir + Homebrew + read-only user toolchains + network)
cmdbox npm test
cmdbox python3 script.py

# Strict mode: minimal macOS system tools only (no Homebrew, no user toolchains)
cmdbox --strict --no-net /bin/sh -c 'ls -la'

# Scrub inherited environment variables (prevents leaking AWS_*, GITHUB_TOKEN, etc.)
cmdbox --clean-env --keep-env ANTHROPIC_API_KEY --profile claude claude

# Inspect the exact Seatbelt profile that will be enforced
cmdbox --print-profile
xnetwork --print-profile

# Verify confinement live in the current directory
cmdbox-audit
cmdbox-audit --no-net
cmdbox-audit --strict --no-net
```

### AI Coding Agents

Convenience wrappers run each agent confined to the current directory while allowing only that agent's own config/auth/state directories (still blocking `~/.ssh`, `~/.aws`, sibling projects, Keychain, clipboard, etc.). Normal agent CLI arguments pass straight through:

```zsh
xclaude
xclaude --resume
xclaude -p "summarize this codebase" --model sonnet
xcodex
xopencode

# Forward cmdbox flags (e.g. --clean-env or --no-net) before the agent args:
xclaude --clean-env --keep-env ANTHROPIC_API_KEY --resume
```

#### OpenCode

OpenCode v2 runs tool calls in a shared background server on `127.0.0.1:49374` by default, which would either escape the sandbox or be reused across directories. To keep each session confined, `xopencode`:

- Always passes `--standalone`, so OpenCode starts a private server as a child process that inherits the sandbox and exits with the session.
- Rejects `--server <url>`, which would send tool calls to an outside server.
- Blocks outbound connections to port `49374` in `agent-opencode.sb` as a backstop if the background service is reached some other way.

The port block only covers the default port. If you set a custom port in OpenCode's service config, use `xopencode` rather than `cmdbox --profile opencode -- opencode` directly.

## Custom Profiles & Commands

You can add your own tool-specific profiles without modifying `cmdbox` itself. Any non-built-in `--profile <name>` is loaded on top of the `default` profile (current directory + isolated `TMPDIR` + read-only OS/Homebrew/toolchains).

### 1. Create a Seatbelt profile fragment (`.sb`)

`cmdbox` looks for `<name>` (alphanumeric, `-`, `_`) in this order:

1. Repo profiles (for local forks / contributors): `profiles/agent-<name>.sb` or `profiles/<name>.sb`
2. User profiles (recommended for Homebrew installs): `~/.config/cmdbox/profiles/<name>.sb` (respects `$XDG_CONFIG_HOME`)

Inside your `.sb` file, these parameters are automatically bound by `cmdbox`:

- `(param "HOME")` — canonical `$HOME` path
- `(param "HOME_REGEX")` — POSIX ERE-escaped `$HOME` path (for `(regex ...)` rules)
- `(param "WORKDIR")` — canonical current project directory
- `(param "TMPDIR")` — isolated per-run temporary directory

Example — adding **Google Antigravity CLI (`agy`)** support in `~/.config/cmdbox/profiles/antigravity.sb` (`~/.local/bin/agy` is already readable via the default read-only toolchains profile):

```scheme
;; Allow stat() traversal on intermediate parent dirs (no directory listing)
(allow file-read-metadata
  (literal (string-append (param "HOME") "/.gemini"))
  (literal (string-append (param "HOME") "/.agents")))

;; Read-only access to shared personal rules, MCP config, and global skills
(allow file-read*
  (subpath (string-append (param "HOME") "/.gemini/config"))
  (subpath (string-append (param "HOME") "/.agents/skills"))
  (literal (string-append (param "HOME") "/.gemini/AGENTS.md"))
  (literal (string-append (param "HOME") "/.gemini/GEMINI.md")))

;; Read/write ONLY to Antigravity CLI's own state and settings directories
(allow file-read* file-write*
  (subpath (string-append (param "HOME") "/.gemini/antigravity-cli"))
  (subpath (string-append (param "HOME") "/.gemini/antigravity")))
```

> **Tip:** Prefer `file-read*` (read-only) unless the tool truly needs to write state. Keep intermediate parents (`~/.gemini`, `~/.config`, `~/Library`, etc.) restricted to `file-read-metadata` with `literal` so the tool can traverse paths without listing sibling directories.

### 2. Create a custom wrapper command

Save an executable wrapper (for example `~/bin/xagy` or `bin/xagy` in your fork):

```bash
#!/usr/bin/env bash
set -euo pipefail

CMDBOX_FLAGS=(--profile antigravity)
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-net|--clean-env|--print-profile)
      CMDBOX_FLAGS+=("$1"); shift ;;
    --keep-env)
      [ "$#" -ge 2 ] || { echo "xagy: --keep-env requires a variable name" >&2; exit 2; }
      CMDBOX_FLAGS+=("$1" "$2"); shift 2 ;;
    --keep-env=*)
      CMDBOX_FLAGS+=("$1"); shift ;;
    --) shift; break ;;
    *) break ;;
  esac
done

exec cmdbox "${CMDBOX_FLAGS[@]}" -- agy "$@"
```

Make it executable (`chmod +x ~/bin/xagy`). If you are adding it directly to this repo for Homebrew installation, also add `"bin/xagy"` to the `bin.install` list in `Formula/cmdbox.rb` and reinstall.

### 3. Inspect and audit your profile

```zsh
# Review the full assembled Seatbelt profile
cmdbox --profile antigravity --print-profile

# Verify confinement live in a project directory
cmdbox-audit --profile antigravity
```

## Security Model

`cmdbox` enforces a **deny-by-default** macOS Seatbelt policy (`(deny default)`) — everything is blocked unless explicitly allowed:

- **Read/write access:** Restricted to the current directory (`$PWD`) and a private per-run `$TMPDIR` (deleted on exit). Refuses to run in broad directories like `$HOME`, `/`, or `/tmp`, and intentionally provides no `--ro`/`--rw` flags.
- **No filesystem snooping:** `$HOME`, sibling projects, `/private/tmp`, `/Volumes`, `/Applications`, `~/.ssh`, `~/.aws`, etc. cannot be listed or read. Symlinks pointing outside `$PWD` are blocked by the kernel; parent directories get `stat`-only metadata traversal, never directory listing.
- **Read-only runtimes:** Minimal macOS system paths — plus Homebrew and common user toolchains (`nvm`, `rustup`, `pyenv`, `uv`, `mise`, etc.) outside `--strict` — are strictly read-only, excluding credential files (`~/.cargo/credentials*`, `~/.npmrc`, `~/.netrc`). Tool caches and `GIT_CONFIG_GLOBAL` are redirected into the private `$TMPDIR`.
- **IPC & side-channel isolation:** Blocks Keychain, Clipboard (`pbpaste`/`pbcopy`), Spotlight (`mdfind`), AppleScript (`osascript`), LaunchServices, and host Unix sockets outside `$PWD`/`$TMPDIR` (e.g. `ssh-agent`, Docker). Process signaling is scoped to the sandbox.
- **Network:** `xnetwork` (and `cmdbox --no-net`) blocks all IP networking and DNS. `cmdbox` allows IP/DNS and TLS trust evaluation by default.

## Notes & Caveats

- **Inherited environment variables**: By default, `cmdbox` and `xnetwork` inherit your shell's environment variables so `PATH` and tool configs work seamlessly. If your shell exports sensitive tokens (`AWS_SECRET_ACCESS_KEY`, `GITHUB_TOKEN`, etc.) that the command should not see, use `--clean-env` (with `--keep-env VAR` for any specific variable it needs).
- **Network + project files**: With `cmdbox` (network enabled), a sandboxed process can still read files *inside the current project directory* and send them over the network. Use `xnetwork` whenever a command does not need network access.
- **macOS `sandbox-exec` status**: Apple marks `sandbox-exec` as deprecated in its man page, though it remains the standard built-in macOS Seatbelt CLI used by developer sandboxes. Every profile in `profiles/` is plain text and easy to inspect or update across macOS upgrades.
