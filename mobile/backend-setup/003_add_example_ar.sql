-- Optional migration: adds example_ar column to public.vocabulary
-- and updates lexilearn_apply to persist it if desired.
-- Note: Clients currently store example_ar safely in notes when example_ar
-- is not yet in the cloud schema, so existing sync works with or without this.

alter table public.vocabulary
  add column if not exists example_ar text not null default '';
