-- Standard v4.1 step 7: branches get the standard location fields (§3.2-3.6).
-- Approved for build by Ibrahim on 10 Dec 2026 (message cmsg_018iPxArNKZrka8CPzWioQG16EUNhKEdn85EpoA1mTbaPg).
-- Tier C cards TC-P9M7-01..05 (docs/tier-c/p9-m7-branch-fields.md). Decisions DL-2760..DL-2771.
--
--   1. tenant_settings: the company's own word for a branch (one and many) and for the branch head,
--      and the branch ID format (numeric, letters, letters and digits).
--   2. branches: branch ID (unique in the company, in the company's format), contact email, branch
--      head (a staff member, may be empty), and "this branch uses a different format" with nullable
--      override columns (NULL = use the company's value; the company value is never copied in).
--   3. Branch IDs: filled automatically when not given; checked against the format; the format locks
--      once the company has a branch, and changes after that only through the Owner's "change
--      format" action, which gives every branch a new ID in the new format in one step.
--   4. Saves (all through the existing admin door, so every save carries a one-time key):
--        save_branch          now runs app.admin_save_branch_std: the existing branch save first
--                             (unchanged, other threads may redefine it), then branch ID, contact
--                             email and branch head.
--        save_branch_words    Owner: the branch word, the head word.
--        change_branch_code_format  Owner: new format, every branch gets a new ID.
--        save_branch_format   Owner or access.branch_formats: a branch's own formats.
--   5. public.my_access returns the company's words, so every screen has them with no extra read.
--
-- Database names stay tenant_id and branch (Ibrahim, 10 Dec 2026, audit section C item 3). The
-- address thread (step 6) owns branches.country_code/state_code (the address's own country); the
-- overrides here are named override_*.

-- ===========================================================================
-- 1. Company words and branch ID format
-- ===========================================================================

alter table public.tenant_settings
  add column branch_label_singular text not null default 'Location'
    check (char_length(btrim(branch_label_singular)) between 2 and 40),
  add column branch_label_plural   text not null default 'Locations'
    check (char_length(btrim(branch_label_plural)) between 2 and 40),
  add column branch_head_label     text not null default 'Location head'
    check (char_length(btrim(branch_head_label)) between 2 and 40),
  add column branch_code_format    text not null default 'numeric'
    check (branch_code_format in ('numeric', 'alphabetic', 'alphanumeric')),
  -- Standard 3.2: "Brand" is a different idea from a place and is never a branch word.
  add constraint tenant_settings_branch_label_not_brand check (
    lower(btrim(branch_label_singular)) not in ('brand', 'brands')
    and lower(btrim(branch_label_plural)) not in ('brand', 'brands'));

comment on column public.tenant_settings.branch_label_singular is
  'The company''s word for one branch on every screen, export, email and notice (standard 3.2), e.g. Store.';
comment on column public.tenant_settings.branch_label_plural is 'The same word for many, e.g. Stores.';
comment on column public.tenant_settings.branch_head_label is
  'The company''s word for the person who heads a branch (standard 3.3), e.g. Store Manager.';
comment on column public.tenant_settings.branch_code_format is
  'Branch ID format (standard 3.6): numeric 2-6 digits, alphabetic 2-8 letters, alphanumeric 2-10 letters '
  'and digits. Locked once the company has a branch; the Owner''s change-format action re-numbers all.';

-- Companies that already exist keep the word their staff see today (DL-2761). New companies start
-- with the standard's default, Location.
update public.tenant_settings
set branch_label_singular = 'Branch', branch_label_plural = 'Branches', branch_head_label = 'Branch head';

-- ===========================================================================
-- 2. Branch fields
-- ===========================================================================

alter table public.branches
  add column branch_code                 text,
  add column contact_email               text check (char_length(contact_email) <= 254
                                                     and contact_email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  add column head_staff_id               uuid,
  add column uses_own_format             boolean not null default false,
  add column override_country_code       text references public.region_countries (code) on delete restrict,
  add column override_state_code         text check (char_length(btrim(override_state_code)) between 2 and 80),
  add column override_phone_country_code text check (override_phone_country_code ~ '^\+[1-9][0-9]{0,3}$'),
  add column override_time_zone          text check (char_length(override_time_zone) between 1 and 64),
  add column override_time_format        text check (override_time_format in ('12h', '24h')),
  add column override_date_format        text check (override_date_format in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD',
                                                                              'DD-MM-YYYY', 'DD.MM.YYYY', 'D MMM YYYY')),
  add column override_number_format      text check (override_number_format in ('comma_dot', 'indian', 'dot_comma',
                                                                                  'space_comma', 'apostrophe_dot')),
  add constraint branches_head_same_tenant foreign key (tenant_id, head_staff_id)
    references public.staff_profiles (tenant_id, id) on delete restrict,
  add constraint branches_code_shape check (branch_code ~ '^[A-Z0-9]{2,10}$'),
  -- Switched off means no override at all (standard 3.4: NULL = use the company's value).
  add constraint branches_overrides_only_when_own_format check (
    uses_own_format or (override_country_code is null and override_state_code is null
                        and override_phone_country_code is null and override_time_zone is null
                        and override_time_format is null and override_date_format is null
                        and override_number_format is null));

create index branches_head_staff_idx on public.branches (tenant_id, head_staff_id);
create index branches_override_country_idx on public.branches (override_country_code) where override_country_code is not null;

comment on column public.branches.branch_code is
  'Short branch ID in the company''s format (standard 3.6), unique in the company. Shown in the branch list and on documents.';
comment on column public.branches.contact_email is 'Branch contact email (standard 3.3). Required on every save from the screen.';
comment on column public.branches.head_staff_id is
  'The staff member who heads this branch (standard 3.3); may be empty. The word for the role is the company''s branch_head_label.';
comment on column public.branches.uses_own_format is
  '"This branch uses a different format" (standard 3.4). When off every override_* is NULL.';
comment on column public.branches.override_country_code is 'Branch''s own country for formats; NULL = the company''s.';
comment on column public.branches.override_time_zone is
  'Branch''s own time zone for its screens and documents; NULL = the company''s. Company-wide day boundaries '
  '(day close, auto-cancel, reports across branches) stay on the company time zone.';

-- ===========================================================================
-- 3. Branch IDs
-- ===========================================================================

create or replace function app.branch_code_fits(p_format text, p_code text) returns boolean
language sql immutable
set search_path = ''
as $$
  select case p_format
    when 'numeric' then p_code ~ '^[0-9]{2,6}$'
    when 'alphabetic' then p_code ~ '^[A-Z]{2,8}$'
    when 'alphanumeric' then p_code ~ '^[A-Z0-9]{2,10}$'
    else false end
$$;

comment on function app.branch_code_fits(text, text) is 'True when the branch ID fits the format (standard 3.6).';

-- The next free branch ID in the company's format. Numeric: one more than the highest number in use,
-- at least three digits (001). Letters: the first letters of the name (MLP), then other letters of the
-- name, then AA, AB... Letters and digits: up to three letters of the name and a two-digit counter (MLP01).
create or replace function app.next_branch_code(p_tenant_id uuid, p_format text, p_name text, p_except uuid default null)
returns text
language plpgsql stable
set search_path = ''
as $$
declare
  v_taken text[] := array(select b.branch_code from public.branches b
                          where b.tenant_id = p_tenant_id and b.branch_code is not null
                            and b.id is distinct from p_except);
  v_letters text := left(regexp_replace(upper(coalesce(p_name, '')), '[^A-Z]', '', 'g'), 8);
  v_code text;
  v_n integer;
  i integer;
  j integer;
begin
  if p_format = 'numeric' then
    select coalesce(max(c::integer), 0) + 1 into v_n from unnest(v_taken) c where c ~ '^[0-9]{1,6}$';
    if v_n > 999999 then
      raise exception 'No free branch ID is left in this format.' using errcode = '23514';
    end if;
    return lpad(v_n::text, greatest(3, char_length(v_n::text)), '0');
  end if;
  if char_length(v_letters) < 2 then
    v_letters := 'BR';
  end if;
  if p_format = 'alphabetic' then
    -- First three letters, then the first two with each later letter, then AA..ZZ, AAA..ZZZ.
    v_code := left(v_letters, 3);
    if not (v_code = any (v_taken)) then
      return v_code;
    end if;
    for i in 3..char_length(v_letters) loop
      v_code := left(v_letters, 2) || substr(v_letters, i, 1);
      if not (v_code = any (v_taken)) then
        return v_code;
      end if;
    end loop;
    for i in 0..(26 * 26 * 26 + 26 * 26 - 1) loop
      v_code := case when i < 676 then chr(65 + i / 26) || chr(65 + i % 26)
                     else chr(65 + (i - 676) / 676) || chr(65 + ((i - 676) / 26) % 26) || chr(65 + (i - 676) % 26) end;
      if not (v_code = any (v_taken)) then
        return v_code;
      end if;
    end loop;
    raise exception 'No free branch ID is left in this format.' using errcode = '23514';
  end if;
  -- alphanumeric
  for j in 1..9999 loop
    v_code := left(v_letters, 3) || lpad(j::text, greatest(2, char_length(j::text)), '0');
    if not (v_code = any (v_taken)) then
      return v_code;
    end if;
  end loop;
  raise exception 'No free branch ID is left in this format.' using errcode = '23514';
end;
$$;

comment on function app.next_branch_code(uuid, text, text, uuid) is
  'Next free branch ID of a company in a format (standard 3.6: auto-generation within the chosen format).';

-- Branch row rules: ID filled when missing, in capitals, checked against the company's format;
-- email in lower case; overrides only when "uses a different format" is on; a state override is
-- checked against the branch's country (its own, else the company's); a time zone override must exist.
-- Security definer: the next free ID must see every branch of the company, not only the ones the
-- person adding a branch may read, and the ID helpers are not open to signed-in users. A trigger
-- function cannot be called on its own, and it only fills the row being written.
create or replace function app.tg_branches_std_fields() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_format  text;
  v_country text;
begin
  -- Runs as definer, before row security looks at the row: a signed-in person writing a row for
  -- another company is refused here, before anything of that company is read.
  if coalesce(current_setting('role', true), '') in ('authenticated', 'anon')
     and new.tenant_id is distinct from app.current_tenant_id()
     and not app.is_super_admin() then
    -- The same answer row security would give, so callers and tests see one separation refusal.
    raise exception 'new row violates row-level security policy for table "branches"' using errcode = '42501';
  end if;
  select ts.branch_code_format into v_format from public.tenant_settings ts where ts.tenant_id = new.tenant_id;
  v_format := coalesce(v_format, 'numeric');
  new.branch_code := nullif(upper(btrim(new.branch_code)), '');
  if new.branch_code is null then
    if tg_op = 'INSERT' then
      -- One new ID at a time per company, so two branches added together cannot take the same one.
      -- A per-company advisory lock (not a row lock on the company), held to the end of the transaction.
      perform pg_advisory_xact_lock(hashtext('branch_code'), hashtext(new.tenant_id::text));
      new.branch_code := app.next_branch_code(new.tenant_id, v_format, new.name, new.id);
    else
      raise exception 'A branch ID cannot be removed.' using errcode = '23514';
    end if;
  end if;
  -- During the Owner's change-format step the IDs pass through placeholders; each final ID is made
  -- by app.next_branch_code in the new format.
  if (tg_op = 'INSERT' or new.branch_code is distinct from old.branch_code)
     and coalesce(current_setting('app.branch_recode', true), '') <> 'on'
     and not app.branch_code_fits(v_format, new.branch_code) then
    raise exception 'The branch ID does not fit the company''s format.' using errcode = '23514', hint = 'code_format';
  end if;

  new.contact_email := nullif(lower(btrim(new.contact_email)), '');
  if tg_op = 'UPDATE' and old.contact_email is not null and new.contact_email is null then
    raise exception 'The branch contact email can be changed but not removed.' using errcode = '23514';
  end if;

  if not new.uses_own_format then
    new.override_country_code := null;
    new.override_state_code := null;
    new.override_phone_country_code := null;
    new.override_time_zone := null;
    new.override_time_format := null;
    new.override_date_format := null;
    new.override_number_format := null;
  end if;
  new.override_state_code := nullif(btrim(new.override_state_code), '');
  if new.override_state_code is not null then
    v_country := coalesce(new.override_country_code,
                          (select ts.country_code from public.tenant_settings ts where ts.tenant_id = new.tenant_id));
    if exists (select 1 from public.region_states s where s.country_code = v_country)
       and not exists (select 1 from public.region_states s where s.country_code = v_country
                       and s.code = new.override_state_code) then
      raise exception 'Choose a state from the list for this country.' using errcode = '23514', hint = 'state';
    end if;
  end if;
  if new.override_time_zone is not null
     and not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = new.override_time_zone) then
    raise exception 'Unknown time zone: %', new.override_time_zone using errcode = '23514', hint = 'time_zone';
  end if;
  return new;
end;
$$;

comment on function app.tg_branches_std_fields() is
  'Branch ID (fill, capitals, format), contact email, and override rules (standard 3.3, 3.4, 3.6).';

create trigger branches_std_fields before insert or update on public.branches
  for each row execute function app.tg_branches_std_fields();

-- Existing branches get IDs in the default format, oldest first (DL-2763).
do $$
declare
  r record;
begin
  for r in select b.id, b.tenant_id, b.name from public.branches b
           where b.branch_code is null order by b.tenant_id, b.created_at, b.id loop
    update public.branches set branch_code = app.next_branch_code(r.tenant_id, 'numeric', r.name, r.id)
    where id = r.id;
  end loop;
end;
$$;

alter table public.branches alter column branch_code set not null;
create unique index branches_tenant_code_key on public.branches (tenant_id, branch_code);

-- The format locks once the company has a branch (standard 3.6). After that it changes only inside
-- app.admin_change_branch_code_format, which re-numbers every branch in the same step.
create or replace function app.tg_tenant_settings_branch_words() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.branch_label_singular := btrim(new.branch_label_singular);
  new.branch_label_plural := btrim(new.branch_label_plural);
  new.branch_head_label := btrim(new.branch_head_label);
  if tg_op = 'UPDATE' and new.branch_code_format is distinct from old.branch_code_format
     and coalesce(current_setting('app.branch_recode', true), '') <> 'on'
     and exists (select 1 from public.branches b where b.tenant_id = new.tenant_id) then
    raise exception 'The branch ID format is locked once a branch exists. Use Change format.'
      using errcode = '23514', hint = 'code_format_locked';
  end if;
  return new;
end;
$$;

create trigger tenant_settings_branch_words before insert or update on public.tenant_settings
  for each row execute function app.tg_tenant_settings_branch_words();

-- ===========================================================================
-- 4. Permission: who may give a branch its own formats (standard 3.4)
-- ===========================================================================

insert into public.permission_keys (key, module, sort_order) values
  ('access.branch_formats', 'access', 335)
on conflict (key) do nothing;

-- ===========================================================================
-- 5. Saves
-- ===========================================================================

-- save_branch: the existing branch save first (it checks who may edit and writes the Phase 1
-- fields), then the standard fields. Owner: branch ID and head. Owner or the branch's manager:
-- contact email (like the phone, DL-184). The contact email is required on every save (3.3).
create or replace function app.admin_save_branch_std(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_out    jsonb;
  v_id     uuid;
  v_old    public.branches%rowtype;
  v_email  text := lower(app.admin_text(p, 'contact_email'));
  v_code   text := upper(app.admin_text(p, 'branch_code'));
  v_head   uuid := nullif(p ->> 'head_staff_id', '')::uuid;
  v_format text;
begin
  v_out := app.admin_save_branch(p);
  v_id := (v_out ->> 'branch_id')::uuid;
  select * into v_old from public.branches where id = v_id and tenant_id = v_tenant for update;

  -- The screen always sends the contact email and the server action requires it (standard 3.3).
  -- A caller that leaves the key out keeps the email the branch has (DL-2766); one that sends it
  -- must send a valid one.
  if not (p ? 'contact_email') then
    v_email := v_old.contact_email;
  elsif v_email is null or char_length(v_email) > 254
     or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    perform app.admin_fail('contact_email_invalid', 'Give a valid contact email for the branch.');
  end if;

  if not app.is_owner() then
    if (v_code is not null and v_code is distinct from v_old.branch_code)
       or (p ? 'head_staff_id' and v_head is distinct from v_old.head_staff_id) then
      perform app.admin_fail('not_allowed', 'Only the Owner changes the branch ID and head.', '42501');
    end if;
    update public.branches set contact_email = v_email where id = v_id and contact_email is distinct from v_email;
    return v_out;
  end if;

  if not (p ? 'branch_code') then
    v_code := v_old.branch_code;
  end if;
  if not (p ? 'head_staff_id') then
    v_head := v_old.head_staff_id;
  end if;
  if v_code is null then
    v_code := v_old.branch_code; -- empty on the screen: keep the one filled automatically
  end if;
  select ts.branch_code_format into v_format from public.tenant_settings ts where ts.tenant_id = v_tenant;
  if not app.branch_code_fits(v_format, v_code) then
    perform app.admin_fail('code_invalid', 'The branch ID does not fit the format.');
  end if;
  if exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.branch_code = v_code and b.id <> v_id) then
    perform app.admin_fail('code_taken', 'Another branch has that ID.');
  end if;
  -- The head is checked only when it changes, so a head who has since left does not block other edits.
  if v_head is not null and v_head is distinct from v_old.head_staff_id and not exists (
       select 1 from public.staff_profiles s where s.id = v_head and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('head_invalid', 'Choose a branch head from your staff.');
  end if;
  update public.branches
  set branch_code = v_code, contact_email = v_email, head_staff_id = v_head
  where id = v_id
    and (branch_code, contact_email, head_staff_id) is distinct from (v_code, v_email, v_head);
  return v_out;
end;
$$;

comment on function app.admin_save_branch_std(jsonb) is
  'save_branch: app.admin_save_branch, then branch ID, contact email and branch head (standard 3.3, 3.6).';

-- save_branch_words (Owner): the company's word for a branch and for its head.
create or replace function app.admin_save_branch_words(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sing text := app.admin_text(p, 'branch_label_singular');
  v_plur text := app.admin_text(p, 'branch_label_plural');
  v_head text := app.admin_text(p, 'branch_head_label');
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if v_sing is null or v_plur is null or char_length(v_sing) not between 2 and 40
     or char_length(v_plur) not between 2 and 40 then
    perform app.admin_fail('branch_label_invalid', 'Give the branch word, one and many, 2 to 40 characters.');
  end if;
  if lower(v_sing) in ('brand', 'brands') or lower(v_plur) in ('brand', 'brands') then
    perform app.admin_fail('branch_label_brand', 'A brand is not a place. Choose another word.');
  end if;
  if v_head is null or char_length(v_head) not between 2 and 40 then
    perform app.admin_fail('head_label_invalid', 'Give the word for the branch head, 2 to 40 characters.');
  end if;
  update public.tenant_settings
  set branch_label_singular = v_sing, branch_label_plural = v_plur, branch_head_label = v_head
  where tenant_id = app.current_tenant_id()
    and (branch_label_singular, branch_label_plural, branch_head_label) is distinct from (v_sing, v_plur, v_head);
  return jsonb_build_object('ok', true);
end;
$$;

-- change_branch_code_format (Owner): a new format; every branch gets a new ID in it, oldest first,
-- in one step (standard 3.6 "a migration action with confirmation"). The screen asks first.
create or replace function app.admin_change_branch_code_format(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_format text := p ->> 'format';
  v_count  integer := 0;
  v_slot   integer := 0;
  v_temp   text;
  r record;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if coalesce(v_format, '') not in ('numeric', 'alphabetic', 'alphanumeric') then
    perform app.admin_fail('value_invalid', 'Choose a format.', '22023');
  end if;
  perform pg_advisory_xact_lock(hashtext('branch_code'), hashtext(v_tenant::text));
  if (select ts.branch_code_format from public.tenant_settings ts where ts.tenant_id = v_tenant) = v_format then
    return jsonb_build_object('changed', 0);
  end if;
  perform set_config('app.branch_recode', 'on', true);
  update public.tenant_settings set branch_code_format = v_format where tenant_id = v_tenant;
  -- Placeholders first, so a new ID can reuse one an older branch had. A placeholder is ten
  -- characters (TMP + 7 digits) and skips any ID a branch already has; IDs made by
  -- app.next_branch_code are at most eight characters, so the two never meet.
  for r in select b.id from public.branches b where b.tenant_id = v_tenant order by b.created_at, b.id loop
    v_count := v_count + 1;
    loop
      v_slot := v_slot + 1;
      v_temp := 'TMP' || lpad(v_slot::text, 7, '0');
      exit when not exists (select 1 from public.branches b
                            where b.tenant_id = v_tenant and b.branch_code = v_temp);
    end loop;
    update public.branches set branch_code = v_temp where id = r.id;
  end loop;
  for r in select b.id, b.name from public.branches b where b.tenant_id = v_tenant order by b.created_at, b.id loop
    update public.branches
    set branch_code = app.next_branch_code(v_tenant, v_format, r.name, r.id)
    where id = r.id;
  end loop;
  perform set_config('app.branch_recode', '', true);
  return jsonb_build_object('changed', v_count);
end;
$$;

-- save_branch_format (Owner, or a role with access.branch_formats for a branch they can see):
-- "This branch uses a different format" and its fields. A field equal to the company's value is
-- stored as NULL, so later company changes still flow through (standard 3.4).
create or replace function app.admin_save_branch_format(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_id     uuid := (p ->> 'branch_id')::uuid;
  v_ts     public.tenant_settings%rowtype;
  v_on     boolean := coalesce((p ->> 'uses_own_format')::boolean, false);
  v_country text := upper(app.admin_text(p, 'country_code'));
  v_state  text := app.admin_text(p, 'state_code');
  v_phone  text := app.admin_text(p, 'phone_country_code');
  v_zone   text := app.admin_text(p, 'time_zone');
  v_time   text := app.admin_text(p, 'time_format');
  v_date   text := app.admin_text(p, 'date_format');
  v_number text := app.admin_text(p, 'number_format');
begin
  if app.current_staff_id() is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if v_id is null or not exists (select 1 from public.branches b where b.id = v_id and b.tenant_id = v_tenant)
     or not (app.is_owner()
             or (app.has_permission('access.branch_formats') and v_id = any (app.visible_branch_ids()))) then
    perform app.admin_fail('not_allowed', 'You cannot change this branch''s formats.', '42501');
  end if;
  select * into v_ts from public.tenant_settings where tenant_id = v_tenant;

  if v_on then
    if v_country is not null and not exists (select 1 from public.region_countries c where c.code = v_country) then
      perform app.admin_fail('country_invalid', 'Choose a country.');
    end if;
    if v_phone is not null and v_phone !~ '^\+[1-9][0-9]{0,3}$' then
      perform app.admin_fail('phone_code_invalid', 'Give a phone code such as +971.');
    end if;
    if v_zone is not null and not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = v_zone) then
      perform app.admin_fail('time_zone_invalid', 'Choose a time zone.');
    end if;
    if (v_time is not null and v_time not in ('12h', '24h'))
       or (v_date is not null and v_date not in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD', 'DD-MM-YYYY', 'DD.MM.YYYY', 'D MMM YYYY'))
       or (v_number is not null and v_number not in ('comma_dot', 'indian', 'dot_comma', 'space_comma', 'apostrophe_dot')) then
      perform app.admin_fail('format_invalid', 'Choose a time, date and number format.');
    end if;
    -- The same as the company: store nothing.
    if v_country = v_ts.country_code then v_country := null; end if;
    if v_phone = v_ts.phone_country_code then v_phone := null; end if;
    if v_zone = v_ts.time_zone then v_zone := null; end if;
    if v_time = v_ts.time_format then v_time := null; end if;
    if v_date = v_ts.date_format then v_date := null; end if;
    if v_number = v_ts.number_format then v_number := null; end if;
    if v_state is not null and v_country is null and v_state is not distinct from v_ts.state_code then
      v_state := null;
    end if;
    if v_state is not null and (char_length(v_state) not between 2 and 80
       or (exists (select 1 from public.region_states s where s.country_code = coalesce(v_country, v_ts.country_code))
           and not exists (select 1 from public.region_states s
                           where s.country_code = coalesce(v_country, v_ts.country_code) and s.code = v_state))) then
      perform app.admin_fail('state_invalid', 'Choose a state from the list.');
    end if;
  end if;

  update public.branches
  set uses_own_format = v_on,
      override_country_code = case when v_on then v_country end,
      override_state_code = case when v_on then v_state end,
      override_phone_country_code = case when v_on then v_phone end,
      override_time_zone = case when v_on then v_zone end,
      override_time_format = case when v_on then v_time end,
      override_date_format = case when v_on then v_date end,
      override_number_format = case when v_on then v_number end
  where id = v_id
    and (uses_own_format, override_country_code, override_state_code, override_phone_country_code,
         override_time_zone, override_time_format, override_date_format, override_number_format)
        is distinct from
        (v_on, case when v_on then v_country end, case when v_on then v_state end,
         case when v_on then v_phone end, case when v_on then v_zone end, case when v_on then v_time end,
         case when v_on then v_date end, case when v_on then v_number end);
  return jsonb_build_object('branch_id', v_id);
end;
$$;

-- The door, with the new actions. save_branch now goes through the standard wrapper.
create or replace function public.admin_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
  v_constraint text;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'save_staff' then v_out := app.admin_save_staff(v);
    when 'copy_role' then v_out := app.admin_copy_role(v);
    when 'save_role' then v_out := app.admin_save_role(v);
    when 'save_branch' then v_out := app.admin_save_branch_std(v);
    when 'save_company_settings' then v_out := app.admin_save_company_settings(v);
    when 'save_branch_words' then v_out := app.admin_save_branch_words(v);
    when 'change_branch_code_format' then v_out := app.admin_change_branch_code_format(v);
    when 'save_branch_format' then v_out := app.admin_save_branch_format(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number, date or switch from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
  -- Two saves taking the same branch ID at once: the unique index answers.
  -- Only the branch ID index is answered this way; any other duplicate is raised as it was.
  when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'branches_tenant_code_key' then
      raise exception 'Another branch has that ID.' using errcode = '23505', hint = 'code_taken';
    end if;
    raise;
end;
$$;

comment on function public.admin_action(uuid, inet, text, jsonb) is
  'Server only: one staff, role, branch, branch-format or company-settings change as the person of a live session, with the verified visitor address.';

-- ===========================================================================
-- 6. Who is signed in: now with the company's words (standard 3.2, 3.5: loaded with the user
--    context, no extra database trip). Otherwise the P4 version, unchanged.
-- ===========================================================================

create or replace function public.my_access() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
  v_sp   public.staff_profiles%rowtype;
  v_role public.roles%rowtype;
  v_ts   public.tenant_settings%rowtype;
begin
  if v_staff_id is null then
    if app.is_platform_user() then
      return jsonb_build_object(
        'kind', 'platform',
        'user_id', auth.uid(),
        'full_name', (select pa.full_name from public.platform_admins pa where pa.user_id = auth.uid()),
        'platform_role', (select pa.platform_role from public.platform_admins pa where pa.user_id = auth.uid()),
        'idle_minutes', 30);
    end if;
    return null;
  end if;
  select * into v_sp from public.staff_profiles where id = v_staff_id;
  select * into v_role from public.roles where id = v_sp.role_id;
  select * into v_ts from public.tenant_settings where tenant_id = v_sp.tenant_id;
  return jsonb_build_object(
    'kind', 'staff',
    'user_id', auth.uid(),
    'staff_id', v_sp.id,
    'tenant_id', v_sp.tenant_id,
    'company', (select t.display_name from public.tenants t where t.id = v_sp.tenant_id),
    'full_name', v_sp.full_name,
    'username', v_sp.username,
    'role_name', v_role.name,
    'is_owner', app.is_owner(),
    'landing', app.auth_landing(v_sp.id),
    'idle_minutes', v_ts.idle_sign_out_minutes,
    'may_change_own_password', v_ts.is_own_password_change_allowed,
    'branch_ids', to_jsonb(app.visible_branch_ids()),
    'words', jsonb_build_object('branch', v_ts.branch_label_singular, 'branches', v_ts.branch_label_plural,
                                'head', v_ts.branch_head_label),
    'permissions', coalesce((
      select jsonb_object_agg(pk.key, app.permission_scope(pk.key))
      from public.permission_keys pk
      where app.permission_scope(pk.key) is not null), '{}'::jsonb));
end;
$$;

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.branch_code_fits(text, text), app.next_branch_code(uuid, text, text, uuid),
  app.tg_branches_std_fields(), app.tg_tenant_settings_branch_words(),
  app.admin_save_branch_std(jsonb), app.admin_save_branch_words(jsonb),
  app.admin_change_branch_code_format(jsonb), app.admin_save_branch_format(jsonb)
from public, anon, authenticated;
grant execute on function
  app.branch_code_fits(text, text), app.next_branch_code(uuid, text, text, uuid),
  app.admin_save_branch_std(jsonb), app.admin_save_branch_words(jsonb),
  app.admin_change_branch_code_format(jsonb), app.admin_save_branch_format(jsonb)
to service_role;

revoke execute on function public.admin_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.admin_action(uuid, inet, text, jsonb) to service_role;
