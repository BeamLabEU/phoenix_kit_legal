# PR #34 Review — Use core's shared pieces: migration reader and components

**Reviewer:** Claude Opus 5.6
**Date:** 2027-01-01
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/34
**Author:** mdon
**Status:** Open at the time of review (head `809db10`)
**Verdict:** Approve with the fixes below, made on `review/pr-34`

## What was checked

- Core 3.15.0's `ModuleChain` against the reader it replaces: same marker
  format, a missing or unmarked table still reads 0, and an unreadable catalog
  raises. `up/1`, `down/1` and the statement builders use the same prefix rules
  as core's own install, so no host that installed core is refused.
- `up_statements/1` is unchanged, so the generated `ExpectedSchema` stays valid.
- `Values.blank_to_nil/1` answers as the removed helper did.
- The lock file: `bcrypt_elixir` 4.0 is allowed by core 3.15.0's requirement.
- The required-pages table, rendered from `main`, the PR and the fix in `en` and
  `de` with all seven frameworks, in headless Chromium with core's own `TableFit`
  hook, at viewports from 320 to 1440 px.

## Findings

### BUG - MEDIUM: the table got taller on a desktop and hid Status first — fixed

`fit` also packs every column but the first to its narrowest content. For a cell
of wrapping badges that is one badge per line. The PR also gave Status the
higher `priority`, and the highest number goes first, so whether a page is
published was the first thing to disappear.

| Viewport (`en`) | | `main` | PR | fixed |
|---|---|---|---|---|
| 1440 | tallest row | 99 px | 189 px | 78 px |
| 1280 | tallest row | 99 px | 189 px | 99 px |
| 1024 | dropped | none | Status | Required By |
| 768 | dropped | none | Status | none |
| 390 | table / wrapper | 651 / 326 | 473 / 326 | 329 / 326 |

Fixed: `fit_pack={false}`, the two priorities swapped, and the action buttons
wrap below `lg`. The buttons could not wrap before, which is why the table still
scrolled on a phone with both columns gone.

### IMPROVEMENT - MEDIUM: nothing tested the behaviour the reader was changed for — fixed

The new tests covered each marker form and an invalid prefix, not an unreadable
catalog. `unreadable_version_test.exs` runs the read against a repo that answers
an error and one that exits; both must raise `ModuleChain.UnreadableError`.

### IMPROVEMENT - MEDIUM: workarounds for cores below the new floor — removed

- `Legal.Web.CSP` only detected whether core has `PhoenixKitWeb.CSP`. It always
  does now, so the widget calls core and the module is gone.
- The consent endpoint's rate limit checked for `IpAddress.network/1`.
- The README and a comment described 3.14.1's layouts, which did not pass the
  signed-in user to the banner. 3.15.0's three layouts do.

### NITPICK: documentation left behind — fixed

`AGENTS.md` still gave the old prefix pattern, the old test schema name and
`~> 3.14.1` as its example, and did not mention `ModuleChain`. The template's
indentation did not follow the new tags.

## Not changed

- On a phone both Required By and Status are dropped, marked "+2" in the header.
  Keeping Status would bring the sideways scroll back. The PR's description
  mentions a card view on narrow screens; there is none, as that needs `items`.
- At 320 px the table still scrolls inside its frame (329 px in 256). Core gives
  the first column at least 192 px.
- `expected_schema.ex` is generated and still valid. Core's 3.15.0 generator
  would write a shorter file; that can wait for the next change to the chain.

## Not verified

The page on a running host: the table was rendered on its own with sample data
and DejaVu Sans, which is wider than usual system fonts.

## Gate

Core 3.15.0 from Hex, with PR #32 merged in. `mix precommit` clean; full suite
495 tests, 0 failures, integration included; `consent_test.cjs` 42 pass. The
three new tests fail on the old code (the PR's template, `main`'s reader).
