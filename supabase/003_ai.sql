-- VOYA family AI: who may use the server-side Claude key, and how much per day.
create table if not exists public.ai_allow (
  email text primary key,
  daily_limit int not null default 40,
  note text,
  created_at timestamptz not null default now()
);
create table if not exists public.ai_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null default (now() at time zone 'Asia/Seoul')::date,
  n int not null default 0,
  in_tok bigint not null default 0,
  out_tok bigint not null default 0,
  primary key (user_id, day)
);
alter table public.ai_allow enable row level security;
alter table public.ai_usage enable row level security;
-- no policies: only the edge function (service role) reads or writes these.

-- Atomically count one request; returns the new count, or null when the limit is reached.
create or replace function public.ai_bump(uid uuid, lim int)
returns int language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Seoul')::date; c int;
begin
  insert into ai_usage(user_id, day, n) values (uid, d, 0) on conflict do nothing;
  update ai_usage set n = n + 1 where user_id = uid and day = d and n < lim returning n into c;
  return c;
end $$;
create or replace function public.ai_tokens(uid uuid, i bigint, o bigint)
returns void language sql security definer set search_path = public as $$
  update ai_usage set in_tok = in_tok + i, out_tok = out_tok + o
  where user_id = uid and day = (now() at time zone 'Asia/Seoul')::date;
$$;
revoke all on function public.ai_bump(uuid,int) from public, anon, authenticated;
revoke all on function public.ai_tokens(uuid,bigint,bigint) from public, anon, authenticated;

-- Rupert's account (edit / add family emails in the table editor)
insert into public.ai_allow(email, daily_limit, note)
select email, 200, 'owner' from auth.users order by created_at limit 1
on conflict do nothing;
