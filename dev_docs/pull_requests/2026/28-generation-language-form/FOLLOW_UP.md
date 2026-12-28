# PR #28 — Follow-up

**Date:** 2026-12-28

| Finding | Resolution |
|---|---|
| The choice is lost on a reconnect | Fixed in `bd5062a`, merged with the PR |
| The test depended on the attribute staying on the select | Fixed in `bd5062a` |
| A language added to a published page is live at once | Fixed after the merge, in the commit that adds this file |

## The published-page fix

A language the live version lacks is written to a draft version beside it: the
newest unscheduled draft if one is waiting, else a copy of the live version.
Rewriting a language that is already live still happens in place, after the
page's confirmation.

What had to change with it:

- **Consent version.** Publishing's list describes the newest version, so a
  waiting draft would have asked every visitor for consent again. The timestamp
  now comes from the live version. This also covers drafts made in Publishing.
- **Publish.** The button and `publish_page/2` saw only the live version. The
  button now shows while a draft waits, and publishes it.
- **Old text coming back.** A draft holds copies of the live texts. When a live
  language is regenerated, its copy in the draft is rewritten too, unless
  somebody edited it.
- **Confirmation.** It is asked only when the chosen language already has text.
- **Host page stores.** `create_version_from/4` is an optional callback; a store
  without it refuses the generation instead of publishing the text.

Checked against real Publishing 0.24.0 in a scratch database (generate, publish,
add two languages, regenerate, publish the draft), besides the unit tests. The
settings page was not opened in a browser.

## Known limits

- Publishing the draft gives the policy a new date, so visitors are asked for
  consent again at that point.
- `policy_record/1` names the template last generated for a language, also while
  that text is still a draft. Its documentation already says it does not
  identify the published revision.
