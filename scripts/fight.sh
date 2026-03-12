#!/usr/bin/env bash
set -euo pipefail

# fight.sh — adversarial review engine
# Input:  PACK_ID + context file paths
# Output: {PACK_ID}-a2a_verdict.json

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEMPLATE_FILE="$SKILL_DIR/templates/fight_packet.md"

# --- Args ---
PACK_ID=""
PLAN_FILE=""
EXECUTION_FILE=""
REVIEW_FILE=""
DIFF_STAT_TEXT=""
REVIEWER=""
NO_FIRST_REVIEW="false"
DRY_RUN="false"
PREFLIGHT_REFRESH="false"
PREFLIGHT_TTL_SECONDS="${FIGHT_PREFLIGHT_TTL_SECONDS:-900}"
PROJECT_ROOT_OVERRIDE=""

usage() {
  cat <<'EOF'
Usage: fight.sh <PACK_ID> [options]

Options:
  --plan <file>           Plan file path
  --execution <file>      execution.json file path
  --review <file>         review.md file path (optional)
  --diff-stat <text>      diff stat text (optional, auto-generated)
  --reviewer <name>       Force reviewer (codex / claude)
  --project-root <dir>    Project root for cache/review output (default: current repo or cwd)
  --refresh-preflight     Ignore cached adapter detection for this run
  --preflight-ttl-seconds <n>  Adapter cache TTL in seconds (default: 900)
  --no-first-review       Skip first review
  --dry-run               Generate packet only, skip invocation
  -h, --help              Show help
EOF
}

now_local() { date '+%Y-%m-%d %H:%M:%S'; }
now_utc() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

# --- Parse args ---
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --plan)       PLAN_FILE="$2"; shift 2 ;;
      --execution)  EXECUTION_FILE="$2"; shift 2 ;;
      --review)     REVIEW_FILE="$2"; shift 2 ;;
      --diff-stat)  DIFF_STAT_TEXT="$2"; shift 2 ;;
      --reviewer)   REVIEWER="$2"; shift 2 ;;
      --project-root) PROJECT_ROOT_OVERRIDE="$2"; shift 2 ;;
      --refresh-preflight) PREFLIGHT_REFRESH="true"; shift ;;
      --preflight-ttl-seconds) PREFLIGHT_TTL_SECONDS="$2"; shift 2 ;;
      --no-first-review) NO_FIRST_REVIEW="true"; shift ;;
      --dry-run)    DRY_RUN="true"; shift ;;
      -h|--help)    usage; exit 0 ;;
      *)
        if [[ -z "$PACK_ID" ]]; then
          PACK_ID="$1"; shift
        else
          echo "ERROR: Unknown argument: $1" >&2; usage >&2; exit 1
        fi
        ;;
    esac
  done

  if [[ -z "$PACK_ID" ]]; then
    usage >&2; exit 1
  fi

  [[ "$PREFLIGHT_TTL_SECONDS" =~ ^[0-9]+$ ]] || {
    echo "ERROR: --preflight-ttl-seconds expects a non-negative integer" >&2
    exit 1
  }
}

resolve_project_root() {
  if [[ -n "$PROJECT_ROOT_OVERRIDE" ]]; then
    PROJECT_ROOT="$(cd "$PROJECT_ROOT_OVERRIDE" && pwd)"
  else
    PROJECT_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  fi

  REVIEW_DIR="$PROJECT_ROOT/.ai/cache/review"
  ADAPTERS_CACHE="$PROJECT_ROOT/.ai/cache/preflight/adapters.json"
}

# --- Preflight ---
run_preflight() {
  local preflight_script="$SCRIPT_DIR/preflight.sh"
  local args=(
    --project-root "$PROJECT_ROOT"
    --ttl-seconds "$PREFLIGHT_TTL_SECONDS"
    --json
  )

  [[ "$PREFLIGHT_REFRESH" == "true" ]] && args+=(--refresh)

  if [[ ! -x "$preflight_script" ]]; then
    echo "ERROR: preflight script not found or not executable: $preflight_script" >&2
    exit 1
  fi

  "$preflight_script" "${args[@]}" >/dev/null

  if [[ ! -f "$ADAPTERS_CACHE" ]]; then
    echo "ERROR: preflight did not produce adapters cache: $ADAPTERS_CACHE" >&2
    exit 1
  fi
}

# --- Select reviewer ---
select_reviewer() {
  if [[ -n "$REVIEWER" ]]; then
    echo "$REVIEWER"
    return
  fi

  if [[ -n "${A2A_REVIEWER:-}" ]]; then
    echo "$A2A_REVIEWER"
    return
  fi

  jq -r '.recommended_reviewer // "none"' "$ADAPTERS_CACHE"
}

# --- Fallback reviewer ---
alt_reviewer() {
  local current="$1"
  case "$current" in
    codex)
      local claude_ok
      claude_ok=$(jq -r '.adapters.claude.available // false' "$ADAPTERS_CACHE")
      [[ "$claude_ok" == "true" ]] && echo "claude" || echo "none"
      ;;
    claude)
      local codex_ok
      codex_ok=$(jq -r '.adapters.codex.available // false' "$ADAPTERS_CACHE")
      [[ "$codex_ok" == "true" ]] && echo "codex" || echo "none"
      ;;
    *) echo "none" ;;
  esac
}

# --- Auto diff stat ---
auto_diff_stat() {
  if [[ -n "$DIFF_STAT_TEXT" ]]; then
    echo "$DIFF_STAT_TEXT"
    return
  fi

  if [[ -z "$EXECUTION_FILE" || ! -f "$EXECUTION_FILE" ]]; then
    echo "(no diff available)"
    return
  fi

  local files=()
  while IFS= read -r f; do
    [[ -e "$PROJECT_ROOT/$f" ]] && files+=("$f")
  done < <(jq -r '.modified_files[]?' "$EXECUTION_FILE")

  if (( ${#files[@]} == 0 )); then
    echo "(no modified files)"
    return
  fi

  git -C "$PROJECT_ROOT" diff --stat -- "${files[@]}" 2>/dev/null || echo "(git diff --stat empty)"
}

# --- Auto diff excerpt ---
auto_diff_excerpt() {
  if [[ -z "$EXECUTION_FILE" || ! -f "$EXECUTION_FILE" ]]; then
    echo "(no diff excerpt)"
    return
  fi

  local files=()
  while IFS= read -r f; do
    [[ -e "$PROJECT_ROOT/$f" ]] && files+=("$f")
  done < <(jq -r '.modified_files[]?' "$EXECUTION_FILE")

  if (( ${#files[@]} == 0 )); then
    echo "(no diff excerpt)"
    return
  fi

  git -C "$PROJECT_ROOT" diff --unified=1 -- "${files[@]}" 2>/dev/null | sed -n '1,200p'
}

# --- Verification summary ---
build_verification_summary() {
  if [[ -z "$EXECUTION_FILE" || ! -f "$EXECUTION_FILE" ]]; then
    echo "- no verification records"
    return
  fi

  if ! jq -e '.verification | length > 0' "$EXECUTION_FILE" >/dev/null 2>&1; then
    echo "- no verification records"
    return
  fi

  jq -r '.verification[] | "- `\(.cmd)` => \(.result) | \(.output_brief)"' "$EXECUTION_FILE"
}

# --- Generate packet ---
generate_packet() {
  mkdir -p "$REVIEW_DIR"

  local review_mode="with_first_review"
  local with_first_review=", first-review conclusion"
  local first_review_section=""

  if [[ "$NO_FIRST_REVIEW" == "true" || -z "$REVIEW_FILE" || ! -f "$REVIEW_FILE" ]]; then
    review_mode="no_first_review"
    with_first_review=""
    first_review_section=""
  else
    first_review_section="$(cat <<REVIEW_EOF
## First Review (review.md)

$(sed -n '1,260p' "$REVIEW_FILE")
REVIEW_EOF
)"
  fi

  local plan_content=""
  if [[ -n "$PLAN_FILE" && -f "$PLAN_FILE" ]]; then
    plan_content="$(sed -n '1,220p' "$PLAN_FILE")"
  else
    plan_content="Plan file not found. Verdict: blocked if context insufficient."
  fi

  local exec_content=""
  if [[ -n "$EXECUTION_FILE" && -f "$EXECUTION_FILE" ]]; then
    exec_content="$(jq '{status, needs_claude, needs_human, blocking_reason, question, modified_files, steps, verification}' "$EXECUTION_FILE")"
  else
    exec_content='"no execution data"'
  fi

  local verification_summary
  verification_summary="$(build_verification_summary)"
  local diff_stat
  diff_stat="$(auto_diff_stat)"
  local diff_excerpt
  diff_excerpt="$(auto_diff_excerpt)"

  sed \
    -e "s|{{PACK_ID}}|${PACK_ID}|g" \
    -e "s|{{GENERATED_AT}}|$(now_local)|g" \
    -e "s|{{REVIEW_MODE}}|${review_mode}|g" \
    -e "s|{{WITH_FIRST_REVIEW}}|${with_first_review}|g" \
    "$TEMPLATE_FILE" > "$PACKET_FILE.tmp"

  F_PLAN="$plan_content" \
  F_EXEC="$exec_content" \
  F_REVIEW="$first_review_section" \
  F_VERIFY="$verification_summary" \
  F_DSTAT="$diff_stat" \
  F_DEXC="$diff_excerpt" \
  awk '{
    if ($0 == "{{PLAN_CONTENT}}") print ENVIRON["F_PLAN"]
    else if ($0 == "{{EXECUTION_CONTENT}}") print ENVIRON["F_EXEC"]
    else if ($0 == "{{FIRST_REVIEW_SECTION}}") print ENVIRON["F_REVIEW"]
    else if ($0 == "{{VERIFICATION_SUMMARY}}") print ENVIRON["F_VERIFY"]
    else if ($0 == "{{DIFF_STAT}}") print ENVIRON["F_DSTAT"]
    else if ($0 == "{{DIFF_EXCERPT}}") print ENVIRON["F_DEXC"]
    else print $0
  }' "$PACKET_FILE.tmp" > "$PACKET_FILE"

  rm -f "$PACKET_FILE.tmp"
}

# --- Blocked verdict ---
generate_blocked_verdict() {
  local reason="$1"
  jq -n \
    --arg pack_id "$PACK_ID" \
    --arg reviewed_at "$(now_local)" \
    --arg summary "fight-agent: review could not be completed" \
    --arg blocking_reason "$reason" \
    --arg follow_up "Check CLI availability or perform manual review" \
    '{
      pack_id: $pack_id,
      reviewed_at: $reviewed_at,
      reviewed_by: "fight-agent",
      reviewer_model: "none",
      verdict: "blocked",
      summary: $summary,
      findings: [],
      blocking_reason: $blocking_reason,
      follow_up: $follow_up
    }' > "$VERDICT_FILE"
}

# --- Validate verdict ---
validate_verdict() {
  if [[ ! -f "$VERDICT_FILE" ]]; then
    return 1
  fi

  local verdict
  verdict=$(jq -r '.verdict // empty' "$VERDICT_FILE" 2>/dev/null) || return 1

  case "$verdict" in
    pass|contested|reject|blocked) return 0 ;;
    *) return 1 ;;
  esac
}

# ===== Main =====

parse_args "$@"
resolve_project_root

PACKET_FILE="$REVIEW_DIR/${PACK_ID}-a2a_packet.md"
VERDICT_FILE="$REVIEW_DIR/${PACK_ID}-a2a_verdict.json"

# 1. Ensure adapters cache
run_preflight

# 2. Generate fight packet
generate_packet
echo "==> Fight packet generated: $PACKET_FILE"

# 3. Dry-run
if [[ "$DRY_RUN" == "true" ]]; then
  echo ""
  echo "Dry run only. Packet at: $PACKET_FILE"
  echo "To run manually:"
  echo "  $SCRIPT_DIR/fight.sh $(printf '%s ' "${@}" | sed 's/--dry-run//')"
  exit 0
fi

# 4. Select reviewer
SELECTED_REVIEWER="$(select_reviewer)"
echo "==> Selected reviewer: $SELECTED_REVIEWER"

if [[ "$SELECTED_REVIEWER" == "none" ]]; then
  echo "WARNING: No reviewer available, generating blocked verdict" >&2
  generate_blocked_verdict "no_reviewer_available"
  echo "==> Blocked verdict written: $VERDICT_FILE"
  exit 0
fi

# 5. Invoke reviewer
echo "==> Invoking $SELECTED_REVIEWER for review..."
if ! "$SCRIPT_DIR/invoke_adapter.sh" "$SELECTED_REVIEWER" "$PACKET_FILE" "$PROJECT_ROOT"; then
  echo "WARNING: $SELECTED_REVIEWER invocation failed, trying fallback..." >&2

  # 6. Fallback to alt adapter
  ALT="$(alt_reviewer "$SELECTED_REVIEWER")"
  if [[ "$ALT" != "none" ]]; then
    echo "==> Falling back to $ALT..."
    if ! "$SCRIPT_DIR/invoke_adapter.sh" "$ALT" "$PACKET_FILE" "$PROJECT_ROOT"; then
      echo "WARNING: Fallback $ALT also failed" >&2
    fi
  fi
fi

# 7. Validate verdict
if ! validate_verdict; then
  echo "WARNING: No valid verdict produced, generating blocked verdict" >&2
  generate_blocked_verdict "reviewer_produced_no_valid_verdict"
fi

echo "==> Fight verdict: $VERDICT_FILE"
jq -r '"  verdict: \(.verdict)\n  summary: \(.summary)"' "$VERDICT_FILE" 2>/dev/null || true
