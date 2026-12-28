# PR #27 Review — Add Global Privacy Control to the consent banner; fix legal page errors, page generation and the policy texts

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/27
**Author:** Max Don (`mdon`)
**Status:** Open; reviewed at `7f98934`, merged with `main` at `e214475` (core 3.14.1)
**Verdict:** **APPROVE with the fixes on branch `review/pr-27`.**

## Summary

The PR does what its description says. Checked against the producing code:

- The policy version compares `DateTime`s chronologically; the bare
  `Enum.max/1` in `main` really does order them day first.
- `get_consent_status/1` without an identity no longer returns other
  visitors' rows.
- Attribution compares the user's latest log rows, so an older match cannot
  hide a later withdrawal, and a sync does not override a refusal.
  `status/2` still makes no query.
- Trashed posts no longer offer a Reset that deletes published pages.
- Generating a non-primary language first leaves a complete primary draft.

Findings 1 to 4 are fixed on the branch with tests; 5 to 7 are on record.

## Findings

### 1. BUG - MEDIUM: browser and server could disagree on a GPC marketing grant — FIXED

`phoenix_kit_consent.js`, `reconcileWithServer`. The browser keeps a `gpc` mark
on a grant made under the signal, the server its own `g`. The comparison looked
at the categories only, so the marks could differ for as long as the decision
lasted:

- The report of an "Accept all" fails, or the cookie is lost or its key is
  rotated. The decision is handed over as a sync, which never sets `g`. The
  server then answers `:denied` while the browser releases marketing scripts
  and grants Google's `ad_*`.
- The browser sends the header without exposing
  `navigator.globalPrivacyControl`, and the visitor accepts. The server marks
  the grant, the browser does not, and marketing stays off against the
  visitor's choice.

`settleGpcGrant` now takes the server's mark when the two are compared. If the
server does not see the signal (a proxy strips the header), the local mark
stays.

Consequence: a grant whose report never arrived is dropped to "refused", with
the notice shown, and the visitor has to grant it again. That follows the PR's
own rule that a sync never makes such a grant.

### 2. BUG - MEDIUM: GPC seen only by the server was forgotten on the next page — FIXED

`serverGpc` lived in memory, and the server is asked once per browser session.
From the second page on, a browser that sends only the header had its stored
marketing grant applied again. The fact is now kept for the session as the
value of the existing `pk_consent_synced` key, so there is no new storage item
to declare.

### 3. BUG - MEDIUM: cached reads where a stale value is written back or published — FIXED

The PR moved `get_selected_frameworks/0` and `get_company_info/0` to the cached
readers. Core's settings cache is per node and its invalidation is not
broadcast. On a host with several nodes:

- `toggle_framework` changes a stale list and drops a framework that an admin
  added through another node, which is what its new comment says it prevents;
- `update_company_info/2` merges into stale details;
- pages are generated from stale company details or frameworks.

All three passed through uncached reads before. They now ask for
`fresh: true`; rendering keeps the cache. On a single node the PR's code was
correct, since core's invalidation and the next read are ordered.

### 4. NITPICK: the trash note promised to restore posts it cannot — FIXED

`diagnose_legal_pages/0` counted every trashed post in the group, but
generation restores page types only. The note now counts those;
`trashed_count` still counts all.

### 5. IMPROVEMENT - MEDIUM: `:needs_reset` is unreachable — not changed

`issues` is always `[]`, so `reset_legal_pages/0`, its event and the warning in
the template cannot run. The PR documents this and keeps them for a collision
that the store cannot restore. Removing them is reasonable, but it is a public
function and the author's decision is recorded.

### 6. NITPICK: a header-only browser gets the refusal late — not changed

With no stored decision the server is not asked, so such a browser sees the
banner without the GPC line. With a stored grant, marketing already released on
the first page of a session has run before the answer arrives. Server-side
`status/2` is right in both cases, and the README tells hosts to gate marketing
tags on it. Asking the server on every first visit costs more than this is
worth.

### 7. NITPICK: CHANGELOG line under the released 0.8.0 — not changed

AGENTS.md puts CHANGELOG entries in the release commit. The PR says the line
was asked for, so it stays. The next release entry should repeat it: this PR
declares `pk_consent_account`, which changes the fingerprint again, and every
host will see the "generate the Cookie Policy again" notice.

## Not verified

The banner was not opened in a browser, here or, by its description, in the
PR. The daisyUI 5 colours and the GPC line need a look on a host page before
release.

## Gate

Core 3.14.1, on the branch with `main` merged in. `mix precommit` was run as
its separate steps: compile with warnings as errors (not `--force`), format,
`credo --strict`, dialyzer, `deps.unlock --check-unused` and `hex.audit`, all
clean. ExUnit: 457 tests (404 unit, 53 integration), 0 failures. JS: 36 tests,
0 failures; three of the four new ones fail without the script fix, the fourth
is a control.
