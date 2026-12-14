-- 010: per-person travel map (countries been / want to go), one row per account
create table if not exists public.user_world (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  visited text[] not null default '{}',
  wish text[] not null default '{}',
  hidden text[] not null default '{}',
  updated_at timestamptz not null default now()
);
alter table public.user_world enable row level security;
drop policy if exists "own world read" on public.user_world;
drop policy if exists "own world write" on public.user_world;
drop policy if exists "own world update" on public.user_world;
create policy "own world read" on public.user_world for select using (user_id = auth.uid());
create policy "own world write" on public.user_world for insert with check (user_id = auth.uid());
create policy "own world update" on public.user_world for update using (user_id = auth.uid()) with check (user_id = auth.uid());
