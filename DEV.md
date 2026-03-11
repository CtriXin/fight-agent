# Development Guide

## Structure

```
fight-agent/
├── SKILL.md              # Skill definition
├── VERSION               # Semver
├── README.md             # User-facing docs
├── CHANGELOG.md          # Release history
├── DEV.md                # This file
├── LICENSE               # MIT
├── scripts/
│   ├── fight.sh          # Main entry point
│   └── invoke_adapter.sh # CLI adapter layer
└── templates/
    └── fight_packet.md   # Review packet template
```

## Adding a New Adapter

1. Add detection logic in `fight.sh` → `ensure_adapters_cache()`
2. Add dispatch case in `invoke_adapter.sh`
3. Update adapter table in SKILL.md and README.md

## Packet Template

`templates/fight_packet.md` uses `{{PLACEHOLDER}}` syntax. Multi-line placeholders are replaced via `awk` with environment variables to avoid escaping issues.

## Testing

```bash
# Generate packet without invoking reviewer
./scripts/fight.sh test-001 \
  --plan /path/to/plan.md \
  --execution /path/to/exec.json \
  --dry-run
```

## Sync Notes

- This repo is the canonical source for fight-agent
- When used as a dependency of [moebius](https://github.com/CtriXin/moebius), install to `~/.claude/skills/fight-agent/` or `.ai/skills/fight-agent/`
