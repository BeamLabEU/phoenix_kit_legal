# PR #29 Review — Fix guide findings: GPC line in the consent Preview, dead Reset block, hide-for-signed-in help

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-30
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/29
**Author:** mdon
**Status:** Open at the time of review (head `6ba2903`)
**Verdict:** Approve. Its help text is superseded by PR #30; see that review.

## What was checked

- **Reset block.** `diagnose_legal_pages/0` answers `:needs_reset` only when it
  has issues, and nothing produces one today, so the block and its event were
  unreachable. The notes line above it still uses `@legal_diagnosis`. The two
  public functions stay, with their tests.
- **GPC preview.** The switch is outside the settings form, so it saves
  nothing and is not sent with it. The preview line is
  `CookieConsent.gpc_notice/0`, the text the real banner shows, in either
  consent mode.
- **Catalogues.** The message ids match a fresh extraction, and no entry is
  fuzzy.

## Findings

### NITPICK: a comment still named the reset — fixed

The comment on `error_text(:not_found)` said the error also comes from a reset.

### BUG - HIGH: "Applies to your site's own pages" was not true either

Not caused by this PR. On a host page that passes the scope, the banner script
added the banner again after the server had hidden it. Described and fixed in
the review of PR #30.
