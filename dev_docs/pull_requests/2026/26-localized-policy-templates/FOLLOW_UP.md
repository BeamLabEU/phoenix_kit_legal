# PR #26 follow-up

The merge includes the fixes in [the review](CODEX_REVIEW.md). Regression coverage exercises failed and fallback translation lookups, the successful generation record, resolved language and fingerprint, regional tag matching, decision retries, and withdrawal reporting.

A Chromium smoke test used a local host fixture with no server-rendered consent component. The package injected its widget and sent the document language on the rejection POST and withdrawal DELETE.

The complete ExUnit suite passed with 406 tests, including the PostgreSQL integration tests. All 20 JavaScript tests passed.

## Claude review follow-up (2026-11-29)

Resolutions for [the Claude review](CLAUDE_REVIEW.md), which covers everything since 0.7.0:

| # | Finding | Resolution |
| --- | --- | --- |
| 1 | BUG - MEDIUM: a regeneration's cache invalidation ran before its commit, so consent records could name the previous template | Fixed: `remember_template/2` invalidates `legal_page_templates` synchronously after the transaction. A regression test goes red without the fix |
| 2 | IMPROVEMENT - MEDIUM: `policy_record/1` resolved each template twice per consent write | Fixed: `TemplateGenerator.resolved_template/2`, one resolution for locale and version |
| 3 | NITPICK: two copies of the language-code pattern | Fixed: one `TemplateGenerator.clean_locale/1`; `Legal.clean_locale/1` delegates |
| 4 | NITPICK: duplicated enable write in `enable_system/0` | Fixed: `put_enabled/0` |
| 5 | NITPICK: stale AGENTS.md / moduledoc references | Fixed |
| — | CHANGELOG `Unreleased` incomplete; 0.7.0 entry misfiled | Left for the 0.8.0 release commit |

Gate: `mix precommit` clean; `mix test` 409 tests, 0 failures (integration included); JS 20 passed, 0 failed.
