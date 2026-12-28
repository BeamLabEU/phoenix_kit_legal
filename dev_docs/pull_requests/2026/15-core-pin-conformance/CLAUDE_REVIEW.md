# PR #15 Review — Add a conformance test for the :phoenix_kit requirement

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28 (retrospective: reviewed against `main` at `e214475`)
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/15
**Author:** mdon
**Status:** Merged 2026-08-10
**Verdict:** Approve, no open findings

## Findings

### 1. NITPICK: comments name a helper this repo does not have — not changed

`test/core_pin_conformance_test.exs` explains its fallback to the literal in
`mix.exs` with `pk_dep/3` and `PHOENIX_KIT_PATH`. AGENTS.md says this module
does not carry that helper. The fallback itself is harmless, and a committed
`path:` dependency still fails the test, since neither source then has a
requirement. The text is shared with the sibling modules, so it is left alone.

The compound requirement in use now (`>= 3.14.1 and < 4.0.0`) is read
correctly by both lookups.
