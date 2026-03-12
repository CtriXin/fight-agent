#!/usr/bin/env bash
set -euo pipefail

# fight-agent preflight — produce adapter cache for project-local review orchestration
# Usage: preflight.sh [--json] [--refresh] [--ttl-seconds N] [--project-root DIR]

usage() {
  cat >&2 <<'EOF'
Usage: preflight.sh [--json] [--refresh] [--ttl-seconds N] [--project-root DIR]

Options:
  --json               Print JSON
  --refresh            Ignore cached result for this run
  --ttl-seconds N      Cache TTL in seconds (default: 900, 0 disables cache)
  --project-root DIR   Write cache under DIR/.ai/cache/preflight/adapters.json
EOF
  exit 64
}

JSON_MODE="false"
FORCE_REFRESH="false"
TTL_SECONDS="${FIGHT_PREFLIGHT_TTL_SECONDS:-900}"
PROJECT_ROOT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)
      JSON_MODE="true"
      shift
      ;;
    --refresh)
      FORCE_REFRESH="true"
      shift
      ;;
    --ttl-seconds)
      [[ $# -lt 2 ]] && usage
      TTL_SECONDS="$2"
      shift 2
      ;;
    --project-root)
      [[ $# -lt 2 ]] && usage
      PROJECT_ROOT="$2"
      shift 2
      ;;
    *)
      usage
      ;;
  esac
done

[[ "$TTL_SECONDS" =~ ^[0-9]+$ ]] || usage

if [[ -z "$PROJECT_ROOT" ]]; then
  PROJECT_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
fi

PROJECT_ROOT="$(cd "$PROJECT_ROOT" && pwd)"

C_RESET='\033[0m'
C_BOLD='\033[1m'
C_GREEN='\033[1;32m'
C_RED='\033[1;31m'
C_YELLOW='\033[1;33m'
C_CYAN='\033[1;36m'
C_DIM='\033[2m'

ok()   { printf "${C_GREEN}  ✓${C_RESET} %s\n" "$1"; }
fail() { printf "${C_RED}  ✗${C_RESET} %s\n" "$1"; }
warn() { printf "${C_YELLOW}  ⚠${C_RESET} %s\n" "$1"; }
info() { printf "${C_DIM}  ℹ${C_RESET} %s\n" "$1"; }

now_epoch() { date +%s; }
now_iso() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

CACHE_DIR="$PROJECT_ROOT/.ai/cache/preflight"
CACHE_FILE="$CACHE_DIR/adapters.json"
CACHE_SOURCE="fresh"
CACHE_AGE_SECONDS=0

_run_with_timeout() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 5 "$@" 2>&1
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout 5 "$@" 2>&1
  else
    "$@" 2>&1
  fi
}

_probe_cli_version() {
  local cli="$1"
  local raw=""

  raw=$(_run_with_timeout "$cli" --version || true)
  raw=$(printf '%s' "$raw" | sed 's/\x1b\[[0-9;]*m//g; s/\x1b\[[0-9;]*[A-Za-z]//g')
  printf '%s' "$raw" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1
}

_probe_claude_auth() {
  local raw=""

  raw=$(_run_with_timeout claude auth status || true)
  [[ -z "$raw" ]] && { printf 'unknown'; return; }

  python3 - "$raw" <<'PYEOF'
import json
import sys

raw = sys.argv[1]
try:
    data = json.loads(raw)
except Exception:
    print("unknown")
    raise SystemExit(0)

status = data.get("loggedIn")
if status is True:
    print("true")
elif status is False:
    print("false")
else:
    print("unknown")
PYEOF
}

_probe_codex_auth() {
  local raw=""

  raw=$(_run_with_timeout codex login status || true)
  raw=$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]')

  if [[ "$raw" == *"not logged in"* || "$raw" == *"logged out"* || "$raw" == *"not authenticated"* ]]; then
    printf 'false'
  elif [[ "$raw" == *"logged in"* ]]; then
    printf 'true'
  else
    printf 'unknown'
  fi
}

_is_available() {
  local installed="$1"
  local authenticated="$2"

  [[ "$installed" == "true" && "$authenticated" != "false" ]]
}

_select_recommended() {
  if [[ "$_codex_available" == "true" ]]; then
    printf 'codex'
  elif [[ "$_claude_available" == "true" ]]; then
    printf 'claude'
  else
    printf 'none'
  fi
}

_set_mode_flags() {
  _can_review=false
  _cross_model=false

  [[ "$_claude_available" == "true" || "$_codex_available" == "true" ]] && _can_review=true
  [[ "$_claude_available" == "true" && "$_codex_available" == "true" ]] && _cross_model=true

  if [[ "$_cross_model" == "true" ]]; then
    EXIT_CODE=0
  elif [[ "$_can_review" == "true" ]]; then
    EXIT_CODE=2
  else
    EXIT_CODE=3
  fi
}

_load_cache() {
  [[ "$TTL_SECONDS" == "0" ]] && return 1
  [[ "$FORCE_REFRESH" == "true" ]] && return 1
  [[ -f "$CACHE_FILE" ]] || return 1

  local shell_assignments=""
  shell_assignments="$(
    python3 - "$CACHE_FILE" "$TTL_SECONDS" "$(now_epoch)" <<'PYEOF'
import json
import pathlib
import shlex
import sys

cache_path = pathlib.Path(sys.argv[1])
ttl = int(sys.argv[2])
now = int(sys.argv[3])

try:
    data = json.loads(cache_path.read_text())
except Exception:
    raise SystemExit(1)

checked_at = int(data.get("checked_at_epoch", -1))
if checked_at < 0:
    raise SystemExit(1)

age = now - checked_at
if age < 0 or age > ttl:
    raise SystemExit(1)

def fmt_bool(value):
    return "true" if value else "false"

def fmt_auth(value):
    if value is None:
        return "unknown"
    return "true" if value else "false"

def emit(name, value):
    print(f"{name}={shlex.quote(str(value))}")

claude = data.get("adapters", {}).get("claude", {})
codex = data.get("adapters", {}).get("codex", {})

emit("_claude_installed", fmt_bool(bool(claude.get("installed", claude.get("available", False)))))
emit("_claude_version", claude.get("version", ""))
emit("_claude_auth", fmt_auth(claude.get("authenticated")))
emit("_claude_available", fmt_bool(bool(claude.get("available", False))))
emit("_codex_installed", fmt_bool(bool(codex.get("installed", codex.get("available", False)))))
emit("_codex_version", codex.get("version", ""))
emit("_codex_auth", fmt_auth(codex.get("authenticated")))
emit("_codex_available", fmt_bool(bool(codex.get("available", False))))
emit("_jq_ok", fmt_bool(bool(data.get("jq", False))))
emit("_recommended_reviewer", data.get("recommended_reviewer", "none"))
emit("_can_review", fmt_bool(bool(data.get("can_review", False))))
emit("_cross_model", fmt_bool(bool(data.get("cross_model", False))))
emit("EXIT_CODE", data.get("exit_code", 3))
emit("CACHE_AGE_SECONDS", age)
PYEOF
  )" || return 1

  eval "$shell_assignments"
  CACHE_SOURCE="cached"
  return 0
}

_write_cache() {
  mkdir -p "$CACHE_DIR"
  python3 - "$CACHE_FILE" "$(now_epoch)" "$(now_iso)" \
    "$_claude_installed" "$_claude_version" "$_claude_auth" "$_claude_available" \
    "$_codex_installed" "$_codex_version" "$_codex_auth" "$_codex_available" \
    "$_jq_ok" "$_recommended_reviewer" "$_can_review" "$_cross_model" "$EXIT_CODE" <<'PYEOF'
import json
import pathlib
import sys

_, cache_file, checked_epoch, checked_at, \
    claude_installed, claude_version, claude_auth, claude_available, \
    codex_installed, codex_version, codex_auth, codex_available, \
    jq_ok, recommended, can_review, cross_model, exit_code = sys.argv

def b(value):
    return value == "true"

def auth(value):
    if value == "unknown":
        return None
    return value == "true"

data = {
    "checked_at": checked_at,
    "checked_at_epoch": int(checked_epoch),
    "jq": b(jq_ok),
    "can_review": b(can_review),
    "cross_model": b(cross_model),
    "exit_code": int(exit_code),
    "adapters": {
        "codex": {
            "available": b(codex_available),
            "installed": b(codex_installed),
            "version": codex_version,
            "authenticated": auth(codex_auth),
            "invoke": "codex exec --full-auto --",
        },
        "claude": {
            "available": b(claude_available),
            "installed": b(claude_installed),
            "version": claude_version,
            "authenticated": auth(claude_auth),
            "invoke": "claude -p --dangerously-skip-permissions",
        },
    },
    "recommended_reviewer": recommended,
}

path = pathlib.Path(cache_file)
path.write_text(json.dumps(data, indent=2) + "\n")
PYEOF
}

_detect_fresh() {
  _claude_installed=false
  _claude_version=""
  _claude_auth="unknown"
  _claude_available=false
  _codex_installed=false
  _codex_version=""
  _codex_auth="unknown"
  _codex_available=false
  _jq_ok=false

  if command -v claude >/dev/null 2>&1; then
    _claude_version=$(_probe_cli_version claude)
    if [[ -n "$_claude_version" ]]; then
      _claude_installed=true
      _claude_auth=$(_probe_claude_auth)
      _is_available "$_claude_installed" "$_claude_auth" && _claude_available=true
    fi
  fi

  if command -v codex >/dev/null 2>&1; then
    _codex_version=$(_probe_cli_version codex)
    if [[ -n "$_codex_version" ]]; then
      _codex_installed=true
      _codex_auth=$(_probe_codex_auth)
      _is_available "$_codex_installed" "$_codex_auth" && _codex_available=true
    fi
  fi

  command -v jq >/dev/null 2>&1 && _jq_ok=true
  _recommended_reviewer="$(_select_recommended)"
  _set_mode_flags
  _write_cache
}

_status_suffix() {
  local authenticated="$1"
  case "$authenticated" in
    true) printf 'auth ok' ;;
    false) printf 'login required' ;;
    *) printf 'auth unknown' ;;
  esac
}

_print_adapter_line() {
  local name="$1"
  local installed="$2"
  local version="$3"
  local authenticated="$4"
  local available="$5"
  local install_hint="$6"
  local login_hint="$7"

  if [[ "$installed" != "true" ]]; then
    fail "${name}  not installed"
    info "Install: ${install_hint}"
    return
  fi

  local status
  status=$(_status_suffix "$authenticated")

  if [[ "$available" == "true" ]]; then
    ok "${name}  v${version} (${status})"
    return
  fi

  case "$authenticated" in
    false)
      warn "${name}  v${version} (${status})"
      info "Login: ${login_hint}"
      ;;
    *)
      warn "${name}  v${version} (${status})"
      ;;
  esac
}

_print_json() {
  python3 - "$PROJECT_ROOT" \
    "$_claude_installed" "$_claude_version" "$_claude_auth" "$_claude_available" \
    "$_codex_installed" "$_codex_version" "$_codex_auth" "$_codex_available" \
    "$_jq_ok" "$_recommended_reviewer" "$_can_review" "$_cross_model" "$EXIT_CODE" \
    "$CACHE_SOURCE" "$CACHE_FILE" "$CACHE_AGE_SECONDS" "$TTL_SECONDS" <<'PYEOF'
import json
import sys

_, project_root, \
    claude_installed, claude_version, claude_auth, claude_available, \
    codex_installed, codex_version, codex_auth, codex_available, \
    jq_ok, recommended, can_review, cross_model, exit_code, \
    cache_source, cache_path, cache_age, ttl_seconds = sys.argv

def b(value):
    return value == "true"

def auth(value):
    if value == "unknown":
        return None
    return value == "true"

print(json.dumps({
    "project_root": project_root,
    "jq": b(jq_ok),
    "can_review": b(can_review),
    "cross_model": b(cross_model),
    "exit_code": int(exit_code),
    "adapters": {
        "codex": {
            "available": b(codex_available),
            "installed": b(codex_installed),
            "version": codex_version,
            "authenticated": auth(codex_auth),
            "invoke": "codex exec --full-auto --",
        },
        "claude": {
            "available": b(claude_available),
            "installed": b(claude_installed),
            "version": claude_version,
            "authenticated": auth(claude_auth),
            "invoke": "claude -p --dangerously-skip-permissions",
        },
    },
    "recommended_reviewer": recommended,
    "cache": {
        "source": cache_source,
        "path": cache_path,
        "age_seconds": int(cache_age),
        "ttl_seconds": int(ttl_seconds),
    },
}, indent=2))
PYEOF
}

_print_human() {
  printf "\n${C_BOLD}${C_CYAN}┌─────────────────────────────────────────┐${C_RESET}\n"
  printf "${C_BOLD}${C_CYAN}│ fight-agent preflight — adapter check   │${C_RESET}\n"
  printf "${C_BOLD}${C_CYAN}└─────────────────────────────────────────┘${C_RESET}\n\n"

  info "Project root: ${PROJECT_ROOT}"
  if [[ "$CACHE_SOURCE" == "cached" ]]; then
    info "Using cached result (${CACHE_AGE_SECONDS}s old, ttl ${TTL_SECONDS}s). Run --refresh to bypass."
  elif [[ "$TTL_SECONDS" == "0" ]]; then
    info "Cache reuse disabled for this run."
  else
    info "Fresh check completed. Cache ttl: ${TTL_SECONDS}s"
  fi
  printf "\n${C_DIM}  Checking reviewer adapters...${C_RESET}\n\n"

  _print_adapter_line "Codex"  "$_codex_installed"  "$_codex_version"  "$_codex_auth"  "$_codex_available" \
    "npm install -g @openai/codex" "codex login"
  _print_adapter_line "Claude" "$_claude_installed" "$_claude_version" "$_claude_auth" "$_claude_available" \
    "npm install -g @anthropic-ai/claude-code" "claude auth login"

  if [[ "$_jq_ok" == "true" ]]; then
    ok "jq      $(jq --version 2>/dev/null)"
  else
    warn "jq      not installed"
    info "Install: brew install jq"
  fi

  echo ""

  if [[ "$_cross_model" == "true" ]]; then
    printf "${C_GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n"
    printf "${C_GREEN}${C_BOLD}  READY — cross-model review available${C_RESET}\n"
    printf "${C_GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n\n"
  elif [[ "$_can_review" == "true" ]]; then
    printf "${C_YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n"
    printf "${C_YELLOW}${C_BOLD}  PARTIAL — single adapter available${C_RESET}\n"
    printf "${C_YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n\n"
  else
    printf "${C_RED}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n"
    printf "${C_RED}${C_BOLD}  MISSING — no usable reviewer adapter${C_RESET}\n"
    printf "${C_RED}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}\n\n"
  fi

  info "Recommended reviewer: ${_recommended_reviewer}"
  info "Cache file: ${CACHE_FILE}"
  echo ""
}

if ! _load_cache; then
  _detect_fresh
fi

if [[ "$JSON_MODE" == "true" ]]; then
  _print_json
else
  _print_human
fi

exit "$EXIT_CODE"
