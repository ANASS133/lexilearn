-- LexiLearn Anonymous Auth & Cross-Device Pairing Migration (v2)
-- Safe, additive migration on top of 001_lexilearn_sync_contract.sql.
--
-- Prerequisites in Supabase Dashboard:
--   1. Run 001_lexilearn_sync_contract.sql first (if not already executed).
--   2. Authentication -> Providers -> Enable "Anonymous Sign-Ins".
--
-- Security model:
--   - Every anonymous device gets its own auth.uid() via signInAnonymously().
--   - Devices share vocabulary through a private library_id in public.library_members.
--   - Row Level Security remains strictly enabled on all tables.
--   - Pairing codes are 8-character single-use tokens, stored as SHA-256 hashes,
--     and expire after 10 minutes.

create extension if not exists pgcrypto with schema extensions;

-- ============================================================================
-- 1. Library Membership (Maps each anonymous/authenticated user -> library_id)
-- ============================================================================
create table if not exists public.library_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  library_id uuid not null,
  joined_at timestamptz not null default now()
);

alter table public.library_members enable row level security;
revoke all on public.library_members from anon, authenticated;

create or replace function public.lexilearn_current_library_id()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  lib_id uuid;
begin
  if uid is null then
    return null;
  end if;

  select lm.library_id into lib_id
  from public.library_members lm
  where lm.user_id = uid;

  if not found then
    lib_id := extensions.gen_random_uuid();
    insert into public.library_members (user_id, library_id)
    values (uid, lib_id)
    on conflict (user_id) do nothing;

    select lm.library_id into lib_id
    from public.library_members lm
    where lm.user_id = uid;
  end if;

  return lib_id;
end;
$$;

revoke all on function public.lexilearn_current_library_id() from public, anon;
grant execute on function public.lexilearn_current_library_id() to authenticated;

-- Read-only lookup safe inside PostgREST READ ONLY transactions (GET /rest/v1/vocabulary).
create or replace function public.lexilearn_read_library_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select lm.library_id
  from public.library_members lm
  where lm.user_id = auth.uid()
  limit 1;
$$;

revoke all on function public.lexilearn_read_library_id() from public, anon;
grant execute on function public.lexilearn_read_library_id() to authenticated;

-- ============================================================================
-- 2. Add library_id to vocabulary & update RLS + unique index
-- ============================================================================
alter table public.vocabulary
  add column if not exists library_id uuid;

-- Backfill existing rows so each existing user_id keeps its own library_id.
insert into public.library_members (user_id, library_id)
select distinct v.user_id, v.user_id
from public.vocabulary v
where v.user_id is not null
on conflict (user_id) do nothing;

update public.vocabulary v
set library_id = lm.library_id
from public.library_members lm
where v.library_id is null
  and v.user_id = lm.user_id;

drop index if exists public.vocabulary_unique_word;
create unique index if not exists vocabulary_unique_word_lib
  on public.vocabulary (coalesce(library_id, user_id), language, normalized_word)
  where not deleted;

create index if not exists vocabulary_library_idx
  on public.vocabulary (library_id, id);

drop policy if exists "Read own vocabulary" on public.vocabulary;
drop policy if exists "Read library vocabulary" on public.vocabulary;
create policy "Read library vocabulary"
  on public.vocabulary
  for select
  to authenticated
  using (
    library_id = public.lexilearn_read_library_id()
    or (library_id is null and auth.uid() = user_id)
  );

-- ============================================================================
-- 3. Update lexilearn_apply to scope ownership by library_id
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
  lib_id uuid;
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

  lib_id := public.lexilearn_current_library_id();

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
    if coalesce(existing.library_id, existing.user_id) <> lib_id
       and existing.user_id <> owner_id then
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
    where coalesce(library_id, user_id) = lib_id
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
    lib_id,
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
    library_id = lib_id,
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
-- 4. Expiring, Single-Use Device Pairing Codes
-- ============================================================================
create table if not exists public.device_pairing_codes (
  code_hash text primary key,
  library_id uuid not null,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz,
  used_by uuid references auth.users(id) on delete set null
);

alter table public.device_pairing_codes enable row level security;
revoke all on public.device_pairing_codes from anon, authenticated;

create or replace function public.lexilearn_create_pairing_code()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  lib_id uuid;
  alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  raw_code text := '';
  hashed text;
  exp timestamptz := pg_catalog.now() + interval '10 minutes';
  i int;
  bytes bytea;
begin
  if uid is null then
    raise exception 'Authentication required';
  end if;

  lib_id := public.lexilearn_current_library_id();
  bytes := extensions.gen_random_bytes(8);

  for i in 0..7 loop
    raw_code := raw_code || pg_catalog.substr(alphabet, (pg_catalog.get_byte(bytes, i) % 32) + 1, 1);
  end loop;

  hashed := pg_catalog.encode(extensions.digest(raw_code, 'sha256'), 'hex');

  insert into public.device_pairing_codes (code_hash, library_id, created_by, expires_at)
  values (hashed, lib_id, uid, exp);

  return pg_catalog.jsonb_build_object(
    'code', pg_catalog.substr(raw_code, 1, 4) || '-' || pg_catalog.substr(raw_code, 5, 4),
    'expires_at', exp
  );
end;
$$;

revoke all on function public.lexilearn_create_pairing_code() from public, anon;
grant execute on function public.lexilearn_create_pairing_code() to authenticated;

create or replace function public.lexilearn_redeem_pairing_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  cleaned text := pg_catalog.upper(pg_catalog.regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  hashed text;
  pairing public.device_pairing_codes;
  old_lib_id uuid;
begin
  if uid is null then
    raise exception 'Authentication required';
  end if;
  if pg_catalog.char_length(cleaned) <> 8 then
    raise exception 'Enter a valid 8-character pairing code.';
  end if;

  hashed := pg_catalog.encode(extensions.digest(cleaned, 'sha256'), 'hex');

  select * into pairing
  from public.device_pairing_codes
  where code_hash = hashed
  for update;

  if not found then
    raise exception 'Invalid pairing code.';
  end if;
  if pairing.used_at is not null then
    raise exception 'This pairing code has already been used.';
  end if;
  if pairing.expires_at < pg_catalog.now() then
    raise exception 'This pairing code has expired. Generate a new one.';
  end if;

  old_lib_id := public.lexilearn_current_library_id();

  update public.device_pairing_codes
  set used_at = pg_catalog.now(),
      used_by = uid
  where code_hash = hashed;

  update public.library_members
  set library_id = pairing.library_id,
      joined_at = pg_catalog.now()
  where user_id = uid;

  -- Move non-conflicting words from this device's old anonymous library into the paired library.
  if old_lib_id is not null and old_lib_id <> pairing.library_id then
    update public.vocabulary v
    set library_id = pairing.library_id,
        server_version = v.server_version + 1
    where v.library_id = old_lib_id
      and not exists (
        select 1 from public.vocabulary target
        where target.library_id = pairing.library_id
          and target.language = v.language
          and target.normalized_word = v.normalized_word
          and not target.deleted
      );
  end if;

  return pg_catalog.jsonb_build_object('library_id', pairing.library_id);
end;
$$;

revoke all on function public.lexilearn_redeem_pairing_code(text) from public, anon;
grant execute on function public.lexilearn_redeem_pairing_code(text) to authenticated;
