# fight-agent

> Adversarial review engine — CLI-agnostic atomic review capability

## Overview

fight-agent receives a task pack's context (plan, execution, review, etc.), delegates to an independent reviewer agent for adversarial review, and outputs a structured verdict.

## Usage Modes

### Mode A: Script invocation (called by orchestrators)

```bash
fight-agent/scripts/fight.sh <PACK_ID> \
  --plan <plan_file> \
  --execution <execution_file> \
  [--review <review_file>] \
  [--diff-stat <diff_stat_text>]

# Options
--reviewer <name>     # Force reviewer (codex / claude)
--refresh-preflight   # Ignore cached adapter detection for this run
--preflight-ttl-seconds <n>  # Adapter cache TTL override
--no-first-review     # Skip review.md input
--dry-run             # Generate packet only, skip invocation
```

### Mode B: Interactive (user triggers in Claude Code)

```
/fight check current task
/fight <PACK_ID>
/fight check --reviewer claude
```

Interactive mode auto-detects:
1. Current pack from STATUS.md / manifest.json
2. Collects plan + execution + review context
3. Preflight checks available adapters and local auth state
4. External CLI available → delegates review
5. No CLI → spawns subagent for review
6. Displays verdict to user

## Output

- Verdict file: `.ai/cache/review/{PACK_ID}-a2a_verdict.json`

## Adapter Mechanism

fight-agent invokes external CLIs through `invoke_adapter.sh`. Adapter availability is cached in `.ai/cache/preflight/adapters.json` and produced by `scripts/preflight.sh`.

Supported adapters:
- `codex` — `codex exec --full-auto --`
- `claude` — `claude -p --dangerously-skip-permissions`

Priority: `--reviewer` flag > `A2A_REVIEWER` env > adapters.json recommendation

Stable consumer fields:
- `adapters.<name>.available`
- `adapters.<name>.invoke`
- `recommended_reviewer`

Additive fields:
- `installed`
- `version`
- `authenticated`
- `can_review`
- `cross_model`

## Verdict Semantics

| verdict | meaning |
|---------|---------|
| `pass` | Review passed, ready to finalize |
| `contested` | Disagreements exist, planner should arbitrate |
| `reject` | Implementation has clear issues |
| `blocked` | Environment/input insufficient, cannot judge |
