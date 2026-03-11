# fight-agent

Adversarial review engine for Claude Code.

CLI-agnostic atomic review: **pass** / **contested** / **reject** / **blocked**.

## What it does

fight-agent takes a task pack (plan + execution + optional first review), generates a structured review packet, and delegates it to an independent AI reviewer. The reviewer produces a verdict — no human in the loop until the verdict is delivered.

```
plan + execution + diff
        ↓
  fight-agent (packet generation)
        ↓
  reviewer (codex / claude / subagent)
        ↓
  verdict.json
```

## Install

```bash
# Global skill (recommended)
git clone https://github.com/CtriXin/fight-agent.git ~/.claude/skills/fight-agent

# Or per-project
git clone https://github.com/CtriXin/fight-agent.git .ai/skills/fight-agent
```

### Prerequisites

- `jq` (JSON processor)
- `git` (for diff generation)
- At least one reviewer CLI: `codex` or `claude`

## Quick Start

```bash
# Full review
fight-agent/scripts/fight.sh my-task-001 \
  --plan .ai/plan/my-task-001-plan.md \
  --execution .ai/cache/execution/my-task-001-execution.json

# Dry run (generate packet only)
fight-agent/scripts/fight.sh my-task-001 \
  --plan .ai/plan/my-task-001-plan.md \
  --execution .ai/cache/execution/my-task-001-execution.json \
  --dry-run

# Force specific reviewer
fight-agent/scripts/fight.sh my-task-001 \
  --plan plan.md --execution exec.json \
  --reviewer claude
```

## Verdict Format

```json
{
  "pack_id": "my-task-001",
  "reviewed_at": "2025-03-11 14:30:00",
  "reviewed_by": "codex",
  "reviewer_model": "gpt-4.1",
  "verdict": "pass",
  "summary": "Implementation matches plan, all verifications passed",
  "findings": [],
  "blocking_reason": null,
  "follow_up": "Ready to merge"
}
```

## Adapter System

fight-agent auto-detects available CLI tools on first run:

| Adapter | CLI | Invoke command |
|---------|-----|---------------|
| codex | `codex` | `codex exec --full-auto --` |
| claude | `claude` | `claude -p --dangerously-skip-permissions` |

Priority: `--reviewer` flag > `A2A_REVIEWER` env var > auto-detected recommendation.

If the primary reviewer fails, fight-agent automatically falls back to the alternative.

## Used by

- [moebius](https://github.com/CtriXin/moebius) — Möbius loop orchestrator (plan → exec → fight → finalize)

## License

MIT

---

**fight-agent** — *the end is a new beginning.*
