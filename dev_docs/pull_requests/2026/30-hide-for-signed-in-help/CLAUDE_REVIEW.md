# PR #30 Review — Update the hide-for-signed-in help: core's pages honour it too

**Reviewer:** Claude Opus 5.6
**Date:** 2026-12-30
**PR:** https://github.com/BeamLabEU/phoenix_kit_legal/pull/30
**Author:** mdon
**Status:** Open at the time of review (head `f38a11b`, includes PR #29)
**Verdict:** Approve with the fixes below, which are on branch `review/pr-30`.
Without the first one the PR's claim is false.

## What was checked

- BeamLabEU/phoenix_kit#1157 is merged, and core's three layouts pass the
  scope. It is not in a Hex release: the newest is 3.14.1, from before it.
- The catalogues' message ids match a fresh extraction.

## Findings

### BUG - HIGH: the banner came back after the server had hidden it — fixed

For a signed-in user with the setting on, `cookie_consent/1` rendered nothing.
On a page without `#pk-consent-root`, `phoenix_kit_consent.js` fetches the
config and injects the widget itself if core's bundle, with its older copy of
the manager, loaded first. Core's root layout loads it first, and so do most
hosts. The config endpoint does not look at who is asking, so the banner was
shown. The setting therefore had no effect on such pages, with or without
phoenix_kit#1157. The script could not tell "hidden for this user" from "this
layout has no component", and the injection exists for the second.

The bug predates this PR: the injection came with PR #25.

Fixed: the hidden component leaves `<div id="pk-consent-hidden" hidden>`, and
the script starts from it instead of injecting. It carries the widget's
`data-*` settings, because doing nothing on such a page would be wrong too: a
refusal made before signing in, or Global Privacy Control, would never reach
Google's consent mode. With no decision, strict mode keeps Google's signals
denied, as it does for a visitor who has not answered.

### IMPROVEMENT - MEDIUM: strict mode had no checkbox for a setting it obeys — fixed

The setting is on by default and applies in both modes, but its checkbox was
shown in notice mode only. Once hiding works, a strict site would lose the
banner and the floating icon for signed-in users with nothing on the page to
turn that off. The checkbox is now shown in both modes.

### NITPICK: documentation still said core's layouts never pass the scope — fixed

The README (twice) and a comment in `cookie_consent.ex` now name the core
versions that do not: 3.14.1 and older.

## Open

- **Release order.** On core 3.14.1 the setting still has no effect on core's
  own pages, and the help no longer says so. Release this after the core
  version with phoenix_kit#1157. Raising the `phoenix_kit` floor to that
  version would close the gap.
- **Changed behaviour to mention in the changelog.** Signed-in users on pages
  that pass the scope stop seeing the banner and the icon, because the default
  is on. Where they are hidden, those users cannot change or withdraw a choice.
  A strict (GDPR) site may want the setting off. Whether the default should
  differ by mode is the maintainer's decision.

## Verification

- `mix test`: 474 tests, 0 failures.
- `node --test test/javascript/consent_test.cjs`: 42 pass. Three of the four
  new tests fail on the script before the fix; the fourth pins the injection on
  a page with no component.
- Chromium, with core 3.14.1's own `phoenix_kit.js` loaded first: the banner is
  visible with the old script and an empty render, and absent with the new
  script and the stand-in element. `consent_browser_test.cjs` passes.
- The parts of `mix precommit`, run one by one: all clean.
- Not checked: a running host with a signed-in user, and the settings page in a
  browser.

## Follow-up — 2027-01-01, core 3.15.0

The release-order point above is closed. Core 3.15.0 contains phoenix_kit#1157:
its root, dashboard and admin layouts all pass the scope (read in the released
package). PR #34 raises the floor to that version, so the setting works on core's
own pages on every core this module accepts.
