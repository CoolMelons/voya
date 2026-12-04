-- Long AI requests (web search) run in the background; the app polls this table for the result.
create table if not exists public.ai_jobs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'running',   -- running | done | error
  result jsonb,
  error text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
alter table public.ai_jobs enable row level security;
drop policy if exists ai_jobs_read on public.ai_jobs;
create policy ai_jobs_read on public.ai_jobs for select to authenticated using (user_id = auth.uid());
create index if not exists ai_jobs_user on public.ai_jobs(user_id, created_at desc);
-- keep the table small
delete from public.ai_jobs where created_at < now() - interval '2 days';
