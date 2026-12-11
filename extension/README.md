# LexiLearn Browser Extension v1

A dependency-free Chrome / Microsoft Edge Manifest V3 extension. Capture English, French, and German words, keep their context, and review them. **Works immediately in local-only mode, without an account or API key.** All files for this implementation are inside `browser-extension/`.

## Install

1. Open `chrome://extensions` in Chrome or `edge://extensions` in Edge (Chromium 116 or newer).
2. Enable **Developer mode**.
3. Choose **Load unpacked** and select `C:\LexiLearn\browser-extension`.
4. Pin LexiLearn from the browser's extensions menu.

There is no build, package installation, remote JavaScript, or framework. After editing extension files, click Reload on its extension card and reload any webpages using the floating button.

## Use

- Highlight a word or short phrase on an ordinary webpage, right-click, choose **Add to LexiLearn**. A compact extension window opens. Check the language and sentence, add a translation if desired, and save. Missing translations are allowed.
- The toolbar popup has Home, Add Word, Vocabulary, and Settings. Home shows totals, due cards, and recent entries. Add Word works without selecting webpage text.
- Vocabulary supports search across words, translations, examples and notes, language filters, date/alphabetical sorting, expandable details, edit, and confirmed deletion. Large lists show 50 entries at a time.
- Start Review shows due cards. Attempt recall, reveal the translation/example, then choose Again, Hard, Good, or Easy. Every accepted rating is saved before advancing. Each due card appears once per session. An Again card is due in 10 minutes.
- Speaker buttons use Web Speech with `en-US`, `fr-FR`, and `de-DE`, preferring a matching installed voice. New requests cancel previous speech. Install system voices if unavailable. No microphone is needed; some system/browser voices may use network services.
- Settings includes French/English/German interface copy, dark/light theme, automatic language estimation, and translation targets French, English, German, and Arabic. Heuristic detection is deliberately modest; a single short word can be ambiguous. Always allow manual correction. Operational diagnostics and a few secondary labels remain English.
- Floating selection **+** is off initially. Enabling it asks for HTTP/HTTPS website access because selection events require a content script. Reload existing tabs after enabling. It ignores editable fields, hides on scroll/Escape, and does not transmit selections to a server.
- Browser-internal pages, extension stores, some PDFs, and other protected pages cannot be injected. Context-menu selection text can still open a capture form where available. Otherwise use manual Add Word. Selected text over 200 characters is rejected with a message.
- Unsaved toolbar form text is saved locally as a draft. Capture windows have independent session drafts and survive reopening while the browser session lasts. Capture windows are ordinary extension pages and can be closed after saving.

## Local data and concurrency

`chrome.storage.local` contains `state`: version, settings, vocabulary entries, sync metadata, and (only after cloud login) Supabase tokens. Local storage access is restricted to trusted extension contexts before initialization. Content scripts can request only floating-button configuration or open a capture; they cannot read vocabulary, settings, or tokens. The service worker validates sender URLs for privileged operations.

All vocabulary/settings/auth mutations pass through a service-worker promise queue. A single `storage.local.set` commits the entire state, including pending changes. Errors are shown before reporting success. Edit/delete/review operations check the previously displayed `updated_at` to reject stale windows. The queue prevents lost updates among simultaneous extension actions. Browser storage quotas still apply; failures preserve the last committed state. Uninstalling the extension or deleting its browser profile removes local data: browser storage is not a backup service.

Words have stable UUIDs, UTC ISO-8601 timestamps, language and translation-language codes, examples, notes, source URL/title, review fields, and sync status. Duplicate identity is NFKC-normalized, whitespace-collapsed, lowercased word plus language. Deletions retain tombstones (`deleted: true`), allowing offline deletion to reach other devices. Pending entries and tombstones form the durable offline queue; no in-memory-only queue is required. Deleted entries are hidden from the normal vocabulary UI.

Additional synchronization fields are `server_version` (optimistic concurrency counter), `deleted`, and a temporary `conflict` snapshot. `sync_status` is `pending`, `synced`, or `conflict`. Local-only entries legitimately remain pending until a cloud is connected. The visible state is **Local only** until signed in, then **Connected**, **Pending changes**, **Syncing**, or **Sync error**. “Connected” describes the configured authenticated session; successful server contact is established by Sync now, not simulated on configuration save.

`model.js` and `review.js` are the reusable model and scheduler. Flutter's inspected `mobile/lib/main.dart` is the Flutter counter starter and contains no vocabulary scheduler to match. This extension uses an SM-2-inspired v1 policy, not a claim of Flutter algorithm parity:

| Rating | Interval | Ease / repetition change |
| --- | --- | --- |
| Again | 10 elapsed minutes | ease −0.20, repetitions reset |
| Hard | at least 1 day, previous interval ×1.2 rounded | ease −0.15, repetitions +1 |
| Good | first successful repetition 1 day, second 6 days; then previous interval ×ease rounded | repetitions +1 |
| Easy | at least 4 days, previous interval (or 1) ×ease ×1.3 rounded | ease +0.15, repetitions +1 |

Ease is at least 1.3; every rating increments `review_count`. Intervals use elapsed 24-hour periods, including fractional days for Again. Edits preserve review fields. Reviews are not logged as a separate event history in v1; counts and the current schedule synchronize together. Conflicting reviews on two devices require an explicit local/cloud decision instead of silently merging or resetting them.

## Optional Supabase setup

**The extension does not include a deployed cloud project.** Local features do not depend on one. Configuration alone cannot make synchronization or automatic translation work.

1. Create a Supabase project. Review and execute **`cloud-contract.sql`** in its SQL editor. This file is a proposed new v1 schema, not a migration for another app's existing tables. Coordinate the model with Flutter/dashboard before sharing production data.
2. Enable a supported OAuth provider (**Google** or **GitHub**) in Supabase Auth and configure that provider's credentials on the server. Use Supabase's documented provider callback URL in the OAuth provider console.
3. In extension Settings, enter the project's HTTPS origin and a modern **public `sb_publishable_…` key**, select the provider, and Save settings. Grant access to that one origin when prompted. Legacy anon JWT keys are deliberately rejected to prevent accidentally accepting a service-role JWT. Never enter a private key or password.
4. Copy the exact `https://<extension-id>.chromiumapp.org/callback` redirect displayed in Settings into Supabase Auth's redirect allowlist. The extension ID can differ between Chrome/Edge or unpacked locations; allowlist each displayed redirect as needed.
5. Choose **Sign in with Supabase**. The extension uses Chrome Identity's interactive supported redirect flow, SHA-256 PKCE, code exchange, verified Supabase `/user`, and expiring tokens with refresh. No passwords are collected or stored. Unpacked extension ID stability matters for OAuth redirect registration.
6. Choose **Sync now**. Only after a successful response are rows marked synced. Optionally enable automatic sync: committed saves/reviews/deletions queue a retry after roughly 30 seconds, then every five minutes while signed in. A browser startup restores retries. Network errors leave all unacknowledged operations pending. Request timeouts are 20 seconds; no repeated rapid retry loop runs.

Account/project binding is persisted at the first login. Signing out clears local tokens, attempts Supabase logout, and leaves local vocabulary intact. To prevent cross-account upload, this local library cannot switch project/account; use a separate browser profile for another identity. Credentials are not sent to content scripts. Removing optional host access can disable cloud access; save Settings again to grant it. Broad optional website access for the floating button is separate from the narrow cloud-origin use; disabling the button unregisters its automatic content script but does not revoke shared host grants.

### Database and conflict contract

`vocabulary` has the shared fields listed above plus `user_id`, a generated normalized word, `server_version`, and tombstones. RLS permits authenticated users to select only their own rows. Anonymous access and direct authenticated writes are revoked. The `lexilearn_apply` RPC has a pinned empty search path and explicitly checks `auth.uid()` ownership for every write. It serializes UUID writes and atomically compares server versions before insert/update/delete-as-tombstone. Review fields are written with the entry. Physical deletes should not be performed by other clients; keep tombstones so offline devices cannot resurrect rows.

The REST adapter in `supabase.js` paginates user-filtered reads and calls the RPC for creates, updates and deletes. A version mismatch returns `{conflict:true, entry:<cloud row>}`. The worker retains both snapshots. Settings shows the full relevant fields and scheduling state for each copy, with **Keep local** / **Use cloud** decisions. Keeping local updates the expected version; a later remote write will cause another conflict rather than an overwrite. Clean rows only accept greater cloud versions. Unsynced local changes are never blindly replaced by cloud timestamps. This makes clock skew irrelevant for conflict ordering.

Unique words created independently with different UUIDs are not automatically merged; the SQL unique index or pull duplicate check reports the issue. Rename/delete the duplicate or coordinate IDs between clients before retrying. Server validation/authorization/network failures do not discard pending data. For a schema migration or production deployment, review and test RLS, the function, OAuth redirects and two-device conflicts against your actual project.

### Optional translation provider

`translation.js` is a protected Supabase Edge Function adapter, not an unofficial translation API. Deploy `POST /functions/v1/translate` separately and then enable it in Settings. The endpoint must validate the Supabase access token, enforce rate/size limits, and use a provider credential held only on the server. Request:

```json
{"text":"Nevertheless","source_language":"en","target_language":"fr"}
```

Response:

```json
{"translation":"Néanmoins"}
```

Only an explicit Translate click sends the current word and language codes; the sentence, notes, title and URL are not sent for translation. Returned text is never treated as HTML. No translation is invented or silently fetched. Without this endpoint, enter translations manually.

## Permissions and security

- `storage`: durable local vocabulary/settings and trusted token storage; `storage.session` holds session capture drafts.
- `contextMenus`: selected-text capture.
- `activeTab` + `scripting`: inject context extraction following the context-menu gesture. No mandatory all-sites host permission is requested.
- `identity`: optional Supabase OAuth PKCE flow.
- `alarms`: automatic offline retry while signed in and opted in.
- Optional HTTP/HTTPS host patterns: granted only for the floating button or selected cloud origin. Browser-protected pages remain inaccessible.

No `eval`, remote executable code, inline scripts, paid provider secrets, scraping, analytics, unsafe untrusted `innerHTML`, or webpage exposure of tokens. Captured text is inserted with `textContent` or form values. Links accept only HTTP(S). Unsaved selections stay on-device unless the user explicitly clicks Translate; saved content is uploaded only by Sync now or the opted-in automatic sync preference.

## Verification

Implementation receives brief static verification only, as requested. Browser installation, speech voices, and live cloud/OAuth integration still require checking in your browser and configured project. Suggested manual smoke check: load unpacked; right-click a selection; save; reopen the popup; search/edit it; reject a duplicate; review/rate; restart the browser; confirm persistence; delete. Try a protected page and offline mode, then optionally verify floating permissions and cloud conflicts. No automated test suite or testing dependencies are included.

References: [Chrome action API](https://developer.chrome.com/docs/extensions/reference/api/action), [Supabase PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow).
