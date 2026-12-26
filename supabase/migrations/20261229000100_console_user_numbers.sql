-- Product Admin Console, part 2: the User ID (standard 8.1 §7.3). Card TC-P24M12-03.
-- Every new person gets an 8-digit number, drawn by the database, that nobody can choose or change.
-- When a person's row is ever hard-deleted the number is kept in retired_user_numbers for good.
-- People who are already here get theirs in 20261229000900, which waits for a proven backup.
-- Changes no existing row.

create table public.retired_user_numbers (
  user_number text primary key,
  retired_at  timestamptz not null default now()
);
comment on table public.retired_user_numbers is
  'User IDs of people whose row was hard-deleted. Never issued again (standard 8.1 §7.3).';
alter table public.retired_user_numbers enable row level security;
revoke all on public.retired_user_numbers from public, anon, authenticated, service_role;
create trigger retired_user_numbers_refuse_change before update or delete on public.retired_user_numbers
  for each row execute function app.tg_refuse_change();
create trigger retired_user_numbers_refuse_truncate before truncate on public.retired_user_numbers
  for each statement execute function app.tg_refuse_change();

alter table public.staff_profiles add column user_number text
  constraint staff_profiles_user_number_check check (user_number ~ '^[1-9][0-9]{7}$');
alter table public.staff_profiles add constraint staff_profiles_user_number_key unique (user_number);
comment on column public.staff_profiles.user_number is
  'The User ID (standard 8.1 §7.3): 8 digits, unique across the whole product, never changed, never reused. For support.';

create function app.draw_user_number() returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_bytes bytea;
  v_num   bigint;
  v_id    text;
begin
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_num := 0;
    for i in 0..6 loop v_num := v_num * 256 + get_byte(v_bytes, i); end loop;
    v_id := (10000000 + v_num % 90000000)::text;
    continue when app.number_is_fancy(v_id);
    continue when exists (select 1 from public.staff_profiles sp where sp.user_number = v_id);
    continue when exists (select 1 from public.retired_user_numbers r where r.user_number = v_id);
    exit;
  end loop;
  return v_id;
end;
$$;

create function app.tg_staff_user_number() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.user_number is not null then
      insert into public.retired_user_numbers (user_number) values (old.user_number) on conflict do nothing;
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    -- Whatever the caller sent is ignored.
    new.user_number := app.draw_user_number();
  elsif old.user_number is not null and new.user_number is distinct from old.user_number then
    raise exception 'A User ID can never change.' using errcode = '42501';
  elsif old.user_number is null and new.user_number is not null then
    -- The one time a person who was here before User IDs gets one: also drawn, never chosen.
    new.user_number := app.draw_user_number();
  end if;
  return new;
end;
$$;
create trigger staff_profiles_user_number before insert or delete or update of user_number on public.staff_profiles
  for each row execute function app.tg_staff_user_number();

revoke execute on function app.draw_user_number(), app.tg_staff_user_number()
  from public, anon, authenticated, service_role;
