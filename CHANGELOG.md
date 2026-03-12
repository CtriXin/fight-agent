# Changelog

## [1.1.0] - 2026-03-12

### Added

- Standalone `scripts/preflight.sh` with TTL cache, refresh control, and local auth detection
- Stable preflight contract doc at `references/preflight-contract.md`
- Adapter cache now carries additive metadata: `installed`, `version`, `authenticated`, `can_review`, `cross_model`

### Changed

- `fight.sh` now delegates adapter detection to `scripts/preflight.sh`
- `.ai/cache/preflight/adapters.json` remains backward-compatible for existing consumers
- `fight.sh` now resolves project root from the current target project (or explicit `--project-root`), not from the skill repo path
- `--ttl-seconds 0` disables cache reuse without suppressing fresh adapters cache output

## [1.0.0] - 2025-03-11

### Added

- Core adversarial review engine (`fight.sh`)
- CLI adapter invocation layer (`invoke_adapter.sh`)
- Review packet template (`fight_packet.md`)
- Auto-detection of available reviewers (codex / claude)
- Fallback chain: primary reviewer → alternative → blocked verdict
- Dry-run mode for packet inspection
- Structured verdict output (pass / contested / reject / blocked)
