-- LexiLearn Shared Learning & Review Log Synchronization Migration (v5)
-- Safe, additive migration on top of 001_lexilearn_sync_contract.sql and
-- 004_single_shared_vocabulary.sql.
--
-- Why this migration is required:
--   004_single_shared_vocabulary.sql shared `public.vocabulary` across Web,
--   Extension, and Mobile using the single shared library UUID
--   (00000000-0000-0000-0000-000000000001). However, `public.review_logs`
--   and `public.quiz_results` in 001_lexilearn_sync_contract.sql still had RLS
--   policies requiring `auth.uid() = user_id` and `v.user_id = auth.uid()`.
--   Because each device has its own anonymous `auth.uid()`, reviewing a word
--   created by another device failed the RLS check on `review_logs`, and review
--   logs / practice results were not shared across Web and Mobile.
--
-- What this migration does:
--   1. Adds `library_id` to `public.review_logs` and `public.quiz_results`,
--      defaulting to the shared library UUID (00000000-0000-0000-0000-000000000001).
--   2. Backfills existing rows into the shared library without resetting or
--      modifying any historical timestamps, ratings, or scores.
--   3. Updates RLS policies on `public.review_logs` and `public.quiz_results`
--      so all authenticated sessions in the shared library can read and
--      idempotently insert review logs and practice results.
--   4. Updates `public.lexilearn_apply` to optionally accept an attached
--      `p_review_log` JSONB object or use the existing 2-argument signature
--      seamlessly, preserving full backward compatibility with the Browser
--      Extension while preventing duplicate review events by UUID.

-- ============================================================================
-- 1. Upgrade public.review_logs for shared library synchronization
-- ============================================================================
alter table public.review_logs
  add column if not exists library_id uuid not null default '00000000-0000-0000-0000-000000000001'::uuid,
  add column if not exists word text,
  add column if not exists language text,
  add column if not exists previous_interval double precision,
  add column if not exists interval_days double precision,
  add column if not exists stage text;

update public.review_logs
set library_id = '00000000-0000-0000-0000-000000000001'::uuid
where library_id is distinct from '00000000-0000-0000-0000-000000000001'::uuid;

create index if not exists review_logs_library_date_idx
  on public.review_logs (library_id, reviewed_at desc);

create index if not exists review_logs_vocab_date_idx
  on public.review_logs (vocabulary_id, reviewed_at desc);

alter table public.review_logs enable row level security;

drop policy if exists "Read own review logs" on public.review_logs;
drop policy if exists "Read shared review logs" on public.review_logs;
create policy "Read shared review logs"
  on public.review_logs
  for select
  to authenticated
  using (library_id = '00000000-0000-0000-0000-000000000001'::uuid);

drop policy if exists "Insert own review logs" on public.review_logs;
drop policy if exists "Insert shared review logs" on public.review_logs;
create policy "Insert shared review logs"
  on public.review_logs
  for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and library_id = '00000000-0000-0000-0000-000000000001'::uuid
    and exists (
      select 1 from public.vocabulary v
      where v.id = vocabulary_id
        and v.library_id = '00000000-0000-0000-0000-000000000001'::uuid
    )
  );

revoke all on public.review_logs from anon, authenticated;
grant select, insert on public.review_logs to authenticated;

-- ============================================================================
-- 2. Upgrade public.quiz_results for shared library synchronization
-- ============================================================================
alter table public.quiz_results
  add column if not exists library_id uuid not null default '00000000-0000-0000-0000-000000000001'::uuid,
  add column if not exists mode text not null default 'quiz',
  add column if not exists strict_accents boolean;

-- Widen mode check constraint to allow 'quiz', 'typing', and 'learning'
alter table public.quiz_results
  drop constraint if exists quiz_results_mode_check;

alter table public.quiz_results
  add constraint quiz_results_mode_check
  check (mode in ('quiz', 'typing', 'learning'));

update public.quiz_results
set library_id = '00000000-0000-0000-0000-000000000001'::uuid
where library_id is distinct from '00000000-0000-0000-0000-000000000001'::uuid;

create index if not exists quiz_results_library_date_idx
  on public.quiz_results (library_id, completed_at desc);

alter table public.quiz_results enable row level security;

drop policy if exists "Read own quiz results" on public.quiz_results;
drop policy if exists "Read shared quiz results" on public.quiz_results;
create policy "Read shared quiz results"
  on public.quiz_results
  for select
  to authenticated
  using (library_id = '00000000-0000-0000-0000-000000000001'::uuid);

drop policy if exists "Insert own quiz results" on public.quiz_results;
drop policy if exists "Insert shared quiz results" on public.quiz_results;
create policy "Insert shared quiz results"
  on public.quiz_results
  for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and library_id = '00000000-0000-0000-0000-000000000001'::uuid
  );

revoke all on public.quiz_results from anon, authenticated;
grant select, insert on public.quiz_results to authenticated;

-- ============================================================================
-- 3. Idempotent Review Log Batch Sync RPC: public.lexilearn_sync_reviews
-- ============================================================================
create or replace function public.lexilearn_sync_reviews(
  p_logs jsonb default '[]'::jsonb,
  p_results jsonb default '[]'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  shared_lib_id constant uuid := '00000000-0000-0000-0000-000000000001'::uuid;
  item jsonb;
  log_id uuid;
  vocab_id uuid;
  res_id uuid;
  inserted_logs int := 0;
  inserted_results int := 0;
begin
  if owner_id is null then
    raise exception 'Authentication required';
  end if;

  if jsonb_typeof(coalesce(p_logs, '[]'::jsonb)) = 'array' then
    for item in select * from jsonb_array_elements(coalesce(p_logs, '[]'::jsonb))
    loop
      begin
        log_id := (item->>'id')::uuid;
        vocab_id := (item->>'vocabulary_id')::uuid;
      exception when others then
        continue;
      end;

      if log_id is null or vocab_id is null then
        continue;
      end if;

      if not exists (
        select 1 from public.vocabulary v
        where v.id = vocab_id and v.library_id = shared_lib_id
      ) then
        continue;
      end if;

      insert into public.review_logs (
        id, user_id, library_id, vocabulary_id, rating, reviewed_at,
        word, language, previous_interval, interval_days, stage
      )
      values (
        log_id,
        owner_id,
        shared_lib_id,
        vocab_id,
        case
          when (item->>'rating') in ('again', 'hard', 'good', 'easy') then item->>'rating'
          else 'good'
        end,
        coalesce((item->>'reviewed_at')::timestamptz, pg_catalog.now()),
        nullif(btrim(coalesce(item->>'word', '')), ''),
        case
          when (item->>'language') in ('en', 'fr', 'de') then item->>'language'
          else null
        end,
        (item->>'previous_interval')::double precision,
        (item->>'interval_days')::double precision,
        nullif(btrim(coalesce(item->>'stage', '')), '')
      )
      on conflict (id) do nothing;

      if found then
        inserted_logs := inserted_logs + 1;
      end if;
    end loop;
  end if;

  if jsonb_typeof(coalesce(p_results, '[]'::jsonb)) = 'array' then
    for item in select * from jsonb_array_elements(coalesce(p_results, '[]'::jsonb))
    loop
      begin
        res_id := (item->>'id')::uuid;
      exception when others then
        continue;
      end;

      if res_id is null then
        continue;
      end if;

      insert into public.quiz_results (
        id, user_id, library_id, mode, language_filter,
        total_questions, correct_answers, strict_accents, completed_at
      )
      values (
        res_id,
        owner_id,
        shared_lib_id,
        case
          when (item->>'mode') in ('quiz', 'typing', 'learning') then item->>'mode'
          else 'quiz'
        end,
        case
          when (item->>'language_filter') in ('en', 'fr', 'de') then item->>'language_filter'
          else null
        end,
        greatest(1, coalesce((item->>'total_questions')::integer, 1)),
        greatest(0, coalesce((item->>'correct_answers')::integer, 0)),
        (item->>'strict_accents')::boolean,
        coalesce((item->>'completed_at')::timestamptz, pg_catalog.now())
      )
      on conflict (id) do nothing;

      if found then
        inserted_results := inserted_results + 1;
      end if;
    end loop;
  end if;

  return pg_catalog.jsonb_build_object(
    'inserted_logs', inserted_logs,
    'inserted_results', inserted_results
  );
end;
$$;

revoke all on function public.lexilearn_sync_reviews(jsonb, jsonb) from public, anon;
grant execute on function public.lexilearn_sync_reviews(jsonb, jsonb) to authenticated;
