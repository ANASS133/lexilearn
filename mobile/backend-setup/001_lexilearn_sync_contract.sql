-- LexiLearn Unified Supabase Schema & Sync Contract (v1)
-- Safe, additive migration script for:
--   - public.vocabulary
--   - public.review_logs
--   - public.quiz_results
--   - public.user_settings
--
-- Review carefully before executing in the Supabase SQL Editor.
-- Preserves existing UUIDs, timestamps, review history, and offline records.

-- ============================================================================
-- 1. public.vocabulary
-- ============================================================================
create table if not exists public.vocabulary (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  word text not null check (char_length(trim(word)) between 1 and 200),
  normalized_word text generated always as (
    lower(regexp_replace(trim(normalize(word, NFKC)), '\s+', ' ', 'g'))
  ) stored,
  language text not null check (language in ('en', 'fr', 'de')),
  translation text not null default '',
  translation_language text not null check (translation_language in ('en', 'fr', 'de', 'ar')),
  example text not null default '',
  notes text not null default '',
  source_url text not null default '',
  source_title text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  review_count integer not null default 0 check (review_count >= 0),
  repetitions integer not null default 0 check (repetitions >= 0),
  interval_days double precision not null default 0 check (interval_days >= 0),
  ease_factor double precision not null default 2.5 check (ease_factor >= 1.3),
  next_review_at timestamptz not null default now(),
  last_reviewed_at timestamptz,
  server_version bigint not null default 1 check (server_version >= 1),
  deleted boolean not null default false
);

-- Additive column safety if table was created without all v1 columns:
alter table public.vocabulary
  add column if not exists last_reviewed_at timestamptz,
  add column if not exists server_version bigint not null default 1,
  add column if not exists deleted boolean not null default false;

do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'vocabulary'
      and column_name = 'normalized_word'
  ) then
    alter table public.vocabulary
      add column normalized_word text generated always as (
        lower(regexp_replace(trim(normalize(word, NFKC)), '\s+', ' ', 'g'))
      ) stored;
  end if;
end $$;

create unique index if not exists vocabulary_unique_word
  on public.vocabulary (user_id, language, normalized_word)
  where not deleted;

create index if not exists vocabulary_owner_idx
  on public.vocabulary (user_id, id);

create index if not exists vocabulary_due_idx
  on public.vocabulary (user_id, deleted, next_review_at);

alter table public.vocabulary enable row level security;

drop policy if exists "Read own vocabulary" on public.vocabulary;
create policy "Read own vocabulary"
  on public.vocabulary
  for select
  to authenticated
  using (auth.uid() = user_id);

-- All writes to public.vocabulary go through the version-checked RPC below.
revoke all on public.vocabulary from anon, authenticated;
grant select on public.vocabulary to authenticated;

-- ============================================================================
-- 2. Version-Checked Transactional Upsert/Delete RPC: public.lexilearn_apply
-- ============================================================================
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

  -- Serialize concurrent writes for the same UUID.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(entry_id::text, 0)
  );

  select * into existing
  from public.vocabulary
  where id = entry_id;

  if found then
    if existing.user_id <> owner_id then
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

  -- Check duplicate active word with a different UUID before inserting/restoring.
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
    where user_id = owner_id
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
    id, user_id, word, language, translation, translation_language,
    example, notes, source_url, source_title, created_at, updated_at,
    review_count, repetitions, interval_days, ease_factor, next_review_at,
    last_reviewed_at, server_version, deleted
  )
  values (
    entry_id,
    owner_id,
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

-- ============================================================================
-- 3. public.review_logs (Append-only, idempotent by UUID)
-- ============================================================================
create table if not exists public.review_logs (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  vocabulary_id uuid not null references public.vocabulary(id) on delete cascade,
  rating text not null check (rating in ('again', 'hard', 'good', 'easy')),
  reviewed_at timestamptz not null,
  word text,
  language text check (language is null or language in ('en', 'fr', 'de')),
  previous_interval double precision,
  interval_days double precision
);

alter table public.review_logs
  add column if not exists word text,
  add column if not exists language text,
  add column if not exists previous_interval double precision,
  add column if not exists interval_days double precision;

create index if not exists review_logs_user_date_idx
  on public.review_logs (user_id, reviewed_at desc);

alter table public.review_logs enable row level security;

drop policy if exists "Read own review logs" on public.review_logs;
create policy "Read own review logs"
  on public.review_logs
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Insert own review logs" on public.review_logs;
create policy "Insert own review logs"
  on public.review_logs
  for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and exists (
      select 1 from public.vocabulary v
      where v.id = vocabulary_id and v.user_id = auth.uid()
    )
  );

revoke all on public.review_logs from anon, authenticated;
grant select, insert on public.review_logs to authenticated;

-- ============================================================================
-- 4. public.quiz_results (Append-only, idempotent by UUID)
-- ============================================================================
create table if not exists public.quiz_results (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  mode text not null default 'quiz' check (mode in ('quiz', 'typing')),
  language_filter text check (language_filter is null or language_filter in ('en', 'fr', 'de')),
  total_questions integer not null check (total_questions > 0),
  correct_answers integer not null check (correct_answers >= 0 and correct_answers <= total_questions),
  strict_accents boolean,
  completed_at timestamptz not null
);

alter table public.quiz_results
  add column if not exists mode text not null default 'quiz',
  add column if not exists strict_accents boolean;

create index if not exists quiz_results_user_date_idx
  on public.quiz_results (user_id, completed_at desc);

alter table public.quiz_results enable row level security;

drop policy if exists "Read own quiz results" on public.quiz_results;
create policy "Read own quiz results"
  on public.quiz_results
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Insert own quiz results" on public.quiz_results;
create policy "Insert own quiz results"
  on public.quiz_results
  for insert
  to authenticated
  with check (auth.uid() = user_id);

revoke all on public.quiz_results from anon, authenticated;
grant select, insert on public.quiz_results to authenticated;

-- ============================================================================
-- 5. public.user_settings (One row per authenticated user)
-- ============================================================================
create table if not exists public.user_settings (
  user_id uuid primary key references auth.users(id) on delete cascade default auth.uid(),
  theme text not null default 'dark' check (theme in ('dark', 'light', 'system')),
  interface_language text not null default 'en' check (interface_language in ('en', 'fr', 'de')),
  default_language text not null default 'en' check (default_language in ('en', 'fr', 'de')),
  translation_language text not null default 'fr' check (translation_language in ('en', 'fr', 'de', 'ar')),
  daily_goal integer not null default 20 check (daily_goal between 1 and 1000),
  strict_accents boolean not null default true,
  preferences jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.user_settings
  add column if not exists strict_accents boolean not null default true,
  add column if not exists preferences jsonb not null default '{}'::jsonb,
  add column if not exists updated_at timestamptz not null default now();

alter table public.user_settings enable row level security;

drop policy if exists "Read own settings" on public.user_settings;
create policy "Read own settings"
  on public.user_settings
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Insert own settings" on public.user_settings;
create policy "Insert own settings"
  on public.user_settings
  for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Update own settings" on public.user_settings;
create policy "Update own settings"
  on public.user_settings
  for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

revoke all on public.user_settings from anon, authenticated;
grant select, insert, update on public.user_settings to authenticated;
