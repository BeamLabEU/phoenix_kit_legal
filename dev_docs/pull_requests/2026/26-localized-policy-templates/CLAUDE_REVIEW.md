# PR #26 Review — Localized policy generation and consent records (and everything since 0.7.0)

**Repo:** `BeamLabEU/phoenix_kit_legal`
**Range:** `0.7.0..c033a65` — PR #26 (merge `e90e1fc`), the nonce-CSP widget
work (`f8fd87e`), the core floor raise to 3.5.0 (`cc3ba1c`) and dependency
updates. Everything unreleased since the last Hex release (0.7.0, 2026-10-27).
**Authors:** Max Don (PR #26), Dmitri Don (CSP, deps)
**Reviewer:** Claude Opus 5.5
**Date:** 2026-11-29
**Verdict:** **APPROVE with post-merge fixes.** One stale-cache race in the
consent record's template provenance is fixed; one double template resolution
on the consent write path and a duplicated locale validator are folded into
one; stale docs corrected. Two release-time items are recorded for whoever
cuts 0.8.0. The Codex review's five findings were re-checked and hold.

---

## What was reviewed

- `Legal.PageStore` and its two adapters: every former direct
  `PhoenixKit.Modules.Publishing` call goes through `adapter/0`; a
  misconfigured `:page_store` is ignored and logged once (`:persistent_term`).
- `TemplateGenerator.resolve/2,3` (host translation → host English → bundled
  translation → bundled English), `render_resolved/2` fingerprinting the bytes
  it evaluated, the Estonian/Russian templates.
- `Legal.render_page/2`, the reworked `generate_page/2` write path
  (`update_translation/3` refusing a post in another language),
  `remember_template/2` under an advisory lock, `policy_record/1` on every
  consent write, `ConsentController.request_locale/2`.
- The CSP work: `Web.CSP.nonce/1`, `data-pkl-consent` buttons and the one
  document listener, `adoptStyle/1`, the released script's nonce.
- Dropped feature detection (`PhoenixKitWeb.Actor`, 4-arity settings writers)
  now that the floor is core 3.5.0.

Verified against sources rather than descriptions: core 3.5.0 (fetched from
Hex) has `PhoenixKitWeb.Actor.opts/1`, every `*_with_module/4` writer,
`get_json_setting_cached/2` and `Cache.invalidate_now/2`, and has **no**
`PhoenixKitWeb.CSP` — so dropping the first two detections is safe and keeping
the CSP one is required. Publishing's mapper returns `:language` on both
`read_post/4` and `add_language_to_post` results, which `update_translation/3`
matches on. `Plug.Parsers` parses `DELETE` bodies (`@methods ~w(POST PUT PATCH
DELETE)`), so the withdrawal's `locale` reaches `forget/2`.

## Findings

### 1. BUG - MEDIUM — Consent records named the previous template after a regeneration (fixed)

`remember_template/2` writes `legal_page_templates` inside
`repo.transaction/1`. Core's `update_json_setting_with_module/4` invalidates
the settings cache **inside** that transaction, before the commit. A consent
write in another process between the invalidation and the commit misses the
cache, reads the row as it was before the commit, and refills the cache with
it. `policy_record/1` reads that key through the cached reader only, so every
consent decision afterwards recorded the old `template_versions` (or
`"resolved"` instead of `"generated"`) until the entry's TTL expired (five
minutes on current core; there was no TTL at all on some older ones). A
consent audit trail naming the wrong policy text is the one thing this
provenance exists to prevent.

**Fix:** `PhoenixKit.Cache.invalidate_now(:settings, ["legal_page_templates"])`
once the transaction has returned (`legal.ex`, `remember_template/2`).
Synchronous on purpose: the next consent write must not see the stale entry.

**Test:** `render_page_test.exs` — "a consent recorded after a generation
names the generated template". A settings writer performs core's write and
then refills the cache with the pre-commit value, as the racing process would;
`policy_record("en")` must still say `"generated"` with the rendered version.
Confirmed red with the invalidation removed, green with it.

### 2. IMPROVEMENT - MEDIUM — `policy_record/1` resolved each template twice (fixed)

For a page with no generation record, `policy_template/3` called
`TemplateGenerator.template_version/2` and `resolved_locale/2`, each running
the full resolution (up to ~9 `File.exists?` calls across host and bundled
paths). It ran on every consent `POST`/`DELETE`, and the two answers could
describe different files if a host template appeared between them, the same
mismatch the Codex review fixed for generation.

**Fix:** `TemplateGenerator.resolved_template/2` returns `{locale, version}`
from one resolution; `template_version/2` is defined through it and
`policy_template/3` uses it. Test in `localized_templates_test.exs` pins it to
the two single-purpose functions across `en`, `et`, `et-EE`, `ru`, `de`, `nil`
and a path-traversal string.

### 3. NITPICK — Two copies of the language-code pattern (fixed)

`Legal.clean_locale/1` (what the consent record keeps) and
`TemplateGenerator.locale_candidates/1` (what may name a template file) each
carried `~r/^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$/`, only the first with the
16-byte cap. They now share `TemplateGenerator.clean_locale/1`;
`Legal.clean_locale/1` delegates. Side effect: a tag longer than 16 bytes now
resolves to English, as the consent record already treated it.

### 4. NITPICK — `enable_system/0` wrote the enabled flag in two copies (fixed)

The two `cond` branches repeated the same write and result mapping. They share
`put_enabled/0`.

### 5. NITPICK — Stale docs (fixed)

- `AGENTS.md` said `put_setting/4` feature-detects the 4-arity writers
  (core ≥ 2.16) and that `actor_opts/1` uses `PhoenixKitWeb.Actor` "when it is
  there". `cc3ba1c` removed both fallbacks; the text now says so.
- `lib/phoenix_kit_legal.ex` pointed at an AGENTS.md section ("Consent Config
  Endpoint Contract") that no longer exists. It now says "Feature notes", and
  the Publishing line says required and reached through `PageStore`.

## Recorded, not changed

- **CHANGELOG, for the 0.8.0 release commit.** `## Unreleased` covers only the
  CSP work. It still needs: the `PageStore` adapter (`:page_store` config,
  enabling without Publishing, `render_page/2`), Estonian/Russian templates
  and the resolution order, template provenance in consent metadata
  (`locale`, `policy_locale`, `template_versions`, `template_sources`) and the
  new `legal_page_templates` setting, the core floor raised to `>= 3.5.0`
  (a breaking change for hosts on 2.65–3.4, so a minor bump at least), the
  new Data-collection line in the module's own declaration, and finding 1.
  Separately, the **0.7.0 entry is misfiled** at about line 376, between
  0.3.x entries, not above 0.6.0. Both left to the release commit per
  AGENTS.md ("CHANGELOG entries land with the release commit").
- **`policy_record/1` touches the filesystem on every consent write** (host
  and bundled template lookups, one read and a SHA-256 per page with no
  generation record). Bounded by the endpoint's rate limit and a handful of
  stats; caching it would need invalidation on host template changes. Left.
- **Settings LiveView `mount/3` calls `Legal.get_config/0` and the adapter's
  `enabled_language_codes/0`**, which query, and mount runs twice. Predates
  this range (the adapter only replaced the direct call); left.
- `enable_system/0` and `disable_system/0` write through `Settings` directly,
  not `put_setting/4`: they are behaviour callbacks with no actor to thread,
  and `enable_without_publishing_test.exs` asserts the real row. Predates
  this range; left.

## Gate

`mix precommit` (compile `--warnings-as-errors`, format, `credo --strict`,
dialyzer, `deps.unlock --check-unused`, `hex.audit`), the full `mix test`
including the `:integration` tests against `phoenix_kit_legal_test`, and
`node test/javascript/consent_test.cjs`. Results in `FOLLOW_UP.md`.
