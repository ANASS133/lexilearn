# LexiLearn Cross-Platform Cloud Synchronization Compatibility Assessment

**Workspace:** `C:\LexiLearn`  
**Scope:** `mobile/` (Flutter), `web-dashboard/` (Vanilla JS + IndexedDB), `browser-extension/` (Chrome MV3), `supabase/` (PostgreSQL + RLS)  
**Date:** 2026-11-22

---

## 1. Executive Summary

Cloud synchronization is **not yet compatible across all three clients** even though `public.vocabulary`, `public.review_logs`, `public.quiz_results`, and `public.user_settings` exist in Supabase:

1. **Write Protocol Mismatch (`vocabulary`)**:
   - **Browser Extension** and **Web Dashboard** write exclusively through the version-checked RPC `public.lexilearn_apply(p_entry, p_expected_version)` and expect `server_version >= 1` on every cloud row.
   - **Flutter Mobile** currently calls `client.from('vocabulary').upsert(decoded, onConflict: 'id')` directly and never passes or increments `server_version`.
   - If `public.vocabulary` revokes direct `INSERT`/`UPDATE` (as in `browser-extension/cloud-contract.sql`), **Mobile writes will fail with permission denied**. If direct `INSERT`/`UPDATE` is allowed without `lexilearn_apply`, **Mobile rows with `server_version = 0` will crash Web Dashboard's `checkedCloud()` validator** (`server_version < 1`), and Mobile will silently overwrite concurrent Extension/Web edits.
2. **Secondary Tables Not Yet Synced**:
   - **None** of the three clients currently push or pull `review_logs`, `quiz_results`, or `user_settings` to Supabase.
   - Each client stores different optional fields and uses different preference keys/scales (e.g., Mobile TTS rate `0.2–1.0` vs Web `SpeechSynthesis` rate `0.7–1.2`).
3. **Duplicate-Word Unique Constraint**:
   - `vocabulary_unique_word` on `(user_id, language, normalized_word) WHERE NOT deleted` can fail with `23505` if two clients create the same word offline with different UUIDs.

---

## 2. Client-by-Client Implementation Audit

### 2.1 Vocabulary Model & Columns

| Field | Browser Extension (`model.js`) | Web Dashboard (`model.js`) | Flutter Mobile (`vocabulary_entry.dart`) | Required Cloud Type |
|---|---|---|---|---|
| `id` | `uuid` | `uuid` | `uuid` | `uuid PRIMARY KEY` |
| `user_id` | omitted on write (RPC sets `auth.uid()`) | omitted on write (RPC sets `auth.uid()`) | sent in `toCloudJson()` | `uuid NOT NULL DEFAULT auth.uid()` |
| `word` | `1..200` chars | `1..200` chars | `1..200` chars | `text NOT NULL` |
| `normalized_word` | server-generated | server-generated | SQLite-only (omitted from cloud JSON) | `text GENERATED ALWAYS AS (...) STORED` |
| `language` | `'en' \| 'fr' \| 'de'` | `'en' \| 'fr' \| 'de'` | `'en' \| 'fr' \| 'de'` | `text CHECK (language IN ('en','fr','de'))` |
| `translation` | `0..2000` chars | `0..2000` chars | `0..2000` chars | `text NOT NULL DEFAULT ''` |
| `translation_language` | `'en' \| 'fr' \| 'de' \| 'ar'` | `'en' \| 'fr' \| 'de' \| 'ar'` | `'en' \| 'fr' \| 'de' \| 'ar'` | `text CHECK (... IN ('en','fr','de','ar'))` |
| `example` | `0..5000` chars | `0..5000` chars | `0..5000` chars | `text NOT NULL DEFAULT ''` |
| `notes` | `0..5000` chars | `0..5000` chars | `0..5000` chars | `text NOT NULL DEFAULT ''` |
| `source_url` | `http(s)://`, `<= 4000` | `http(s)://`, `<= 4000` | `http(s)://`, `<= 4000` | `text NOT NULL DEFAULT ''` |
| `source_title` | `0..500` chars | `0..500` chars | `0..500` chars | `text NOT NULL DEFAULT ''` |
| `created_at` | UTC ISO-8601 | UTC ISO-8601 | UTC ISO-8601 | `timestamptz NOT NULL` |
| `updated_at` | monotonic UTC ISO-8601 | monotonic UTC ISO-8601 | UTC ISO-8601 | `timestamptz NOT NULL` |
| `review_count` | `int >= 0` | `int >= 0` | `int >= 0` | `integer NOT NULL DEFAULT 0` |
| `repetitions` | `int >= 0` | `int >= 0` | `int >= 0` | `integer NOT NULL DEFAULT 0` |
| `interval_days` | `float >= 0` (e.g. `10/1440`) | `float >= 0` | `double >= 0` | `double precision NOT NULL DEFAULT 0` |
| `ease_factor` | `float >= 1.3` (default `2.5`) | `float >= 1.3` | `double >= 1.3` | `double precision NOT NULL DEFAULT 2.5` |
| `next_review_at` | UTC ISO-8601 | UTC ISO-8601 | UTC ISO-8601 | `timestamptz NOT NULL` |
| `last_reviewed_at` | not stored | local-only (stripped in `cloudPayload`) | local-only (stripped in `toCloudJson`) | optional nullable `timestamptz` |
| `server_version` | `0` local, `>= 1` cloud | `0` local, `>= 1` cloud | `0` default (not incremented!) | `bigint NOT NULL DEFAULT 1` |
| `deleted` | `boolean` tombstone | `boolean` tombstone | `boolean` tombstone | `boolean NOT NULL DEFAULT false` |

### 2.2 Review Scheduling Parity

All three applications implement the **exact same SM-2-inspired formula**:
- `again`: `repetitions = 0`, `interval_days = 10 / 1440` (10 minutes), `ease -= 0.2`
- `hard`: `repetitions += 1`, `interval_days = max(1, round((interval_days || 1) * 1.2))`, `ease -= 0.15`
- `good`: `repetitions += 1`, `1` day (rep 1), `6` days (rep 2), `max(1, round(interval_days * ease))` (rep 3+)
- `easy`: `repetitions += 1`, `max(4, round((interval_days || 1) * ease * 1.3))`, `ease += 0.15`
- Minimum `ease_factor = 1.3`.

**Important:** `interval_days` MUST be `double precision` in PostgreSQL (not `integer`) so the `again` interval (`0.006944...` days) is preserved without rounding/truncation errors.

### 2.3 Secondary Tables (`review_logs`, `quiz_results`, `user_settings`)

| Table | Mobile Local Fields | Web Dashboard Local Fields | Browser Extension | Sync Implemented? |
|---|---|---|---|---|
| `review_logs` | `id`, `vocabulary_id`, `rating`, `reviewed_at` | `id`, `vocabulary_id`, `word`, `language`, `rating`, `reviewed_at`, `previous_interval`, `interval_days` | None | **No** (all 3) |
| `quiz_results` | `id`, `language_filter`, `total_questions`, `correct_answers`, `completed_at` | `id`, `language_filter`, `total_questions`, `correct_answers`, `completed_at`, `strict_accents` (+ separate `typingResults`) | None | **No** (all 3) |
| `user_settings` | `theme_mode`, `default_learning_language`, `preferred_translation_language`, `daily_goal`, `speech_rate` (`0.2..1.0`), `auto_play_pronunciation` | `theme`, `interface`, `language`, `target`, `goal`, `speed` (`0.7..1.2`), `strictAccents` | `target`, `interface`, `detect`, `floating`, `theme`, `autoSync`, `translation`, `provider` | **No** (all 3) |

---

## 3. Security & RLS Assessment

1. **Direct `INSERT`/`UPDATE` on `vocabulary`**:
   - Allowing direct client `UPDATE` on `public.vocabulary` risks `server_version` spoofing and lost updates.
   - **Recommendation**: Keep `SELECT`-only RLS on `public.vocabulary` for `authenticated` and route all writes through `public.lexilearn_apply(...)` (`SECURITY DEFINER`, `SET search_path = ''`, `auth.uid()` enforcement).
2. **`review_logs` & `quiz_results` Immutability**:
   - RLS must enforce `auth.uid() = user_id` on `SELECT` and `INSERT` (`WITH CHECK (auth.uid() = user_id)`).
   - Do not grant `UPDATE` to `authenticated` on append-only history tables.
   - `review_logs` must verify that `vocabulary_id` belongs to `auth.uid()` (via RLS `WITH CHECK` subquery or FK + ownership check) so a user cannot attach logs to another user's word ID.
3. **`user_settings` Isolation**:
   - Keyed by `user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE` with `auth.uid() = user_id` for `SELECT`, `INSERT`, `UPDATE`.
4. **API Keys**:
   - Extension and Web Dashboard enforce `sb_publishable_...` keys over HTTPS and reject `service_role` / `sb_secret_` keys. Mobile should likewise only ever use the public publishable/anon key.

---

## 4. Unified Synchronization Protocol (v1)

All three clients should follow one consistent protocol:

1. **Vocabulary Push**:
   - Push pending local mutations (creates, edits, soft-delete tombstones) in FIFO order via `POST /rest/v1/rpc/lexilearn_apply` with `{ p_entry, p_expected_version: entry.server_version || 0 }`.
   - On `conflict: false`: update local row with returned `entry` (including new `server_version`), clear queue item, mark `synced`.
   - On `conflict: true`: preserve local edits, store cloud copy as conflict for user resolution (do not silently overwrite).
   - On `duplicate_word` conflict (same `language + normalized_word`, different `id`): surface actionable duplicate resolution instead of failing silently.
2. **Vocabulary Pull**:
   - Fetch `SELECT * FROM public.vocabulary WHERE user_id = <uid> ORDER BY id` (paginated, including `deleted = true` tombstones).
   - Skip rows where `cloud.server_version <= local.server_version`.
   - If `local.sync_status != 'synced'` and `cloud.server_version > local.server_version`, flag conflict.
   - Otherwise merge cloud row into local storage and mark `synced`.
3. **Review Logs & Quiz Results Push/Pull (Append-Only)**:
   - Sync **after** vocabulary push so `vocabulary_id` foreign keys exist in cloud.
   - Push queued events via idempotent `INSERT ... ON CONFLICT (id) DO NOTHING` (or `upsert(..., ignoreDuplicates: true)`).
   - Pull new events where `completed_at > last_pulled_at` / `reviewed_at > last_pulled_at`.
4. **User Settings Sync**:
   - Sync shared cross-device fields (`theme`, `interface_language`, `default_language`, `translation_language`, `daily_goal`, `strict_accents`) via `public.user_settings` with `server_version` or `updated_at`.
   - Keep platform-specific settings (`speech_rate`, `floating`, `cloudUrl`, `cloudKey`, `autoSync`) local-only.

---

## 5. Required Changes Before Enabling Cloud Sync

### Backend (`C:\LexiLearn\supabase`)
- Apply `001_lexilearn_sync_contract.sql` to ensure all 4 tables have matching columns, `server_version`, `deleted` tombstones, `interval_days double precision`, strict RLS, and `lexilearn_apply` RPC.

### Flutter Mobile (`C:\LexiLearn\mobile`) — Future Code Changes
1. Update `SupabaseSyncService.synchronize()` to call `client.rpc('lexilearn_apply', params: {'p_entry': ..., 'p_expected_version': entry.serverVersion})` instead of `client.from('vocabulary').upsert(...)`.
2. Update `AppDatabase.mergeCloudEntries()` to compare `server_version` and surface conflicts (`sync_status = 'conflict'`) rather than relying solely on `updated_at`.
3. Add `sync_queue` support for `review_logs`, `quiz_results`, and `user_settings`.

### Web Dashboard & Browser Extension — Future Code Changes
- **Web Dashboard**: Add push/pull sync for `reviews`, `quizResults`, and shared `user_settings` (currently only `vocabulary` syncs).
- **Browser Extension**: Optionally add `user_settings` sync for shared preferences (`theme`, `target`, `interface`).
