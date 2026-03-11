#!/usr/bin/env bash
set -euo pipefail

# invoke_adapter.sh — CLI adapter invocation layer
# Reads invoke command from adapters.json, executes the specified adapter
#
# Usage: invoke_adapter.sh <adapter_name> <packet_file> <project_root>

ADAPTER_NAME="${1:-}"
PACKET_FILE="${2:-}"
PROJECT_ROOT="${3:-}"

if [[ -z "$ADAPTER_NAME" || -z "$PACKET_FILE" || -z "$PROJECT_ROOT" ]]; then
  echo "ERROR: Usage: invoke_adapter.sh <adapter_name> <packet_file> <project_root>" >&2
  exit 1
fi

ADAPTERS_CACHE="$PROJECT_ROOT/.ai/cache/preflight/adapters.json"

if [[ ! -f "$ADAPTERS_CACHE" ]]; then
  echo "ERROR: adapters cache not found: $ADAPTERS_CACHE" >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq is required" >&2
  exit 1
fi

INVOKE_CMD=$(jq -r ".adapters.${ADAPTER_NAME}.invoke // empty" "$ADAPTERS_CACHE")

if [[ -z "$INVOKE_CMD" ]]; then
  echo "ERROR: adapter '$ADAPTER_NAME' not configured or invoke command empty" >&2
  exit 1
fi

IS_AVAILABLE=$(jq -r ".adapters.${ADAPTER_NAME}.available // false" "$ADAPTERS_CACHE")

if [[ "$IS_AVAILABLE" != "true" ]]; then
  echo "ERROR: adapter '$ADAPTER_NAME' is not available on this machine" >&2
  exit 1
fi

PACKET_CONTENT="$(cat "$PACKET_FILE")"

# Dispatch by adapter type
case "$ADAPTER_NAME" in
  codex)
    codex exec --cd "$PROJECT_ROOT" --skip-git-repo-check --full-auto -- "$PACKET_CONTENT"
    ;;
  claude)
    claude -p --dangerously-skip-permissions "$PACKET_CONTENT"
    ;;
  *)
    # Generic invocation from adapters.json
    eval "$INVOKE_CMD" "$PACKET_FILE"
    ;;
esac
