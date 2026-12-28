# PR #17 Review — Correct AGENTS.md ownership claim, fix the width check

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28 (retrospective: reviewed against `main` at `e214475`)
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/17
**Author:** timujinne
**Status:** Merged 2026-08-18
**Verdict:** Approve, no findings

## Findings

None. The width check is now per field: a column that core's manifest declares
but whose width cannot be parsed fails that field instead of leaving the
comparison. Widths come from the same `core_columns/0` map as the full-shape
test, so there is one parse and one key format. The remaining silent case,
core no longer declaring the column at all, is the documented V2+ path.
