# Changelog

## [1.0.0] - 2025-03-11

### Added

- Core adversarial review engine (`fight.sh`)
- CLI adapter invocation layer (`invoke_adapter.sh`)
- Review packet template (`fight_packet.md`)
- Auto-detection of available reviewers (codex / claude)
- Fallback chain: primary reviewer → alternative → blocked verdict
- Dry-run mode for packet inspection
- Structured verdict output (pass / contested / reject / blocked)
