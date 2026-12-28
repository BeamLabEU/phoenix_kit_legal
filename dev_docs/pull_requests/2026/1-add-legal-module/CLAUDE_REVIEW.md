# PR #1 Review — Add Legal module implementation

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28 (retrospective: reviewed against `main` at `e214475`)
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/1
**Author:** timujinne
**Status:** Merged 2026-03-28
**Verdict:** Superseded in most parts; one open item remains

## Scope of this review

The extraction of the module from core (24 files, +5530). Almost all of it has
been rewritten since and reviewed with the PRs that did so. This review read
the consent-log schema, the consent-config controller and the "Do Not Sell"
template as merged, and checked which of their defects are still in `main`. It
is not a line-by-line review of the original diff.

## Findings

### 1. BUG - HIGH: `ConsentLog.get_consent_status/1` without an identity answers for other visitors — fixed in PR #27

With neither `:user_uuid` nor `:session_id` the query had no `where`, so it
loaded the whole table and returned the latest row of each type, whoever it
belonged to. Still in `main`; open PR #27 returns `%{}` and adds a uuid
tie-break for rows of the same second.

### 2. BUG - MEDIUM: `log_consents/2` was not atomic — fixed since (PR #14)

Entries were inserted one by one, so a rejected type left the others written.
It is one transaction now.

### 3. BUG - MEDIUM: the "Do Not Sell" page can publish a placeholder — OPEN

`priv/legal_templates/do_not_sell.eex:52` (and the `et`/`ru` files) prints
`[privacy@yourcompany.com]` when no DPO email is set. The "Click the button
below" step above it is followed by bold text, not a button or a link. A site
can therefore publish an opt-out page on which two of the three methods do not
work. Not fixed here: what to offer instead is legal text and a product
decision (link to the banner's preferences, refuse to generate without an
address, or fall back to the contact section as PR #27 does in the Privacy
Policy).

### 4. NITPICK: consent-config controller — removed since (PR #12)

The per-user answer and its cache header are gone with the controller; core
owns the endpoint.
