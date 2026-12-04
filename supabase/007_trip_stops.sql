alter table public.trips add column if not exists stops jsonb default '[]';
