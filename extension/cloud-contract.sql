-- OPTIONAL: run in YOUR Supabase SQL editor after review. Not needed for local mode.
-- This is a new extension v1 contract, not a migration for an existing mobile schema.
create table public.vocabulary (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  word text not null check (char_length(trim(word)) between 1 and 200),
  normalized_word text generated always as (lower(regexp_replace(trim(normalize(word, NFKC)), '\s+', ' ', 'g'))) stored,
  language text not null check (language in ('en','fr','de')),
  translation text not null default '',
  translation_language text not null check (translation_language in ('en','fr','de','ar')),
  example text not null default '',
  notes text not null default '',
  source_url text not null default '',
  source_title text not null default '',
  created_at timestamptz not null,
  updated_at timestamptz not null,
  review_count integer not null default 0 check (review_count >= 0),
  repetitions integer not null default 0 check (repetitions >= 0),
  interval_days double precision not null default 0 check (interval_days >= 0),
  ease_factor double precision not null default 2.5 check (ease_factor >= 1.3),
  next_review_at timestamptz not null,
  server_version bigint not null default 1,
  deleted boolean not null default false
);
create unique index vocabulary_unique_word on public.vocabulary(user_id, language, normalized_word) where not deleted;
create index vocabulary_owner on public.vocabulary(user_id, id);
alter table public.vocabulary enable row level security;
create policy "Read own vocabulary" on public.vocabulary for select to authenticated using (auth.uid() = user_id);
-- Writes go only through the authenticated, version-checked RPC below.
revoke all on public.vocabulary from anon, authenticated;
grant select on public.vocabulary to authenticated;

create or replace function public.lexilearn_apply(p_entry jsonb, p_expected_version bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid := auth.uid();
  entry_id uuid := (p_entry->>'id')::uuid;
  existing public.vocabulary;
  incoming public.vocabulary;
  saved public.vocabulary;
begin
  if owner_id is null then raise exception 'Authentication required'; end if;
  if entry_id is null or p_expected_version is null or p_expected_version < 0 then raise exception 'Invalid id or version'; end if;
  -- Serializes the first insert as well as updates to the same UUID.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(entry_id::text, 0));
  select * into existing from public.vocabulary where id = entry_id;
  if found then
    if existing.user_id <> owner_id then raise exception 'Access denied'; end if;
    if existing.server_version <> p_expected_version then
      return pg_catalog.jsonb_build_object('conflict', true, 'entry', pg_catalog.to_jsonb(existing));
    end if;
  elsif p_expected_version <> 0 then
    raise exception 'Cloud row missing; local version retained';
  end if;
  incoming := pg_catalog.jsonb_populate_record(null::public.vocabulary, p_entry);
  insert into public.vocabulary(id,user_id,word,language,translation,translation_language,example,notes,source_url,source_title,created_at,updated_at,review_count,repetitions,interval_days,ease_factor,next_review_at,server_version,deleted)
  values(entry_id,owner_id,incoming.word,incoming.language,coalesce(incoming.translation,''),incoming.translation_language,coalesce(incoming.example,''),coalesce(incoming.notes,''),coalesce(incoming.source_url,''),coalesce(incoming.source_title,''),coalesce(existing.created_at,incoming.created_at),incoming.updated_at,incoming.review_count,incoming.repetitions,incoming.interval_days,incoming.ease_factor,incoming.next_review_at,p_expected_version+1,coalesce(incoming.deleted,false))
  on conflict (id) do update set
    word=excluded.word, language=excluded.language, translation=excluded.translation,
    translation_language=excluded.translation_language, example=excluded.example, notes=excluded.notes,
    source_url=excluded.source_url, source_title=excluded.source_title, updated_at=excluded.updated_at,
    review_count=excluded.review_count, repetitions=excluded.repetitions, interval_days=excluded.interval_days,
    ease_factor=excluded.ease_factor, next_review_at=excluded.next_review_at,
    server_version=excluded.server_version, deleted=excluded.deleted
  returning * into saved;
  return pg_catalog.jsonb_build_object('conflict', false, 'entry', pg_catalog.to_jsonb(saved));
end;
$$;
revoke all on function public.lexilearn_apply(jsonb,bigint) from public, anon;
grant execute on function public.lexilearn_apply(jsonb,bigint) to authenticated;
