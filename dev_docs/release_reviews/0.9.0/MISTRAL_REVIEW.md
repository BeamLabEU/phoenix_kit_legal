# Release 0.9.0 Review — second review, everything since 0.8.0

**Reviewer:** Mistral Vibe
**Date:** 2026-12-28
**Range:** `0.8.0..f31d4f4` (the prepared 0.9.0: PR #27, the core floor 3.14.1,
GPC, shared-browser attribution, `JSON` for `Jason`, docs), plus the first
review's fix commit `a775bf9` read in full
**Status:** Finding 1 fixed in `2bf7797`; findings 2 and 3 recorded with a
deliberate no-fix. Not tagged or published
**Verdict:** Ready to publish once the browser check (below) is done. No new
bug found in the release.

## Scope

Read in full: the whole `0.8.0..HEAD` diff of `lib/`, the banner script,
`priv/legal_templates/`, `mix.exs`, the install task, CHANGELOG and README; the
first review (`CLAUDE_REVIEW.md`); all new and changed tests. Traced by hand,
against the producing code: the GPC signal across every reset path, the
shared-browser attribution loop, the fresh-read paths of page generation, and
Publishing's version handling in `create_new_legal_post/2`. Translations
checked by script (fuzzy marks, empty entries), not for wording.

## Findings

### 1. NITPICK: two ConsentLog docs did not say what the code does — FIXED in `2bf7797`

`ConsentLog.latest_for/2`'s doc claimed "one query on the `(session_id,
consent_type)` index", but the query filters `session_id = ? AND user_uuid = ?`
with no `consent_type` condition; the planner serves it from the `session_id` /
`user_uuid` indexes or a bitmap combine. `get_consent_status/1`'s doc did not
mention the new no-identity answer (`%{}`, never another visitor's rows — the
behavior itself is pinned by `consent_log_write_test.exs`). Both docs corrected;
no code changed.

### 2. IMPROVEMENT - MEDIUM: `GET /api/consent` now costs two database queries for a signed-in visitor — recorded, deliberately not fixed

`show/2` newly calls `current_user_uuid/1` (a session-token lookup, `Repo.one`)
and `Consent.attributed?/2` (`ConsentLog.latest_for/2`), where before the GET
was a pure cookie decode. Unlike `record`/`forget`, `show` carries neither the
rate limit nor the same-site plug, so each request a signed-in visitor's
browser can be made to send costs two indexed queries.

Mitigating, verified against the code: both the session cookie and `pk_consent`
are `SameSite=Lax`, so cross-site *subresource* requests (img, no-cors fetch)
carry neither cookie and never reach the query path; only top-level navigations
do, and there any host page costs more than this endpoint. Fail-open is
deliberate for clients with neither `Origin` nor `Sec-Fetch-Site`.

Not fixed because every available fix changes the public contract of a read
endpoint for a path Lax cookies already mostly close: adding `show` to the
existing rate-limit bucket would count reads against the same 20/min per-/64
budget as writes and could lock out legitimate consent *writes* behind a busy
NAT, and a separate read bucket is a design decision. Recorded for the
maintainer.

### 3. NITPICK: the fingerprint baseline is fresh, the default comparison side is not — recorded, deliberately not fixed

`a775bf9` made `DataCollection.remember_generated/1` store a fingerprint
computed with `hidden_keys(fresh: true)` — the list the policy was written
from. `DataCollection.fingerprint/0` and default-opts `policy_outdated?/1`
still compute the current side through the per-node cache, so an out-of-repo
caller using default opts on a node whose cache trails can see a transient
false "policy outdated" until the cache refills. Every in-repo caller (the
settings page, `assign_collection/2`) passes `hidden:` + `fresh: true` and is
consistent. Not fixed: changing the default read path of public functions is a
host-visible behavior change, and the false positive errs towards warning.

## Verified by trace (so the next reviewer need not re-derive)

- **The `a775bf9` GPC fix holds on every reset path.** `setReconciled(false)`
  keeps `"gpc-again"` when the signal is known (`serverGpc` or the stored
  value), and `reconciledAlready()` treats it as due while `recallServerGpc()`
  still answers true: hand-over failure, request failure, account change
  (`noteAccount` runs before `restoreConsent`, which re-reads the key) and a
  failed report in `decide/2` all preserve the signal and still force the
  recomparison. The localStorage stand-in path is unchanged (the signal was
  never persisted there). Idempotent on repeat resets; per-tab, so other tabs
  keep enforcing.
- **The attribution loop terminates.** GET `attributed: false` → POST `"sync"`
  → re-log + cookie re-issued with `"u"` → next GET computes `holds?` true.
  GET and POST compute `attribution_missing?` with the same source (`"sync"`)
  and the same log state, so they cannot disagree. Fail-open (`:error` →
  attributed) when the log cannot be read; a failed log write still re-issues
  the cookie, bounding the retry to once per browser session.
- **`is_same_decision`'s GPC clause is right in both directions:** a re-grant
  with the signal on is a new decision (re-logged, cookie re-issued with `"g"`);
  a sync neither marks nor unmarks (`not consent.gpc` keeps it the same
  decision, and the re-attribution branch re-issues `%{existing | …}`,
  preserving `existing.gpc`).
- **No stale version in `create_new_legal_post/2`:** `add_translation/3` is
  passed the pre-`update_post` post, but Publishing's `update_post` writes into
  the version named by `post[:version]` (it does not bump it), so the version
  handed to `add_language_to_post` is not stale.
- **`toggle_framework`'s read-backs are fresh on the writing node:** core
  invalidates the settings cache on every write path (`update_setting_with_module`,
  `update_json_setting_with_module`; the boolean writer delegates), so
  `get_consent_mode/0`'s framework-derived default re-reads the new list.
  Cross-node staleness until TTL remains, by design.
- **Templates:** the Do-Not-Track claim and the DPO-email conditional changed
  in all three languages with the EEx tags kept in sync (`localized_templates_test.exs`
  green). Gettext: no fuzzy entries anywhere; `en`'s empty msgstrs are
  pre-existing practice (172 at 0.8.0, 188 now — grew with the new strings).
- **`get_consent_status/1`'s no-identity fix is safe:** no production caller
  exists (only tests), so nothing relied on the unfiltered read.
- **The `hide_for_authenticated` fix is right:** core's checkbox renders a
  hidden `"false"` fallback, so notice-mode saves still submit both states;
  only strict-mode saves (box absent) take the keep-stored branch.

## Carried over, unchanged

`:needs_reset` is unreachable (now documented on `diagnose_legal_pages/0`); a
header-only browser gets the GPC refusal only once the server has answered; 
core's layouts still pass no `phoenix_kit_current_scope`, so no `data-account`
marker and the account-change recomparison waits for the next browser session;
`do_not_sell.eex` still prints its placeholders (first review's finding 5, a
product decision); the first review's findings 1–4 stay fixed in `a775bf9`.

## Not verified

The banner was not opened in a browser: `consent_browser_test.cjs` cannot start
here (`playwright` is not installed). Run it elsewhere and look at the daisyUI 5
colours and the GPC line on a host page before publishing — same outstanding
check as the first review.

## Gate

Core 3.14.1. `mix precommit` clean (exit 0: format, compile --warnings-as-errors,
credo --strict, dialyzer, deps.unlock --check-unused, hex.audit). ExUnit: 458
tests, 0 failures, integration tests included (Postgres reachable). JS:
38 tests, 0 failures (`consent_test.cjs`).
