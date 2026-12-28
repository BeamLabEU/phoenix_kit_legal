# PR #28 Review — Fix the generation language choice never reaching the server

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-28
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/28
**Author:** timujinne
**Status:** Open at the time of review (head `b058bd2`)
**Verdict:** Approve with the fix below, which is on branch `review/pr-28`

## What was checked

- The diagnosis is right. LiveView 1.2.18's `pushInput` throws
  `form events require the input to be inside a form` when `inputEl.form` is
  missing, so the choice never reached the server.
- The new form is not nested in either of the page's other two forms, its id
  is unique, and `class="contents"` keeps the flex layout.
- The event still carries `language`, which is what
  `handle_event("select_generation_language", …)` matches.
- The page has no other field with `phx-change`.

## Findings

### IMPROVEMENT - MEDIUM: the choice is lost on a reconnect — fixed

`phx-change` was on the `<select>`, not on its form. The LiveView client
recovers only forms that have an id **and** their own `phx-change`
(`getFormsForRecovery`). After a reconnect `mount/3` resets
`selected_generation_language` to the primary language, and the page follows
it. An admin who had chosen `ET` and then clicked Generate would replace the
primary-language text instead, live if the page is published.

Fixed by moving `phx-change` to the form, which already had an id. The event
and its `language` parameter are the same.

### NITPICK: the test depended on the attribute staying on the select — fixed

It asserted that a field with `select_generation_language` exists, so it would
have failed on the usual form-level binding. The scan is now a helper that is
first shown to catch a field outside a form, and a second test pins the form's
id, its `phx-change` and the select inside it.

### IMPROVEMENT - MEDIUM: a language added to a published page is live at once — not fixed

This was in the code before the PR, but the PR makes it reachable from the
page. Publishing keeps status per version, not per language
(`DBStorage.Mapper`: "status is version-level"), and
`update_existing_legal_post/3` adds the language to the existing version. So
generating `ET` for a published page publishes the Estonian text immediately,
while the notice under the table says "Generated pages are drafts. Have them
reviewed by a legal professional before publishing." The confirmation is also
inexact here: it says the page's current text is replaced, when a language is
being added.

Not fixed because it needs a decision: write the new language to a new draft
version, or keep the behaviour and correct the two texts (in all five
catalogues).

## Not verified

The reconnect behaviour was established by reading the LiveView client's
source, not in a browser.
