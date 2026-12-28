# Release 0.9.0 Review — everything since 0.8.0

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28
**Range:** `0.8.0..c23bd2c` (14 commits: PR #27, core pin 3.14.1, `JSON` for `Jason`, docs)
**Status:** Findings 1 to 3 fixed in `a775bf9`, finding 4 in the version bump commit; not tagged or published
**Verdict:** Ready for a second review. One check is outstanding: the banner in a real browser.

## Scope

Read in full: the diff of `lib/`, `priv/legal_templates/`, `README.md`, `mix.exs`
and the banner script. Translations were checked by script for empty
entries, fuzzy marks and placeholders, not for wording. The new tests were run,
not reviewed line by line.

## Findings

### 1. BUG - MEDIUM: a comparison that is due again forgot Global Privacy Control — FIXED

`phoenix_kit_consent.js`, `setReconciled(false)`. For a browser that sends only
the header, the signal is remembered as the value of `pk_consent_synced`.
Resetting the comparison removed the key, and the signal with it: after a failed
hand-over, a failed request or a change of account. The next page then acted on
a marketing grant the signal overrides, releasing marketing scripts and granting
Google's `ad_*`, until the server answered. A released script cannot be taken
back. The key now keeps `"gpc-again"`: the signal is known, the comparison is
due. Two JS tests, both failing without the fix.

### 2. BUG - MEDIUM: policies were written from this node's cached hidden list — FIXED

`Legal.template_collection/2`, `DataCollection.remember_generated/1`. PR #27's
review made company details and frameworks `fresh: true` for generation; the
operator's hidden entries still came from the per-node cache. On a host with
several nodes a Cookie Policy could leave out an entry just put back, or name one
just hidden. Both now read the stored list. The test covers
`template_collection/2`; `remember_generated/1` has none of its own, because no
module registry runs in the suite.

### 3. IMPROVEMENT - MEDIUM: the policy did not say `pk_consent_synced` holds the GPC signal — FIXED

The declared purpose named only the comparison. It names the signal too, in all
five languages. Purposes are not part of the policy fingerprint.

### 4. NITPICK: README installed `~> 0.3` — FIXED

Now `~> 0.9`.

### 5. BUG - MEDIUM: the "Do Not Sell" page can publish placeholders — OPEN, not new

`do_not_sell.eex` (and `et`, `ru`) prints `[does/does not]` always and
`[privacy@yourcompany.com]` without a DPO email, and "Click the button below"
has no button. Already recorded in the PR #1 review. It is legal text and a
product decision, so it was not changed. It does not regress in this release.

### 6. Carried over from the PR #27 review, unchanged

`:needs_reset` is unreachable; a header-only browser gets the refusal only once
the server has answered; core's layouts still do not pass
`phoenix_kit_current_scope` (checked in core 3.14.1).

## For the second reviewer

- **Version.** 0.9.0, a minor: new behaviour, and the core floor moves from
  3.5.0 to 3.14.1.
- **Behaviour hosts will notice:** `status(conn, "marketing")` is `:denied`
  under GPC, `consent_widget_enabled?/0` is false while the module is off, and
  the Cookie Policy notice appears again (`pk_consent_account`).
- The CHANGELOG line added under the already published 0.8.0 stays; 0.9.0 says
  it again for its own reason.

## Not verified

The banner was not opened in a browser. `consent_browser_test.cjs` cannot start
Chromium in this container (`libatk-1.0.so.0` is missing). Run it elsewhere, and
look at the daisyUI 5 colours and the GPC line on a host page, before publishing.

## Gate

Core 3.14.1. `mix precommit` clean. ExUnit: 458 tests, 0 failures, database
tests included. JS: 38 tests, 0 failures.
