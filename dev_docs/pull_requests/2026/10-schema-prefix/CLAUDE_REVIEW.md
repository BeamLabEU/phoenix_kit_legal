# PR #10 Review — Add PhoenixKit.SchemaPrefix for runtime named-schema support

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28 (retrospective: reviewed against `main` at `e214475`)
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/10
**Author:** mdon
**Status:** Merged 2026-07-13
**Verdict:** Approve, finding already fixed

## Findings

### 1. IMPROVEMENT - MEDIUM: the conformance test could pass while checking nothing — fixed since (PR #18)

`offenders == []` was also true when the glob or the `schema "phoenix_kit`
marker matched no file. The test now asserts the discovery first, and accepts
`schema(` with parentheses.

`use PhoenixKit.SchemaPrefix` sits right after `use Ecto.Schema`, as it must,
and `ConsentLog` is still the package's only table-backed schema.
