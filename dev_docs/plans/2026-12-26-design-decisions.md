# Design decisions (2026-12-26)

Leftovers from the review rounds of PR #27, settled with the external AI panel.
Panel: codex (GPT-6.3-Astra), grok (Grok 4.7), agy (Gemini 4 Neon, told to use no tools), vibe (Mistral Large 4), kimi (K3.1 Pro). Each seat gave a verdict per item on a brief with file:line context; decisions below follow the arguments, not the vote count. Items marked **Max** are not built: they are data-model, hard-to-undo, money/pricing or visible privacy/security calls.

| # | Question | Decision | Why |
|---|---|---|---|
| LG1 | `create_or_update_legal_post/2` CaseClauseError | Catch-all `{:error, reason}` clause (9251063) | Readable error reaches Generate / Generate All. (Batch item 1, Generate All per-page errors, and the `publish_page/2` half were already fixed.) |
| LG2 | Any trashed post triggers Reset that deletes live pages | Trash no longer triggers `:needs_reset` (shown as an info line); issue strings translated; `@unpublished_pages` refreshed after a reset (fb74add) | Generation already restores a trashed slug; a one-click delete of published policies is the dangerous path. |
| LG3 | `update_company_info/2` writes an unread key | `@doc deprecated:` (not `@deprecated`, which would warn in every consumer building with warnings as errors) pointing to Organization settings; behaviour kept; a warning (no data logged) when core's `company_info` shadows the write; removal in the next major (c3933b5) | Writing core's key would write another owner's setting. |
| LG4 | Policies promise DNT and GPC handling | Built: the Cookie Policy says the site does not respond to Do Not Track for every framework (en, et, ru) (a1657cc). **Max**: GPC: implement it as a refusal (incl. overriding an existing grant, codex) or reword the do-not-sell promise | DNT has no implementation and no legal force: removing a false claim. GPC is legally significant under CPRA; both paths are legal-text/consent policy. |
| LG5 | Non-primary-first generation leaves primary empty | On new-post creation the primary-language page is rendered (English template fallback) and written first, then the requested translation; an existing primary is never overwritten (8e58807) | Avoids an empty public primary page. |
| LG6 | Acceptable Use unreachable; hide-for-authenticated inert in core layouts | Acceptable Use added as an optional page of every framework; help line by the checkbox and README say core's layouts do not pass the scope yet. Cross-repo follow-up (core): pass `phoenix_kit_current_scope` in root, dashboard and layout_wrapper (c56b8ef) | Template already exists in three languages. |
| LG7 | Shared-browser consent re-log | **Max** (not built). Recommended: codex's server-side check (on an identical signed-in decision, log unless an audit row for this consent id, version, decision and user exists): no cookie change | Changes what the consent audit records; cookie-hash option adds a linkable pseudonymous id. |
| — | CHANGELOG note under released 0.8.0 | No change by agents. Commit a2d9e46 (the 0.8.0 note) was authorized by Max in an earlier round; whether to repeat it in the next release entry is his when he cuts it | Releases and CHANGELOG are Max's. |

Tests: 2dc9825 (7 of the new tests fail with the lib/template changes reverted). Gettext: 984b80a (et, ru, de, fr translated).
