-- VOYA schema — run once in Supabase SQL Editor.
-- Model: a trip is shared by "trip_users" (signed-in accounts with access).
-- Travellers in trips.members are just names used for splitting costs; they need no account.

create extension if not exists pgcrypto with schema extensions;

-- ── profiles (per account settings) ─────────────────────────
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  display_name text,
  lang text default 'ko',
  my_curs text[] default '{}',
  updated_at timestamptz default now()
);

-- ── trips ───────────────────────────────────────────────────
create table if not exists public.trips (
  id text primary key,
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null default '',
  city_id text, city text, country text,
  start_date date not null, end_date date not null,
  members text[] not null default '{}',
  budget numeric default 0, fee numeric default 0,
  rates jsonb default '{}', rates_date text,
  photo jsonb, cover text,
  settled jsonb default '{}',
  curs text[] default '{}',
  invite_code text unique default encode(extensions.gen_random_bytes(6),'hex'),
  created_at timestamptz default now(), updated_at timestamptz default now()
);

create table if not exists public.trip_users (
  trip_id text references public.trips on delete cascade,
  user_id uuid references auth.users on delete cascade,
  role text not null default 'editor' check (role in ('owner','editor')),
  joined_at timestamptz default now(),
  primary key (trip_id, user_id)
);

-- ── trip items ──────────────────────────────────────────────
create table if not exists public.flights (
  id text primary key, trip_id text not null references public.trips on delete cascade,
  no text, date date, "from" text, "to" text, dep text, arr text, dep_t text, arr_t text, pnr text,
  updated_at timestamptz default now()
);
create table if not exists public.stays (
  id text primary key, trip_id text not null references public.trips on delete cascade,
  name text, addr text, check_in date, check_out date, in_t text, out_t text, lat double precision, lng double precision,
  updated_at timestamptz default now()
);
create table if not exists public.places (
  id text primary key, trip_id text not null references public.trips on delete cascade,
  day date, name text, kind text, lat double precision, lng double precision, ord int, time text, memo text,
  updated_at timestamptz default now()
);
create table if not exists public.expenses (
  id text primary key, trip_id text not null references public.trips on delete cascade,
  date date, cat text, title text, amt numeric, cur text, rate numeric,
  payer text, split text[], amounts jsonb, pay text,
  created_by uuid default auth.uid(),
  updated_at timestamptz default now()
);
create index if not exists flights_trip on public.flights(trip_id);
create index if not exists stays_trip on public.stays(trip_id);
create index if not exists places_trip on public.places(trip_id);
create index if not exists expenses_trip on public.expenses(trip_id);

-- ── access helpers ──────────────────────────────────────────
create or replace function public.is_trip_user(t text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from trip_users where trip_id = t and user_id = auth.uid())
$$;

-- owner row is added automatically
create or replace function public.trips_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into trip_users(trip_id, user_id, role) values (new.id, new.owner, 'owner') on conflict do nothing;
  return new;
end $$;
drop trigger if exists trips_owner on public.trips;
create trigger trips_owner after insert on public.trips for each row execute function public.trips_after_insert();

-- join a trip with its invite code
create or replace function public.join_trip(code text) returns text
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select id into t from trips where invite_code = code;
  if t is null then raise exception 'invalid code'; end if;
  insert into trip_users(trip_id, user_id, role) values (t, auth.uid(), 'editor') on conflict do nothing;
  return t;
end $$;

-- new invite code (owner only)
create or replace function public.rotate_invite(t text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := encode(extensions.gen_random_bytes(6),'hex');
begin
  if not exists(select 1 from trip_users where trip_id=t and user_id=auth.uid() and role='owner') then raise exception 'owner only'; end if;
  update trips set invite_code = c where id = t;
  return c;
end $$;

-- ── row level security ─────────────────────────────────────
alter table public.profiles   enable row level security;
alter table public.trips      enable row level security;
alter table public.trip_users enable row level security;
alter table public.flights    enable row level security;
alter table public.stays      enable row level security;
alter table public.places     enable row level security;
alter table public.expenses   enable row level security;

drop policy if exists p_self on public.profiles;
create policy p_self on public.profiles for all using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists t_read on public.trips;
create policy t_read on public.trips for select using (owner = auth.uid() or public.is_trip_user(id));
drop policy if exists t_insert on public.trips;
create policy t_insert on public.trips for insert with check (owner = auth.uid());
drop policy if exists t_update on public.trips;
create policy t_update on public.trips for update using (public.is_trip_user(id)) with check (public.is_trip_user(id));
drop policy if exists t_delete on public.trips;
create policy t_delete on public.trips for delete using (owner = auth.uid());

drop policy if exists tu_read on public.trip_users;
create policy tu_read on public.trip_users for select using (public.is_trip_user(trip_id));
drop policy if exists tu_leave on public.trip_users;
create policy tu_leave on public.trip_users for delete using (user_id = auth.uid() and role <> 'owner');

do $$ declare tb text; begin
  foreach tb in array array['flights','stays','places','expenses'] loop
    execute format('drop policy if exists i_all on public.%I', tb);
    execute format('create policy i_all on public.%I for all using (public.is_trip_user(trip_id)) with check (public.is_trip_user(trip_id))', tb);
  end loop;
end $$;

-- ── realtime ───────────────────────────────────────────────
do $$ declare tb text; begin
  foreach tb in array array['trips','trip_users','flights','stays','places','expenses'] loop
    begin execute format('alter publication supabase_realtime add table public.%I', tb);
    exception when duplicate_object then null; end;
  end loop;
end $$;
