-- place names/notes in both languages: {ko:{name,memo},en:{name,memo}}
alter table public.places add column if not exists i18n jsonb;
