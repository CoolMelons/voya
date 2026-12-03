-- 002: link travellers to accounts, store destination country code
alter table public.trips add column if not exists member_users jsonb not null default '{}';
alter table public.trips add column if not exists cc text;

-- joining with an invite code also adds the joiner's name to the travellers.
-- If the owner already added someone by that name, the account is linked to it instead of duplicating.
drop function if exists public.join_trip(text);
create or replace function public.join_trip(code text, nm text default null) returns text
language plpgsql security definer set search_path = public as $$
declare t text; n text := nullif(btrim(coalesce(nm,'')),'');
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select id into t from trips where invite_code = code;
  if t is null then raise exception 'invalid code'; end if;
  insert into trip_users(trip_id, user_id, role) values (t, auth.uid(), 'editor') on conflict do nothing;
  if n is not null then
    update trips set
      members = case when n = any(members) then members else array_append(members, n) end,
      member_users = member_users || jsonb_build_object(n, auth.uid()::text)
    where id = t;
  end if;
  return t;
end $$;
