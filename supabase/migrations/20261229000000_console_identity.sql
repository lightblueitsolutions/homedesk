-- Product Admin Console, part 1 (standard 8.1 §24.2, §2.1). Cards TC-P24M12-01, TC-P24M12-02.
--  1. product_identity: this product's own 15-character ID. Made once, here, inside the database, so
--     it never appears in this file, a log or a message. Nobody can change, delete or add another.
--     No app role can read the table: the console's own functions compare it and show it.
--  2. retired_org_ids: an Organisation ID whose company row is ever hard-deleted is kept here for
--     good and never issued again.
-- Changes no existing row.

-- The §2.1 rule for any issued number: 4 or more equal digits, a run of 4 or more up or down, mirrored.
create function app.number_is_fancy(p_number text) returns boolean
language plpgsql immutable
set search_path = ''
as $$
declare
  d  int[];
  up int := 1;
  dn int := 1;
begin
  if p_number is null or p_number !~ '^[0-9]{4,20}$' then return true; end if;
  if p_number ~ '([0-9])\1{3}' or p_number = reverse(p_number) then return true; end if;
  d := array(select substr(p_number, n, 1)::int from generate_series(1, char_length(p_number)) n);
  for i in 2..cardinality(d) loop
    up := case when d[i] = d[i - 1] + 1 then up + 1 else 1 end;
    dn := case when d[i] = d[i - 1] - 1 then dn + 1 else 1 end;
    if up >= 4 or dn >= 4 then return true; end if;
  end loop;
  return false;
end;
$$;

-- ---------------------------------------------------------------------------
-- 1. The Product ID
-- ---------------------------------------------------------------------------
create table public.product_identity (
  product_id text primary key
    constraint product_identity_format check (product_id ~ '^[A-Za-z0-9]{15}$'
      and product_id ~ '[A-Z]' and product_id ~ '[a-z]' and product_id ~ '[0-9]'),
  created_at timestamptz not null default now(),
  is_only    boolean not null default true unique check (is_only)
);
comment on table public.product_identity is
  'The one Product ID (standard 8.1 §24.2). Internal to Light Blue IT Solutions: never shown to a company, never in a log, an error, code or chat. Read it here, in the Table Editor.';
alter table public.product_identity enable row level security;
revoke all on public.product_identity from public, anon, authenticated, service_role;

-- Every rule of §24.2. No four letters in a row at all, so no word or name can appear, and no
-- alphabet run either. The look-alikes 0 O o 1 l I are left out.
create function app.product_id_is_valid(p_id text) returns boolean
language plpgsql immutable
set search_path = ''
as $$
declare
  up int := 1;
  dn int := 1;
  a  int;
  b  int;
begin
  if p_id is null or p_id !~ '^[2-9A-HJ-NP-Zabcdefghijkmnpqrstuvwxyz]{15}$'
     or p_id !~ '[A-Z]' or p_id !~ '[a-z]' or p_id !~ '[0-9]'
     or p_id ~ '(.)\1\1' or p_id ~ '[A-Za-z]{4}' then
    return false;
  end if;
  for i in 2..15 loop
    a := ascii(substr(p_id, i - 1, 1));
    b := ascii(substr(p_id, i, 1));
    up := case when b = a + 1 then up + 1 else 1 end;
    dn := case when b = a - 1 then dn + 1 else 1 end;
    if up >= 4 or dn >= 4 then return false; end if;
  end loop;
  return true;
end;
$$;

-- Draws characters with the database's secure generator. 224 = 4 x 56: larger bytes are drawn again,
-- so every character is equally likely.
create function app.draw_product_id() returns text
language plpgsql volatile
set search_path = ''
as $$
declare
  c_set constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz';
  v_id  text;
  v_b   int;
begin
  loop
    v_id := '';
    while char_length(v_id) < 15 loop
      v_b := get_byte(extensions.gen_random_bytes(1), 0);
      if v_b < 224 then v_id := v_id || substr(c_set, 1 + v_b % 56, 1); end if;
    end loop;
    exit when app.product_id_is_valid(v_id);
  end loop;
  return v_id;
end;
$$;

insert into public.product_identity (product_id) select app.draw_product_id();
drop function app.draw_product_id();

create trigger product_identity_refuse_change before update or delete on public.product_identity
  for each row execute function app.tg_refuse_change();
create trigger product_identity_refuse_truncate before truncate on public.product_identity
  for each statement execute function app.tg_refuse_change();

-- ---------------------------------------------------------------------------
-- 2. Organisation IDs are never used again
-- ---------------------------------------------------------------------------
create table public.retired_org_ids (
  organisation_id text primary key,
  retired_at      timestamptz not null default now()
);
comment on table public.retired_org_ids is
  'Organisation IDs of companies whose row was hard-deleted. Never issued again (standard 8.1 §2.1).';
alter table public.retired_org_ids enable row level security;
revoke all on public.retired_org_ids from public, anon, authenticated, service_role;
create trigger retired_org_ids_refuse_change before update or delete on public.retired_org_ids
  for each row execute function app.tg_refuse_change();
create trigger retired_org_ids_refuse_truncate before truncate on public.retired_org_ids
  for each statement execute function app.tg_refuse_change();

-- The draw (newest text: 20261122190000) also throws away a number that looks chosen and one that
-- was used before.
create or replace function app.generate_organisation_id() returns text
language plpgsql volatile
security definer
set search_path = ''
as $$
declare
  v_bytes bytea;
  v_num   numeric := 0;
  v_id    text;
  i       int;
begin
  loop
    v_bytes := extensions.gen_random_bytes(8);
    v_num := 0;
    for i in 0..7 loop
      v_num := v_num * 256 + get_byte(v_bytes, i);
    end loop;
    -- 1000000000 .. 9999999999
    v_id := (1000000000 + mod(v_num, 9000000000))::bigint::text;
    continue when app.number_is_fancy(v_id);
    continue when exists (select 1 from public.tenants t where t.organisation_id = v_id);
    continue when exists (select 1 from public.retired_org_ids r where r.organisation_id = v_id);
    exit;
  end loop;
  return v_id;
end;
$$;

-- Whatever the caller sent is ignored, whoever the caller is (before: only a signed-in user's).
create or replace function app.tg_tenants_organisation_id() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.organisation_id := app.generate_organisation_id();
  elsif new.organisation_id is distinct from old.organisation_id then
    raise exception 'An organisation ID can never change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create function app.tg_tenants_retire_organisation_id() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.retired_org_ids (organisation_id) values (old.organisation_id) on conflict do nothing;
  return old;
end;
$$;
create trigger tenants_retire_organisation_id before delete on public.tenants
  for each row execute function app.tg_tenants_retire_organisation_id();

revoke execute on function app.number_is_fancy(text), app.product_id_is_valid(text),
  app.tg_tenants_retire_organisation_id()
  from public, anon, authenticated, service_role;
