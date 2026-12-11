-- LexiLearn Single Shared Vocabulary Migration (v4)
-- Optional, separate migration for personal single-owner projects where Web,
-- Browser Extension, and Flutter Mobile share one central vocabulary library
-- directly using anonymous Supabase sessions (no device pairing required).
--
-- ============================================================================
-- SECURITY NOTICE — READ BEFORE EXECUTING
-- ============================================================================
-- This migration configures public.vocabulary (and public.lexilearn_apply) so
-- that ANY authenticated session (including any anonymous session created with
-- your project's public sb_publishable_ key) can read and modify the single
-- shared vocabulary collection.
--
-- Implications:
--   - Anyone on the internet who obtains your Supabase URL and public
--     publishable key can read, add, edit, or delete words in this shared
--     vocabulary collection.
--   - Unrelated tables (auth.users, public.user_settings, public.library_members,
--     public.device_pairing_codes, public.review_logs, public.quiz_results)
--     retain their existing Row Level Security policies and are NOT weakened.
--   - Never store sensitive or private personal data in public.vocabulary.
--
-- Prerequisites:
--   1. Run 001_lexilearn_sync_contract.sql (and 002_anonymous_device_pairing.sql
--      if previously installed).
--   2. Authentication -> Providers -> Enable "Anonymous Sign-Ins".
-- ============================================================================

-- 1. Ensure library_id column exists on public.vocabulary.
alter table public.vocabulary
  add column if not exists library_id uuid;

-- 2. Safely unify existing vocabulary rows into the single shared library UUID:
--    00000000-0000-0000-0000-000000000001
--    If duplicate active (language, normalized_word) entries exist across
--    previously separate anonymous libraries, keep the entry with a non-empty
--    translation, highest review_count, and latest updated_at, and soft-delete
--    only the redundant duplicate so no unique index conflict occurs.
with ranked as (
  select
    id,
    row_number() over (
      partition by language, normalized_word
      order by
        (case when btrim(coalesce(translation, '')) <> '' then 1 else 0 end) desc,
        review_count desc,
        updated_at desc,
        id asc
    ) as rn
  from public.vocabulary
  where not deleted
)
update public.vocabulary v
set deleted = true,
    updated_at = pg_catalog.now(),
    server_version = v.server_version + 1
from ranked r
where v.id = r.id
  and r.rn > 1;

update public.vocabulary
set library_id = '00000000-0000-0000-0000-000000000001'::uuid
where library_id is distinct from '00000000-0000-0000-0000-000000000001'::uuid;

-- 3. Ensure unique index enforces one active word per (library_id, language, normalized_word).
drop index if exists public.vocabulary_unique_word;
create unique index if not exists vocabulary_unique_word_lib
  on public.vocabulary (coalesce(library_id, user_id), language, normalized_word)
  where not deleted;

create index if not exists vocabulary_library_idx
  on public.vocabulary (library_id, id);

-- 4. Keep RLS enabled on public.vocabulary, scoped to the single shared library.
--    Direct table writes remain revoked; all writes go through lexilearn_apply.
alter table public.vocabulary enable row level security;

drop policy if exists "Read own vocabulary" on public.vocabulary;
drop policy if exists "Read library vocabulary" on public.vocabulary;
drop policy if exists "Read shared vocabulary" on public.vocabulary;
create policy "Read shared vocabulary"
  on public.vocabulary
  for select
  to authenticated
  using (library_id = '00000000-0000-0000-0000-000000000001'::uuid);

revoke all on public.vocabulary from anon, authenticated;
grant select on public.vocabulary to authenticated;

-- 5. Update public.lexilearn_apply to read/write the single shared library
--    while preserving optimistic concurrency (server_version), duplicate_word
--    detection, timestamps, review stats, and tombstones.
create or replace function public.lexilearn_apply(
  p_entry jsonb,
  p_expected_version bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  shared_lib_id constant uuid := '00000000-0000-0000-0000-000000000001'::uuid;
  entry_id uuid := (p_entry->>'id')::uuid;
  existing public.vocabulary;
  dup_row public.vocabulary;
  incoming public.vocabulary;
  saved public.vocabulary;
  norm_word text;
begin
  if owner_id is null then
    raise exception 'Authentication required';
  end if;

  if entry_id is null or p_expected_version is null or p_expected_version < 0 then
    raise exception 'Invalid id or version';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(entry_id::text, 0)
  );

  select * into existing
  from public.vocabulary
  where id = entry_id;

  if found then
    if coalesce(existing.library_id, shared_lib_id) <> shared_lib_id then
      raise exception 'Access denied';
    end if;
    if existing.server_version <> p_expected_version then
      return pg_catalog.jsonb_build_object(
        'conflict', true,
        'reason', 'version_mismatch',
        'entry', pg_catalog.to_jsonb(existing)
      );
    end if;
  elsif p_expected_version <> 0 then
    raise exception 'Cloud row missing; local version retained';
  end if;

  incoming := pg_catalog.jsonb_populate_record(null::public.vocabulary, p_entry);

  if not coalesce(incoming.deleted, false) then
    norm_word := pg_catalog.lower(
      pg_catalog.regexp_replace(
        pg_catalog.btrim(normalize(incoming.word, NFKC)),
        '\s+',
        ' ',
        'g'
      )
    );
    select * into dup_row
    from public.vocabulary
    where library_id = shared_lib_id
      and language = incoming.language
      and normalized_word = norm_word
      and not deleted
      and id <> entry_id
    limit 1;

    if found then
      return pg_catalog.jsonb_build_object(
        'conflict', true,
        'reason', 'duplicate_word',
        'entry', pg_catalog.to_jsonb(dup_row)
      );
    end if;
  end if;

  insert into public.vocabulary (
    id, user_id, library_id, word, language, translation, translation_language,
    example, notes, source_url, source_title, created_at, updated_at,
    review_count, repetitions, interval_days, ease_factor, next_review_at,
    last_reviewed_at, server_version, deleted
  )
  values (
    entry_id,
    owner_id,
    shared_lib_id,
    incoming.word,
    incoming.language,
    coalesce(incoming.translation, ''),
    incoming.translation_language,
    coalesce(incoming.example, ''),
    coalesce(incoming.notes, ''),
    coalesce(incoming.source_url, ''),
    coalesce(incoming.source_title, ''),
    coalesce(existing.created_at, incoming.created_at, pg_catalog.now()),
    coalesce(incoming.updated_at, pg_catalog.now()),
    coalesce(incoming.review_count, 0),
    coalesce(incoming.repetitions, 0),
    coalesce(incoming.interval_days, 0),
    coalesce(incoming.ease_factor, 2.5),
    coalesce(incoming.next_review_at, pg_catalog.now()),
    incoming.last_reviewed_at,
    p_expected_version + 1,
    coalesce(incoming.deleted, false)
  )
  on conflict (id) do update set
    library_id = shared_lib_id,
    word = excluded.word,
    language = excluded.language,
    translation = excluded.translation,
    translation_language = excluded.translation_language,
    example = excluded.example,
    notes = excluded.notes,
    source_url = excluded.source_url,
    source_title = excluded.source_title,
    updated_at = excluded.updated_at,
    review_count = excluded.review_count,
    repetitions = excluded.repetitions,
    interval_days = excluded.interval_days,
    ease_factor = excluded.ease_factor,
    next_review_at = excluded.next_review_at,
    last_reviewed_at = coalesce(excluded.last_reviewed_at, public.vocabulary.last_reviewed_at),
    server_version = excluded.server_version,
    deleted = excluded.deleted
  returning * into saved;

  return pg_catalog.jsonb_build_object(
    'conflict', false,
    'entry', pg_catalog.to_jsonb(saved)
  );
end;
$$;

revoke all on function public.lexilearn_apply(jsonb, bigint) from public, anon;
grant execute on function public.lexilearn_apply(jsonb, bigint) to authenticated;
