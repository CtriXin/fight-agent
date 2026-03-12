# Preflight Contract

`fight-agent` writes adapter status to:

```text
.ai/cache/preflight/adapters.json
```

This file is the stable handoff contract for `fight-agent`, `moebius`, and future consumers.

## Stability Rules

- Keep the file path stable.
- Keep `adapters.<name>.available` stable for existing consumers.
- Keep `adapters.<name>.invoke` stable for adapter dispatch.
- Additive fields are preferred over breaking renames.

## Current Shape

```json
{
  "checked_at": "2026-03-12T02:00:00Z",
  "checked_at_epoch": 1773280800,
  "jq": true,
  "can_review": true,
  "cross_model": true,
  "exit_code": 0,
  "adapters": {
    "codex": {
      "available": true,
      "installed": true,
      "version": "0.114.0",
      "authenticated": true,
      "invoke": "codex exec --full-auto --"
    },
    "claude": {
      "available": true,
      "installed": true,
      "version": "2.1.74",
      "authenticated": true,
      "invoke": "claude -p --dangerously-skip-permissions"
    }
  },
  "recommended_reviewer": "codex"
}
```

## Field Semantics

- `available`
  Means the adapter is usable for review now.
  This is the compatibility field existing consumers should trust.

- `installed`
  Means the CLI binary is present locally.

- `authenticated`
  `true` = logged in
  `false` = login missing
  `null` = status unknown, treat as soft-available if `installed` is true

- `recommended_reviewer`
  Current selection priority is `codex` first, then `claude`, else `none`.

- `can_review`
  At least one usable adapter exists.

- `cross_model`
  Both usable adapters exist.

- `exit_code`
  `0` = cross-model ready
  `2` = partial, single adapter only
  `3` = no usable adapter

## Cache Behavior

- Default TTL is 900 seconds.
- Consumers may force refresh by rerunning preflight with `--refresh`.
- Consumers may disable cache reuse for one run with `--ttl-seconds 0`.
- Producers should still write a fresh `adapters.json` file even when TTL is `0`.

## Consumer Guidance

- `fight-agent` should generate this file before reviewer selection.
- `moebius status` may read this file directly.
- New skills should prefer reading this file over reimplementing ad-hoc adapter detection.
