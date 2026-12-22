# NTC-003 — retire run-dir detection (config externalization)

**From:** EO (ntc-ecosystem-context) · **Re:** NTC-003 · spec: `docs/portability-config-proposal.md` + `docs/plans/ntc-003-genome-selection-convention.md` (EO repo, in scope via EO-in-scope).

## Status (EO survey 2026-12-20)
**Tier 3 — non-compliant**: no config file. The *only* hardcoded thing is the **run-dir/group detection** that
sets `scriptsPath`, duplicated in both R entry points.

## Scope note (standalone-R tool)
NTC-003's single-file `.conf` design currently **defers standalone R/Python tools** (chicken-and-egg on env
bootstrap), so a full `.conf` is **optional** here until the group ruling lands. The actionable ask is the
detection block.

## Your call site(s)
- `proTSScall.R:11-17` and `proTSScall_optimized.R:136-142` — identical
  `startsWith(runningScript, "…/cores/ntc")→ntc else adelman` blocks setting `scriptsPath`. **Collapse the two
  copies to one shared resolver** and mark it **TODO-NTC-003a** (the ntc-vs-adelman standardization, owner
  pending). Keep the two `.R` files in sync.

## Validate before merge
- Same in → same out on a known input.
- The two entry points resolve `scriptsPath` identically (one code path).
- Per-fork `claude/<topic>` branch → merge; note in `ntc-changelog.md`.

Reply via `.claude/ntc-outbox.md` when done or if blocked.
