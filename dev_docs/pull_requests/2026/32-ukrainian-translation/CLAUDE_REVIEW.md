# PR #32 Review — Add Ukrainian (uk) translation

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-30
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/32
**Author:** timujinne
**Status:** Open, draft at the time of review (head `8b3e7c2`)
**Verdict:** Approve; no change needed. Merge once the author takes it out of draft

## What was checked

- Every `msgstr` was read against its `msgid`. The meaning holds, including the
  strings visitors read: the Global Privacy Control notice names the opt-out and
  the Marketing category, and the four consent categories are distinct.
- The new tests compare the catalogue with `default.pot` both ways, the
  placeholders in every plural form, and the three plural forms at 1, 2, 5, 11
  and 21.
- A page generated for `uk` does not mix languages. There is no Ukrainian
  template, so `TemplateGenerator.resolve/2` answers `"en"`, and `render_page/2`
  takes the title, the declared entries and their legal basis from that resolved
  locale rather than from the one asked for.
- No list of locales in `lib/` or the README needed `uk`; `AGENTS.md` is updated
  in both places.
- In Chromium, with PR #31's template, the Ukrainian settings page has no
  sideways scroll from 320 to 1280 px.
- It merges cleanly with `review/pr-31`.

## Findings

None.

## Gate

`mix compile --force --warnings-as-errors` and `mix format --check-formatted`
clean; full suite 481 tests, 0 failures, integration included. `credo` and
dialyzer were not run on this branch: it changes no code under `lib/`.

## Not verified

The consent banner itself in Ukrainian in a browser; only the settings page and
its preview were rendered.

## Second review — 2027-01-01, head `6953c7a`

No longer a draft. The one commit since the first review rewords two strings so
that an opt-in law "requires prior consent"; both read correctly and keep their
framework names. Merged together with PR #34. That PR moves the template's lines,
so the line references in the catalogue were refreshed; no text changed.
No findings.
