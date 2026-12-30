# PR #31 Review — Fit the settings page to a phone's screen

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-30
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/31
**Author:** timujinne
**Status:** Open at the time of review (head `e09fb56`)
**Verdict:** Approve with the two fixes below, which are on branch `review/pr-31`

## What was checked

- The settings template was rendered from `main` and from the PR in `en`, `de`,
  `et`, `fr`, `ru` and `uk` (PR #32's catalogue) and measured in headless
  Chromium at 320, 390, 768, 1024 and 1280 px, in five states: filled in, long
  unbroken company values, Publishing off, company not configured (with trashed
  pages, a generation running and the notice mode), and a declared entry with a
  long unbroken title.
- `main` scrolls sideways in 110 of the 150 cases. The PR scrolls in 12, all of
  them the last state (finding 1). With the fixes below: 0 of 150.
- The diff is layout classes only: no event, form, id or string changed.
- `wrap-anywhere` needs Tailwind 4.1 or later; an older build leaves the class
  out, and the page there is no worse than before.

## Findings

### IMPROVEMENT - MEDIUM: a declared entry with a long unbroken text still widens the page — fixed

"What this site collects" prints titles and data names declared by other
modules. A storage key or field name has no space to break at: a 51-character
title made the page 123 px too wide at 320 px and 53 px at 390 px. The entry's
text block now has `wrap-anywhere`, as the company preview got in this PR.

### NITPICK: a two-line mode badge overflows its frame — fixed

Older than the PR. At 320 px the German "Erst nach Zustimmung des Besuchers"
takes two lines, and daisyUI's badge has a fixed height, so the text ran over
the border and the description under it. The badge is `max-sm:h-auto` now.

Both are pinned in "what is too wide for a phone may wrap"; removing either
class fails that test.

### NITPICK: three texts still stick a little out of their boxes at 320 px — not fixed

Known from the review on the PR: the German "DPO Address" label, "Save
Settings" in French, the preview banner's text in Russian. None makes the page
scroll.

## Gate

`mix precommit` clean; full suite 475 tests, 0 failures, integration included.

## Not verified

The page was rendered without core's admin layout (a 256 px column stood in for
the sidebar), with sample data and DejaVu Sans, which is wider than usual system
fonts. No running host, real phone or other browser was used.
