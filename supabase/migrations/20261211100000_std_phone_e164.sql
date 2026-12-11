-- Standard v4.1 step 5 (section 12.4 [NN]): every phone number is stored as +country number (E.164).
--
-- Before this, 12 phone columns kept only the national digits and the company's one country code
-- was added when a number was dialled. Now each column holds the whole number, for example
-- +919847012345, and a CHECK in the database refuses anything else (DL-2640).
--
-- What this file does, in order:
--   1. Helpers: app.is_e164, and app.normalise_phone / app.phone_is_valid now return and check
--      +country numbers (DL-2641). A number typed without a code takes the company's code.
--   2. A safety net trigger on every phone column, so a writer that still sends national digits
--      (an older screen, a seed file) stores the +country number too (DL-2642).
--   3. The data change: every stored number is converted with its own company's code. The update
--      does not fire the activity log, notifications or guards: it changes the format only, never
--      the number (DL-2643). Re-runnable: only rows without a leading + are touched.
--   4. A check that no row fails the new rule. If any did, the whole file stops and nothing changes:
--      no number is ever lost or emptied (DL-2644).
--   5. The old national-digit CHECKs are dropped and the standard CHECK is added on every column.
--   6. The functions that read, compare or send numbers are moved to the new form (DL-2645).
--
-- SMS: only numbers of the company's own country in its mobile shape get an SMS, as before; the
-- SMS log and codes now keep the +country number as well (DL-2645).

-- 1. Helpers --------------------------------------------------------------------------------

create or replace function app.is_e164(p_phone text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(p_phone, '') ~ '^\+[1-9][0-9]{6,14}$'
$$;
comment on function app.is_e164(text) is 'True for a +country number (E.164): the same rule as every phone column''s CHECK (standard 12.4).';
revoke execute on function app.is_e164(text) from public, anon;
grant execute on function app.is_e164(text) to authenticated, service_role;

create or replace function app.normalise_phone(p_phone text, p_country_code text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_raw    text := btrim(coalesce(p_phone, ''));
  v_digits text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_cc     text := regexp_replace(coalesce(p_country_code, ''), '[^0-9]', '', 'g');
  v_len    integer;
begin
  if v_digits = '' then
    return null;
  end if;
  -- Already a whole number: +country number, or 00 then the country code.
  if v_raw like '+%' then
    return '+' || v_digits;
  end if;
  if v_digits like '00%' then
    return '+' || substr(v_digits, 3);
  end if;
  -- No country known: left as typed, so the column's CHECK refuses it rather than guessing.
  if v_cc = '' then
    return v_digits;
  end if;
  -- Digits that already carry the country code without the + (old Indian data, a spreadsheet that
  -- dropped the +): kept as they are when the rest is exactly a national number of that country,
  -- so 971501234567 for a +971 company is not doubled (DL-2649). Countries not listed keep the
  -- plain rule; every screen and import sends a whole +country number anyway.
  v_len := case v_cc
             when '91' then 10 when '1' then 10 when '44' then 10
             when '971' then 9 when '966' then 9
             when '974' then 8 when '968' then 8 when '965' then 8 when '973' then 8
             else -1 end;
  if v_digits like v_cc || '%' and char_length(v_digits) = char_length(v_cc) + v_len then
    return '+' || v_digits;
  end if;
  -- One leading trunk 0 of a national number is dropped (0 98470 12345); Italy keeps its 0.
  if v_cc <> '39' and v_digits like '0%' then
    v_digits := substr(v_digits, 2);
  end if;
  return '+' || v_cc || v_digits;
end;
$$;
comment on function app.normalise_phone(text, text) is 'Any typed phone number as a +country number (E.164); a number without a code takes p_country_code. Null when nothing was typed. Check the result with app.is_e164 or app.phone_is_valid.';

create or replace function app.phone_is_valid(p_digits text, p_country_code text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    -- A +country number: the standard shape, and an Indian mobile keeps its 10-digit 6-9 rule.
    -- A number of the company's own country keeps the old 6-digit national minimum.
    when coalesce(p_digits, '') like '+%' then
      p_digits ~ '^\+[1-9][0-9]{6,14}$' and (p_digits not like '+91%' or p_digits ~ '^\+91[6-9][0-9]{9}$')
      and (regexp_replace(coalesce(p_country_code, ''), '[^0-9]', '', 'g') = ''
           or p_digits not like '+' || regexp_replace(p_country_code, '[^0-9]', '', 'g') || '%'
           or char_length(p_digits) - 1 - char_length(regexp_replace(p_country_code, '[^0-9]', '', 'g')) >= 6)
    else
      case regexp_replace(coalesce(p_country_code, '+91'), '[^0-9]', '', 'g')
        when '91' then coalesce(p_digits, '') ~ '^[6-9][0-9]{9}$'
        else coalesce(p_digits, '') ~ '^[0-9]{6,15}$'
      end
  end
$$;

-- 2. Safety net trigger -----------------------------------------------------------------------
-- Arguments are column names; "intl:<column>" means the stored digits already began with the
-- country code (the SMS log and codes), so only the + is added.

create or replace function app.tg_phone_e164()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_row  jsonb := to_jsonb(new);
  v_set  jsonb := '{}'::jsonb;
  v_arg  text;
  v_col  text;
  v_val  text;
  v_cc   text;
begin
  foreach v_arg in array tg_argv loop
    v_col := case when v_arg like 'intl:%' then substr(v_arg, 6) else v_arg end;
    v_val := v_row ->> v_col;
    if v_val is null or btrim(v_val) like '+%' and v_val ~ '^\+[0-9]+$' then
      continue;
    end if;
    if v_arg like 'intl:%' then
      -- These columns held country code + number without the +. Bare national digits (10 or fewer)
      -- are left as they are, so the CHECK refuses them instead of guessing a wrong country.
      if char_length(regexp_replace(v_val, '[^0-9]', '', 'g')) >= 11 then
        v_set := v_set || jsonb_build_object(v_col, '+' || regexp_replace(v_val, '[^0-9]', '', 'g'));
      end if;
    else
      -- A row for another company is left to the separation rule: nothing about it is looked up.
      if app.is_untrusted() and (v_row ->> 'tenant_id')::uuid is distinct from app.current_tenant_id() then
        return new;
      end if;
      v_cc := coalesce(v_cc, app.tenant_phone_country_code((v_row ->> 'tenant_id')::uuid));
      v_set := v_set || jsonb_build_object(v_col, app.normalise_phone(v_val, v_cc));
    end if;
  end loop;
  if v_set <> '{}'::jsonb then
    new := jsonb_populate_record(new, v_set);
  end if;
  return new;
end;
$$;
comment on function app.tg_phone_e164() is 'Stores a phone column as +country number when a writer sends national digits (standard 12.4, DL-2642).';
revoke execute on function app.tg_phone_e164() from public, anon, authenticated;
grant execute on function app.tg_phone_e164() to service_role;

drop trigger if exists a1_phone_e164 on public.staff_profiles;
create trigger a1_phone_e164 before insert or update of mobile on public.staff_profiles
  for each row execute function app.tg_phone_e164('mobile');
drop trigger if exists a1_phone_e164 on public.branches;
create trigger a1_phone_e164 before insert or update of phone on public.branches
  for each row execute function app.tg_phone_e164('phone');
drop trigger if exists a1_phone_e164 on public.leads;
create trigger a1_phone_e164 before insert or update of mobile on public.leads
  for each row execute function app.tg_phone_e164('mobile');
drop trigger if exists a1_phone_e164 on public.external_drivers;
create trigger a1_phone_e164 before insert or update of phone on public.external_drivers
  for each row execute function app.tg_phone_e164('phone');
drop trigger if exists a1_phone_e164 on public.promoters;
create trigger a1_phone_e164 before insert or update of mobile on public.promoters
  for each row execute function app.tg_phone_e164('mobile');
drop trigger if exists a1_phone_e164 on public.booking_requests;
create trigger a1_phone_e164 before insert or update of mobile on public.booking_requests
  for each row execute function app.tg_phone_e164('mobile');
drop trigger if exists a1_phone_e164 on booking_private.sessions;
create trigger a1_phone_e164 before insert or update of mobile on booking_private.sessions
  for each row execute function app.tg_phone_e164('mobile');
drop trigger if exists a1_phone_e164 on public.tenant_settings;
create trigger a1_phone_e164 before insert or update of whatsapp_api_number on public.tenant_settings
  for each row execute function app.tg_phone_e164('whatsapp_api_number');
drop trigger if exists a1_phone_e164 on public.sms_log;
create trigger a1_phone_e164 before insert or update of to_mobile on public.sms_log
  for each row execute function app.tg_phone_e164('intl:to_mobile');
drop trigger if exists a1_phone_e164 on public.sms_otps;
create trigger a1_phone_e164 before insert or update of mobile on public.sms_otps
  for each row execute function app.tg_phone_e164('intl:mobile');
-- Customers already pass every write through app.tg_customers_normalise, which uses
-- app.normalise_phone and so stores +country numbers from now on.

-- 3-5. The data change, the zero-failures check, and the CHECKs -------------------------------

create or replace function app.phone_e164_convert(p_table regclass, p_column text, p_mode text)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_triggers text[];
  v_name     text;
  v_count    integer;
  v_has_tenant boolean;
begin
  -- Only the format changes, so the activity log, notifications, guards and frozen-row rules are
  -- not run for this update (they stay on for every other write). Each one is switched back on
  -- before this function returns; the whole migration is one transaction.
  select coalesce(array_agg(t.tgname order by t.tgname), '{}') into v_triggers
  from pg_catalog.pg_trigger t where t.tgrelid = p_table and not t.tgisinternal and t.tgenabled = 'O';
  foreach v_name in array v_triggers loop
    execute format('alter table %s disable trigger %I', p_table, v_name);
  end loop;

  if p_mode = 'intl' then
    -- Only values that carry a country code (11 digits or more); anything shorter stays as it is
    -- and is listed by the report, which stops the migration.
    execute format($q$update %s set %I = '+' || regexp_replace(%I, '[^0-9]', '', 'g')
                      where %I is not null and %I !~ '^\+'
                        and char_length(regexp_replace(%I, '[^0-9]', '', 'g')) >= 11$q$,
                   p_table, p_column, p_column, p_column, p_column, p_column);
  elsif p_mode = 'own' then
    -- tenant_settings: the company's own code.
    execute format($q$update %s set %I = app.normalise_phone(%I, phone_country_code)
                      where %I is not null and %I !~ '^\+'$q$, p_table, p_column, p_column, p_column, p_column);
  else
    execute format($q$update %s t set %I = app.normalise_phone(t.%I, ts.phone_country_code)
                      from public.tenant_settings ts
                      where ts.tenant_id = t.tenant_id and t.%I is not null and t.%I !~ '^\+'$q$,
                   p_table, p_column, p_column, p_column, p_column);
  end if;
  get diagnostics v_count = row_count;

  foreach v_name in array v_triggers loop
    execute format('alter table %s enable trigger %I', p_table, v_name);
  end loop;
  return v_count;
end;
$$;

-- The old national-digit CHECKs go first, so the converted values can be written.
alter table public.staff_profiles   drop constraint if exists staff_profiles_mobile_check;
alter table public.branches         drop constraint if exists branches_phone_check;
alter table public.customers        drop constraint if exists customers_mobile_check;
alter table public.customers        drop constraint if exists customers_alternate_phone_check;
alter table public.leads            drop constraint if exists leads_mobile_check;
alter table public.external_drivers drop constraint if exists external_drivers_phone_check;
alter table public.promoters        drop constraint if exists promoters_mobile_check;
alter table public.booking_requests drop constraint if exists booking_requests_mobile_check;
alter table booking_private.sessions drop constraint if exists sessions_mobile_check;
alter table public.tenant_settings  drop constraint if exists tenant_settings_whatsapp_api_number_check;
alter table public.sms_log          drop constraint if exists sms_log_to_mobile_check;
alter table public.sms_otps         drop constraint if exists sms_otps_mobile_check;

-- The 12 phone columns and how each was stored before.
create or replace function app.phone_e164_columns()
returns table (tbl regclass, col text, mode text)
language sql
stable
set search_path = ''
as $$
  values
    ('public.staff_profiles'::regclass, 'mobile', 'tenant'),
    ('public.branches'::regclass, 'phone', 'tenant'),
    ('public.customers'::regclass, 'mobile', 'tenant'),
    ('public.customers'::regclass, 'alternate_phone', 'tenant'),
    ('public.leads'::regclass, 'mobile', 'tenant'),
    ('public.external_drivers'::regclass, 'phone', 'tenant'),
    ('public.promoters'::regclass, 'mobile', 'tenant'),
    ('public.booking_requests'::regclass, 'mobile', 'tenant'),
    ('booking_private.sessions'::regclass, 'mobile', 'tenant'),
    ('public.tenant_settings'::regclass, 'whatsapp_api_number', 'own'),
    ('public.sms_log'::regclass, 'to_mobile', 'intl'),
    ('public.sms_otps'::regclass, 'mobile', 'intl')
$$;

-- Rows that are not a +country number, per column ("" when there are none).
create or replace function app.phone_e164_report()
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  r        record;
  v_bad    bigint;
  v_report text := '';
begin
  for r in select * from app.phone_e164_columns() loop
    execute format($q$select count(*) from %s where %I is not null and %I !~ '^\+[1-9][0-9]{6,14}$'$q$, r.tbl, r.col, r.col)
      into v_bad;
    if v_bad > 0 then
      v_report := v_report || format(' %s.%s: %s;', r.tbl, r.col, v_bad);
    end if;
  end loop;
  return v_report;
end;
$$;

do $$
declare
  r record;
  v_report text;
begin
  for r in select * from app.phone_e164_columns() loop
    perform app.phone_e164_convert(r.tbl, r.col, r.mode);
  end loop;
  -- Zero rows may fail the new rule. Otherwise nothing is changed at all (the transaction stops).
  v_report := app.phone_e164_report();
  if v_report <> '' then
    raise exception 'Phone numbers that cannot become +country numbers:%', v_report;
  end if;
end;
$$;

-- Kept for the database tests and for a re-run; nobody signed in may run them.
revoke execute on function app.phone_e164_convert(regclass, text, text) from public, anon, authenticated;
revoke execute on function app.phone_e164_columns() from public, anon, authenticated;
revoke execute on function app.phone_e164_report() from public, anon, authenticated;

alter table public.staff_profiles   drop constraint if exists staff_profiles_mobile_e164;
alter table public.staff_profiles   add constraint staff_profiles_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.branches         drop constraint if exists branches_phone_e164;
alter table public.branches         add constraint branches_phone_e164 check (phone ~ '^\+[1-9][0-9]{6,14}$');
alter table public.customers        drop constraint if exists customers_mobile_e164;
alter table public.customers        add constraint customers_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.customers        drop constraint if exists customers_alternate_phone_e164;
alter table public.customers        add constraint customers_alternate_phone_e164 check (alternate_phone ~ '^\+[1-9][0-9]{6,14}$');
alter table public.leads            drop constraint if exists leads_mobile_e164;
alter table public.leads            add constraint leads_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.external_drivers drop constraint if exists external_drivers_phone_e164;
alter table public.external_drivers add constraint external_drivers_phone_e164 check (phone ~ '^\+[1-9][0-9]{6,14}$');
alter table public.promoters        drop constraint if exists promoters_mobile_e164;
alter table public.promoters        add constraint promoters_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.booking_requests drop constraint if exists booking_requests_mobile_e164;
alter table public.booking_requests add constraint booking_requests_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table booking_private.sessions drop constraint if exists sessions_mobile_e164;
alter table booking_private.sessions add constraint sessions_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.tenant_settings  drop constraint if exists tenant_settings_whatsapp_api_number_e164;
alter table public.tenant_settings  add constraint tenant_settings_whatsapp_api_number_e164 check (whatsapp_api_number ~ '^\+[1-9][0-9]{6,14}$');
alter table public.sms_log          drop constraint if exists sms_log_to_mobile_e164;
alter table public.sms_log          add constraint sms_log_to_mobile_e164 check (to_mobile ~ '^\+[1-9][0-9]{6,14}$');
alter table public.sms_otps         drop constraint if exists sms_otps_mobile_e164;
alter table public.sms_otps         add constraint sms_otps_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');

-- 6. Functions that read, compare or send numbers ------------------------------------------
-- Each is the current definition with only its phone lines changed.

-- app.admin_save_staff
create or replace function app.admin_save_staff(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me        uuid := app.current_staff_id();
  v_tenant    uuid := app.current_tenant_id();
  v_is_owner  boolean := app.is_owner();
  v_visible   uuid[] := app.visible_branch_ids();
  v_settings  public.tenant_settings%rowtype;
  v_old       public.staff_profiles%rowtype;
  v_id        uuid;
  v_is_new    boolean;
  v_name      text := app.admin_text(p, 'full_name');
  v_username  text := lower(app.admin_text(p, 'username'));
  v_mobile    text := btrim(coalesce(p ->> 'mobile', ''));
  v_email     text := lower(app.admin_text(p, 'email'));
  v_role      uuid := (p ->> 'role_id')::uuid;
  v_branches  uuid[] := app.admin_uuid_list(p -> 'branch_ids');
  v_joined    date := nullif(p ->> 'joined_on', '')::date;
  v_approval  boolean := coalesce((p ->> 'is_incentive_approval_needed')::boolean, true);
  v_approver  uuid := nullif(p ->> 'incentive_approver_staff_id', '')::uuid;
  v_before    uuid[];
  v_after     uuid[];
  v_role_changed boolean;
begin
  if v_me is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.has_permission('access.manage_staff') then
    perform app.admin_fail('not_allowed', 'You may not manage staff.', '42501');
  end if;
  select * into v_settings from public.tenant_settings where tenant_id = v_tenant;

  v_is_new := p ->> 'staff_id' is null;
  if not v_is_new then
    v_id := (p ->> 'staff_id')::uuid;
    select * into v_old from public.staff_profiles where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.can_see_staff(v_id)) then
      perform app.admin_fail('staff_invalid', 'That staff member is not one you manage.', '42501');
    end if;
    if not v_is_owner and v_id <> v_me and not app.role_assignable_by_caller(v_old.role_id) then
      perform app.admin_fail('not_allowed', 'Only the Owner can edit this person.', '42501');
    end if;
    if v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_profile', 'Change your own details in My profile.', '42501');
    end if;
  end if;

  -- Fields (section 4.2)
  if v_name is null or char_length(v_name) not between 2 and 120 then
    perform app.admin_fail('name_invalid', 'Give a full name of 2 to 120 characters.');
  end if;
  if v_is_new or v_is_owner then
    if v_username is null or v_username !~ '^[a-z0-9.-]{4,30}$' then
      perform app.admin_fail('username_invalid', 'Usernames are 4 to 30 lowercase letters, numbers, dots or dashes.');
    end if;
    if exists (select 1 from public.staff_profiles s where s.username = v_username and s.id is distinct from v_id) then
      perform app.admin_fail('username_taken', 'That username is taken.');
    end if;
  else
    v_username := v_old.username;
  end if;
  -- Stored as +country number (standard 12.4, DL-2641): a number typed without a code takes the company's.
  v_mobile := app.normalise_phone(v_mobile, v_settings.phone_country_code);
  if v_mobile is null or not app.phone_is_valid(v_mobile, v_settings.phone_country_code) then
    perform app.admin_fail('mobile_invalid', 'Give a valid mobile number.');
  end if;
  if v_email is not null
     and (char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') then
    perform app.admin_fail('email_invalid', 'Give a valid email address.');
  end if;
  if v_email is null and v_settings.sign_in_method <> 'password' then
    perform app.admin_fail('email_required', 'This company signs in with an email code, so an email is needed.');
  end if;

  -- Role (section 4.2: OW any; others any role they may give, never their own)
  if v_role is null or not exists (select 1 from public.roles r
                                   where r.id = v_role and r.tenant_id = v_tenant and r.is_active) then
    perform app.admin_fail('role_invalid', 'Choose an active role.');
  end if;
  v_role_changed := v_is_new or v_role is distinct from v_old.role_id;
  if v_role_changed then
    if not v_is_new and v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_role', 'You cannot change your own role.', '42501');
    end if;
    if not app.role_assignable_by_caller(v_role) then
      perform app.admin_fail('role_not_assignable', 'Only the Owner can give this role.', '42501');
    end if;
  end if;

  -- Branches: at least one; a manager adds or removes only branches they see, and keeps the
  -- person's other branches as they are.
  if exists (select 1 from unnest(v_branches) b(id)
             where not exists (select 1 from public.branches x
                               where x.id = b.id and x.tenant_id = v_tenant and x.is_active)) then
    perform app.admin_fail('branch_invalid', 'Choose active branches of this company.');
  end if;
  if not v_is_owner and exists (select 1 from unnest(v_branches) b(id) where not (b.id = any (v_visible))) then
    perform app.admin_fail('branch_invalid', 'You can only give branches you manage.', '42501');
  end if;
  if not v_is_new then
    select coalesce(array_agg(sb.branch_id), '{}') into v_before
    from public.staff_branches sb where sb.staff_id = v_id and sb.is_active;
  else
    v_before := '{}';
  end if;
  v_after := array(
    select distinct x from unnest(
      v_branches
      || case when v_is_owner then '{}'::uuid[]
              else array(select b from unnest(v_before) b where not (b = any (v_visible))) end) x);
  if cardinality(v_after) = 0 then
    perform app.admin_fail('branches_required', 'Choose at least one branch.');
  end if;

  -- Incentive approval: Owner only (section 4.2); a manager's new staff get the defaults.
  if v_approver is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_approver and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('approver_invalid', 'Choose an approver of this company.');
  end if;
  if not v_is_owner then
    if v_is_new then
      v_approval := true;
      v_approver := null;
    else
      v_approval := v_old.is_incentive_approval_needed;
      v_approver := v_old.incentive_approver_staff_id;
    end if;
  end if;

  if v_is_new then
    insert into public.staff_profiles
      (tenant_id, full_name, username, mobile, email, role_id, joined_on,
       is_incentive_approval_needed, incentive_approver_staff_id)
    values
      (v_tenant, v_name, v_username, v_mobile, v_email, v_role, coalesce(v_joined, current_date),
       v_approval, v_approver)
    returning id into v_id;
  else
    update public.staff_profiles
    set full_name = v_name, username = v_username, mobile = v_mobile, email = v_email, role_id = v_role,
        joined_on = coalesce(v_joined, v_old.joined_on), is_incentive_approval_needed = v_approval,
        incentive_approver_staff_id = v_approver
    where id = v_id;
  end if;

  -- Branch toggles: switched on or off, never deleted.
  insert into public.staff_branches (tenant_id, staff_id, branch_id)
  select v_tenant, v_id, b from unnest(v_after) b
  on conflict (staff_id, branch_id) do update set is_active = true
    where public.staff_branches.is_active is distinct from true;
  update public.staff_branches set is_active = false
  where staff_id = v_id and is_active and not (branch_id = any (v_after));

  -- Section 4.7: the person is told when their role or branches change.
  if not v_is_new and (v_role_changed
       or (select coalesce(array_agg(x order by x), '{}') from unnest(v_before) x)
          is distinct from (select coalesce(array_agg(x order by x), '{}') from unnest(v_after) x)) then
    perform app.notify(v_tenant, v_id, 'access.role_changed',
      jsonb_build_object('role', (select r.name from public.roles r where r.id = v_role)),
      'staff_profiles', v_id, '/me');
  end if;
  return jsonb_build_object('staff_id', v_id);
exception
  when unique_violation then
    perform app.admin_fail('username_taken', 'That username is taken.');
end;
$function$;

-- app.admin_save_branch
create or replace function app.admin_save_branch(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant     uuid := app.current_tenant_id();
  v_is_owner   boolean := app.is_owner();
  v_old        public.branches%rowtype;
  v_id         uuid;
  v_is_new     boolean := p ->> 'branch_id' is null;
  v_parent     uuid;
  v_address    text := app.admin_text(p, 'address');
  v_map        text := app.admin_text(p, 'map_link');
  v_pin        text := regexp_replace(coalesce(p ->> 'pin_code', ''), '\s', '', 'g');
  v_phone      text := btrim(coalesce(p ->> 'phone', ''));
  v_review     text := app.admin_text(p, 'google_review_link');
  v_in_charge  uuid := nullif(p ->> 'in_charge_staff_id', '')::uuid;
  v_ws         uuid[] := app.admin_uuid_list(p -> 'workspace_ids');
  v_managers   uuid[] := app.admin_uuid_list(p -> 'manager_ids');
  v_compare    uuid[] := app.admin_uuid_list(p -> 'comparison_manager_ids');
  v_can        text[];
  v_point      record;
  v_active     boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_parent_mgr boolean;
begin
  if app.current_staff_id() is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not v_is_new then
    v_id := (p ->> 'branch_id')::uuid;
    select * into v_old from public.branches where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.manages_branch(v_id)) then
      perform app.admin_fail('not_allowed', 'You cannot edit this branch.', '42501');
    end if;
  elsif not v_is_owner then
    perform app.admin_fail('not_allowed', 'Only the Owner adds branches.', '42501');
  end if;

  -- Fields every editor may change.
  if v_address is null or char_length(v_address) not between 5 and 500 then
    perform app.admin_fail('address_invalid', 'Give the branch address.');
  end if;
  if v_pin !~ '^[0-9]{6}$' then
    perform app.admin_fail('pin_invalid', 'Give a 6-digit pin code.');
  end if;
  -- Stored as +country number (standard 12.4, DL-2641). A landline is allowed, so only the shape is checked.
  v_phone := app.normalise_phone(v_phone, app.tenant_phone_country_code(v_tenant));
  if v_phone is null or not app.is_e164(v_phone) then
    perform app.admin_fail('phone_invalid', 'Give a valid branch phone number.');
  end if;
  if (v_map is not null and (v_map !~ '^https://' or char_length(v_map) > 500))
     or (v_review is not null and (v_review !~ '^https://' or char_length(v_review) > 500)) then
    perform app.admin_fail('link_invalid', 'Links must start with https://.');
  end if;
  select * into v_point from app.admin_point_from_link(v_map);

  if not v_is_owner then
    -- Branch manager: only their fields; the in-charge only as the parent branch's manager.
    if not (p ? 'in_charge_staff_id') then
      v_in_charge := v_old.in_charge_staff_id;
    end if;
    v_parent_mgr := v_old.parent_branch_id is not null and app.manages_branch(v_old.parent_branch_id);
    if v_in_charge is distinct from v_old.in_charge_staff_id then
      if not v_parent_mgr then
        perform app.admin_fail('not_allowed', 'Only the Owner or the parent branch''s manager chooses the in-charge.', '42501');
      end if;
      if v_in_charge is not null and not exists (
           select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant
             and s.status <> 'disabled' and app.can_see_staff(s.id)) then
        perform app.admin_fail('in_charge_invalid', 'Choose an in-charge from your staff.');
      end if;
    end if;
    update public.branches
    set address = v_address, map_link = v_map, pin_code = v_pin, phone = v_phone, google_review_link = v_review,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        in_charge_staff_id = case when v_parent_mgr then v_in_charge else in_charge_staff_id end
    where id = v_id;
    return jsonb_build_object('branch_id', v_id);
  end if;

  -- Owner: everything.
  if app.admin_text(p, 'name') is null or char_length(app.admin_text(p, 'name')) not between 2 and 80 then
    perform app.admin_fail('name_invalid', 'Give a branch name of 2 to 80 characters.');
  end if;
  if app.admin_text(p, 'trade_name') is null or char_length(app.admin_text(p, 'trade_name')) not between 2 and 120 then
    perform app.admin_fail('trade_name_invalid', 'Give the trade name customers see.');
  end if;
  if app.admin_text(p, 'type_label') is null or char_length(app.admin_text(p, 'type_label')) not between 2 and 40 then
    perform app.admin_fail('type_invalid', 'Give a branch type of 2 to 40 characters.');
  end if;
  if exists (select 1 from public.branches b where b.tenant_id = v_tenant
             and lower(b.name) = lower(app.admin_text(p, 'name')) and b.id is distinct from v_id) then
    perform app.admin_fail('name_taken', 'Another branch has that name.');
  end if;

  v_parent := nullif(p ->> 'parent_branch_id', '')::uuid;
  if v_parent is not null and (v_parent = v_id or not exists (
       select 1 from public.branches b where b.id = v_parent and b.tenant_id = v_tenant
         and b.parent_branch_id is null and b.is_active)) then
    perform app.admin_fail('parent_invalid', 'A parent must be an active branch without a parent.');
  end if;
  if v_parent is not null and not v_is_new
     and exists (select 1 from public.branches c where c.parent_branch_id = v_id) then
    perform app.admin_fail('parent_invalid', 'A branch with child branches cannot get a parent.');
  end if;
  if v_parent is null then
    v_in_charge := null;
  end if;

  if exists (select 1 from unnest(v_ws) w(id) where not exists (
       select 1 from public.workspaces x where x.id = w.id and x.tenant_id = v_tenant)) then
    perform app.admin_fail('value_invalid', 'A workspace is not valid.', '22023');
  end if;
  if cardinality(v_ws) = 0 and v_active
     and exists (select 1 from public.workspaces x where x.tenant_id = v_tenant and x.is_active) then
    perform app.admin_fail('workspaces_required', 'Switch on at least one workspace.');
  end if;
  -- Branch managers: staff whose role is Branch Manager or a copy of it (section 4.5).
  if exists (select 1 from unnest(v_managers) m(id) where not exists (
       select 1 from public.staff_profiles s where s.id = m.id and s.tenant_id = v_tenant and s.status <> 'disabled'
         and app.is_branch_manager_role(s.role_id))) then
    perform app.admin_fail('managers_invalid', 'Branch managers must have the Branch Manager role.');
  end if;
  if exists (select 1 from unnest(v_compare) c(id) where not (c.id = any (v_managers))) then
    perform app.admin_fail('managers_invalid', 'Only this branch''s managers can see comparisons.');
  end if;
  if v_in_charge is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('in_charge_invalid', 'Choose an in-charge of this company.');
  end if;
  v_can := coalesce(array(select jsonb_array_elements_text(p -> 'in_charge_can')), '{}');
  if exists (select 1 from unnest(v_can) c where c not in ('cancel_approver', 'completed_editor', 'cash_receiver', 'day_closer')) then
    perform app.admin_fail('value_invalid', 'A branch in-charge permission is not valid.', '22023');
  end if;
  if v_parent is null then
    v_can := '{}';
  end if;

  if not v_is_new and not v_active and v_old.is_active then
    if exists (select 1 from public.branches c where c.parent_branch_id = v_id and c.is_active) then
      perform app.admin_fail('branch_has_children', 'Switch off its child branches first.');
    end if;
    if not exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.is_active and b.id <> v_id) then
      perform app.admin_fail('last_branch', 'A company needs at least one active branch.');
    end if;
  end if;

  if v_is_new then
    insert into public.branches
      (tenant_id, name, trade_name, type_label, parent_branch_id, address, map_link, latitude, longitude,
       pin_code, phone, google_review_link, in_charge_staff_id, is_in_charge_cancel_approver,
       is_in_charge_completed_editor, is_in_charge_cash_receiver, is_in_charge_day_closer, is_active)
    values
      (v_tenant, app.admin_text(p, 'name'), app.admin_text(p, 'trade_name'), app.admin_text(p, 'type_label'),
       v_parent, v_address, v_map, v_point.latitude, v_point.longitude, v_pin, v_phone, v_review, v_in_charge,
       'cancel_approver' = any (v_can), 'completed_editor' = any (v_can), 'cash_receiver' = any (v_can),
       'day_closer' = any (v_can), v_active)
    returning id into v_id;
  else
    update public.branches
    set name = app.admin_text(p, 'name'), trade_name = app.admin_text(p, 'trade_name'),
        type_label = app.admin_text(p, 'type_label'), parent_branch_id = v_parent, address = v_address,
        map_link = v_map,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        pin_code = v_pin, phone = v_phone, google_review_link = v_review, in_charge_staff_id = v_in_charge,
        is_in_charge_cancel_approver = 'cancel_approver' = any (v_can),
        is_in_charge_completed_editor = 'completed_editor' = any (v_can),
        is_in_charge_cash_receiver = 'cash_receiver' = any (v_can),
        is_in_charge_day_closer = 'day_closer' = any (v_can),
        is_active = v_active
    where id = v_id;
  end if;

  -- Toggle lists: switched on or off, never deleted.
  insert into public.branch_workspaces (tenant_id, branch_id, workspace_id)
  select v_tenant, v_id, w from unnest(v_ws) w
  on conflict (branch_id, workspace_id) do update set is_enabled = true
    where public.branch_workspaces.is_enabled is distinct from true;
  update public.branch_workspaces set is_enabled = false
  where branch_id = v_id and is_enabled and not (workspace_id = any (v_ws));

  insert into public.branch_managers (tenant_id, branch_id, staff_id, may_see_comparisons)
  select v_tenant, v_id, m, m = any (v_compare) from unnest(v_managers) m
  on conflict (branch_id, staff_id) do update
    set is_active = true, may_see_comparisons = excluded.may_see_comparisons
    where public.branch_managers.is_active is distinct from true
       or public.branch_managers.may_see_comparisons is distinct from excluded.may_see_comparisons;
  update public.branch_managers set is_active = false
  where branch_id = v_id and is_active and not (staff_id = any (v_managers));

  return jsonb_build_object('branch_id', v_id);
end;
$function$;

-- app.customers_do_change_mobile
create or replace function app.customers_do_change_mobile(p_customer_id uuid, p_new_mobile text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, coalesce(p_reason, ''));
  v_old    public.customers;
  v_new    text;
  v_other  uuid;
begin
  select * into v_old from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id for update;
  if v_old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  v_new := app.normalise_phone(p_new_mobile, app.tenant_phone_country_code(v_tenant));
  if v_new is null or not app.is_e164(v_new) then
    raise exception 'Enter a valid mobile number.' using errcode = '23514';
  end if;
  if v_new = v_old.mobile then
    raise exception 'This is already the customer''s mobile.' using errcode = '23514';
  end if;
  select c.id into v_other from public.customers c where c.tenant_id = v_tenant and c.mobile = v_new;
  if v_other is not null then
    raise exception 'This mobile belongs to another customer.'
      using errcode = '23505', hint = app.resolve_merged_customer(v_tenant, v_other)::text;
  end if;

  update public.customers set mobile = v_new where tenant_id = v_tenant and id = p_customer_id;

  perform app.log_activity(v_tenant, 'customers.customer.mobile_changed', 'customers', p_customer_id, null,
    jsonb_build_object('mobile', app.mask_phone(v_old.mobile)),
    jsonb_build_object('mobile', app.mask_phone(v_new), 'reason', btrim(p_reason)));
end;
$function$;

-- app.smsopt_new_mobile
create or replace function app.smsopt_new_mobile(p_customer_id uuid, p_new_mobile text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, null);
  v_old    public.customers;
  v_new    text;
  v_other  uuid;
begin
  select * into v_old from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id;
  if v_old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  v_new := app.normalise_phone(p_new_mobile, app.tenant_phone_country_code(v_tenant));
  if v_new is null or not app.is_e164(v_new) then
    raise exception 'Enter a valid mobile number.' using errcode = '23514';
  end if;
  if v_new = v_old.mobile then
    raise exception 'This is already the customer''s mobile.' using errcode = '23514';
  end if;
  select c.id into v_other from public.customers c where c.tenant_id = v_tenant and c.mobile = v_new;
  if v_other is not null then
    raise exception 'This mobile belongs to another customer.'
      using errcode = '23505', hint = app.resolve_merged_customer(v_tenant, v_other)::text;
  end if;
  return v_new;
end;
$function$;

-- app.leads_mobile
create or replace function app.leads_mobile(p_tenant_id uuid, p_mobile text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_cc     text := app.tenant_phone_country_code(p_tenant_id);
  v_mobile text := app.normalise_phone(p_mobile, v_cc);
begin
  if v_mobile is null or not app.is_e164(v_mobile) or not app.phone_is_valid(v_mobile, v_cc) then
    return null;
  end if;
  return v_mobile;
end;
$function$;

-- app.leads_import
create or replace function app.leads_import(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_branch   uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_owners   uuid[];
  v_n        integer;
  v_source   text := coalesce(nullif(p ->> 'source', ''), 'import');
  v_campaign text := coalesce(app.leads_text(p, 'campaign_name', 120), left(app.leads_text(p, 'file_name', 255), 120));
  v_ws       uuid := nullif(p ->> 'workspace_id', '')::uuid;
  -- A large file arrives in parts (DL-611): the later parts carry the first part's batch and how
  -- many leads the earlier parts made, so one file stays one batch and the round-robin continues.
  v_batch    uuid := coalesce(nullif(p ->> 'batch_id', '')::uuid, gen_random_uuid());
  v_offset   integer := coalesce(nullif(p ->> 'rr_offset', '')::integer, 0);
  v_cc       text;
  v_rows     integer := jsonb_array_length(coalesce(p -> 'rows', '[]'));
  v_invalid  jsonb;
  v_skipped  jsonb;
  v_created  integer;
  v_merged   integer;
  v_raced    integer;
  v_checked  jsonb;
  v_merged_rows jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if v_branch is null or not (v_branch = any (app.leads_manage_branch_ids())) then
    perform app.jobs_fail('not_allowed', 'You cannot import leads into this branch.', '42501');
  end if;
  if v_rows = 0 then
    perform app.jobs_fail('rows_required', 'The file has no rows.');
  end if;
  if v_rows > 5000 then
    perform app.jobs_fail('too_many_rows', 'A file can have up to 5,000 rows.');
  end if;
  if v_offset < 0 or v_offset > 5000 then
    perform app.jobs_fail('value_invalid', 'A value is not valid.');
  end if;
  -- A batch belongs to one person and one branch: a later part cannot join someone else's import.
  if exists (select 1 from public.leads l
             where l.tenant_id = v_caller.tenant_id and l.import_batch_id = v_batch
               and (l.created_by is distinct from v_caller.staff_id or l.branch_id <> v_branch)) then
    perform app.jobs_fail('value_invalid', 'A value is not valid.');
  end if;
  -- The chosen staff in the order they were chosen (round-robin follows it), each once.
  select coalesce(array_agg(o.id order by o.first_at), '{}') into v_owners
  from (select x.v::uuid as id, min(x.n) as first_at
        from jsonb_array_elements_text(coalesce(p -> 'owner_staff_ids', '[]')) with ordinality as x(v, n)
        group by x.v::uuid) o;
  v_n := cardinality(v_owners);
  if v_n = 0 or v_n > 50 then
    perform app.jobs_fail('owner_invalid', 'Choose who will call these leads.');
  end if;
  if exists (select 1 from unnest(v_owners) o where not app.leads_owner_ok(v_caller.tenant_id, v_branch, o)) then
    perform app.jobs_fail('owner_invalid', 'Choose people who work leads in this branch.');
  end if;
  if v_source not in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other') then
    perform app.jobs_fail('source_invalid', 'Choose where the leads came from.');
  end if;
  if v_ws is not null and not exists (select 1 from public.workspaces w
                                      where w.tenant_id = v_caller.tenant_id and w.id = v_ws and w.is_active) then
    perform app.jobs_fail('workspace_invalid', 'Choose one of the company''s workspaces.');
  end if;
  v_cc := app.tenant_phone_country_code(v_caller.tenant_id);

  -- Every row checked (no temporary tables: the rows travel as jsonb between the steps).
  select coalesce(jsonb_agg(jsonb_build_object(
           'ord', r.ord, 'row', coalesce(nullif(r.v ->> 'row', '')::integer, r.ord::integer + 1),
           'mobile', m.mobile, 'name', x.name, 'area_text', x.area_text, 'pin_code', x.pin_code, 'notes', x.notes,
           'problem', case
             when m.mobile is null or not app.is_e164(m.mobile) or not app.phone_is_valid(m.mobile, v_cc) then 'mobile_invalid'
             when char_length(x.name) > 120 or char_length(x.area_text) > 120 then 'text_too_long'
             when char_length(x.notes) > 2000 then 'text_too_long'
             when x.pin_code !~ '^[0-9A-Za-z -]{3,10}$' then 'pin_invalid'
           end) order by r.ord), '[]')
  into v_checked
  from jsonb_array_elements(p -> 'rows') with ordinality as r(v, ord)
  cross join lateral (select nullif(btrim(r.v ->> 'name'), '') as name,
                             nullif(btrim(r.v ->> 'area_text'), '') as area_text,
                             nullif(btrim(r.v ->> 'pin_code'), '') as pin_code,
                             nullif(btrim(r.v ->> 'notes'), '') as notes) x
  cross join lateral (select app.normalise_phone(r.v ->> 'mobile', v_cc) as mobile) m;

  select coalesce(jsonb_agg(jsonb_build_object('row', c ->> 'row', 'mobile', c ->> 'mobile', 'problem', c ->> 'problem')
                            order by (c ->> 'ord')::integer), '[]')
  into v_invalid from jsonb_array_elements(v_checked) c where c ->> 'problem' is not null;

  -- One lead per mobile: the first row, with empty fields filled from the later rows.
  select coalesce(jsonb_agg(g order by (g ->> 'ord')::integer), '[]') into v_merged_rows
  from (
    select jsonb_build_object(
             'ord', min(c.ord), 'row', (array_agg(c."row" order by c.ord))[1], 'mobile', c.mobile,
             'name', (array_agg(c.name order by c.ord) filter (where c.name is not null))[1],
             'area_text', (array_agg(c.area_text order by c.ord) filter (where c.area_text is not null))[1],
             'pin_code', (array_agg(c.pin_code order by c.ord) filter (where c.pin_code is not null))[1],
             'notes', (array_agg(c.notes order by c.ord) filter (where c.notes is not null))[1],
             'n', count(*),
             'is_existing', exists (select 1 from public.leads l where l.tenant_id = v_caller.tenant_id
                                    and l.mobile = c.mobile and l.status in ('new', 'follow_up'))) as g
    from jsonb_to_recordset(v_checked) as c(ord integer, "row" integer, mobile text, name text, area_text text,
                                           pin_code text, notes text, problem text)
    where c.problem is null
    group by c.mobile
  ) grouped;

  select coalesce(sum((g ->> 'n')::integer - 1), 0) into v_merged from jsonb_array_elements(v_merged_rows) g;
  select coalesce(jsonb_agg(jsonb_build_object('row', (g ->> 'row')::integer, 'mobile', g ->> 'mobile')
                            order by (g ->> 'ord')::integer), '[]')
  into v_skipped from jsonb_array_elements(v_merged_rows) g where (g ->> 'is_existing')::boolean;

  with ordered as (
    select m.*, row_number() over (order by m.ord) - 1 as k
    from jsonb_to_recordset(v_merged_rows) as m(ord integer, mobile text, name text, area_text text, pin_code text,
                                                notes text, is_existing boolean)
    where not m.is_existing
  ),
  ins as (
    insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                              interested_workspace_id, source, campaign_name, next_call_at, notes, customer_id,
                              import_batch_id, created_by)
    select v_caller.tenant_id, v_branch, v_owners[((o.k + v_offset) % v_n) + 1], o.mobile, o.name, o.area_text, o.pin_code,
           v_ws, v_source, v_campaign, now(), o.notes,
           (select c.id from public.customers c
            where c.tenant_id = v_caller.tenant_id and c.mobile = o.mobile and c.status = 'active'),
           v_batch, v_caller.staff_id
    from ordered o
    order by o.ord
    on conflict (tenant_id, mobile) where status in ('new', 'follow_up') do nothing
    returning 1
  )
  select count(*) into v_created from ins;

  -- Someone added the same mobile as a lead at the same moment: counted as skipped.
  v_raced := (select count(*) from jsonb_array_elements(v_merged_rows) g where not (g ->> 'is_existing')::boolean)
             - v_created;

  return jsonb_build_object('batch_id', v_batch, 'created', v_created, 'merged', v_merged,
                            'skipped', v_skipped, 'skipped_at_same_time', v_raced, 'invalid', v_invalid);
end;
$function$;

-- public.booking_send_code
create or replace function public.booking_send_code(p_code text, p_ip inet, p_mobile text, p_request_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_link   public.booking_links;
  v_mobile text;
  v_to     text;
  v_sms    jsonb;
  v_hint   text;
begin
  v_link := app.booking_link_for(p_code, p_ip);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if not app.booking_link_open(v_link) then
    return jsonb_build_object('state', 'off');
  end if;
  if p_request_key is null then
    return jsonb_build_object('state', 'invalid');
  end if;
  if app.booking_count('send', p_ip, null, interval '1 hour') >= 5 then
    return jsonb_build_object('state', 'busy');
  end if;
  if app.booking_count('send', null, v_link.id, interval '1 day') >= 200 then
    return jsonb_build_object('state', 'call_branch');
  end if;
  v_mobile := app.normalise_phone(p_mobile, app.tenant_phone_country_code(v_link.tenant_id));
  if v_mobile is null or not app.is_e164(v_mobile) then
    return jsonb_build_object('state', 'mobile_invalid');
  end if;
  if app.booking_requests_today(v_link.tenant_id, v_mobile) >= v_link.daily_limit_per_mobile then
    return jsonb_build_object('state', 'limit_reached');
  end if;
  if not app.sms_can_send(v_link.tenant_id, 'otp_booking') then
    return jsonb_build_object('state', 'call_branch');
  end if;
  -- At most 6 booking codes a day to one number, from any address (review B2 of PR 71). The number in
  -- the gateway's form; one that cannot get an SMS is answered as not valid (review B3).
  begin
    v_to := app.sms_to_mobile(v_link.tenant_id, v_mobile);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    return jsonb_build_object('state', case when v_hint = 'sms_mobile_invalid' then 'mobile_invalid' else 'call_branch' end);
  end;
  if (select count(*) from public.sms_otps o
      where o.tenant_id = v_link.tenant_id and o.purpose = 'booking' and o.mobile = v_to
        and o.created_at > now() - interval '1 day') >= 6 then
    return jsonb_build_object('state', 'call_branch');
  end if;

  perform app.booking_note('send', p_ip, v_link.id);
  begin
    v_sms := app.sms_otp_start(v_link.tenant_id, 'booking', v_mobile, p_request_key, v_link.branch_id);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    return jsonb_build_object('state', case
      when v_hint in ('otp_too_many', 'otp_wait') then 'wait'
      when v_hint = 'sms_mobile_invalid' then 'mobile_invalid'
      else 'call_branch' end);
  end;
  return v_sms || jsonb_build_object('state', 'sent');
end;
$function$;

-- app.jobs_customer_for_entry
create or replace function app.jobs_customer_for_entry(p_tenant_id uuid, p_mobile text, p_is_number_pending boolean, p_name text, p_source text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_cc     text := app.tenant_phone_country_code(p_tenant_id);
  v_mobile text;
  v_id     uuid;
begin
  if not p_is_number_pending then
    v_mobile := app.normalise_phone(p_mobile, v_cc);
    if v_mobile is null or not app.is_e164(v_mobile)
       or (regexp_replace(coalesce(v_cc, ''), '[^0-9]', '', 'g') = '91' and v_mobile like '+91%' and v_mobile !~ '^\+91[0-9]{10}$') then
      perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
    end if;
    select c.id into v_id from public.customers c where c.tenant_id = p_tenant_id and c.mobile = v_mobile;
    if v_id is not null then
      v_id := app.resolve_merged_customer(p_tenant_id, v_id);
      if app.customer_status(p_tenant_id, v_id) <> 'active' then
        perform app.jobs_fail('customer_removed', 'This customer was removed. Use another number.');
      end if;
      return v_id;
    end if;
  end if;
  if nullif(btrim(p_name), '') is null then
    perform app.jobs_fail('name_required', 'Enter the customer''s name.');
  end if;
  begin
    insert into public.customers (tenant_id, mobile, name, source, created_by)
    values (p_tenant_id, v_mobile, btrim(p_name),
            case when p_source in ('walk_in', 'phone', 'whatsapp') then p_source else 'other' end,
            app.current_staff_id())
    returning id into v_id;
  exception when unique_violation then
    -- Someone saved the same new mobile at the same moment: use the customer they added.
    select c.id into v_id from public.customers c where c.tenant_id = p_tenant_id and c.mobile = v_mobile;
    if v_mobile is null or v_id is null then
      raise;
    end if;
    v_id := app.resolve_merged_customer(p_tenant_id, v_id);
  end;
  return v_id;
end;
$function$;

-- public.set_job_mobile
create or replace function public.set_job_mobile(p_job_id uuid, p_mobile text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_job      public.jobs;
  v_cc       text;
  v_mobile   text;
  v_existing uuid;
  v_target   uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not v_job.is_number_pending then
    perform app.jobs_fail('not_number_pending', 'This job already has a mobile number.');
  end if;
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  v_cc := app.tenant_phone_country_code(v_job.tenant_id);
  v_mobile := app.normalise_phone(p_mobile, v_cc);
  if v_mobile is null or not app.is_e164(v_mobile)
     or (regexp_replace(coalesce(v_cc, ''), '[^0-9]', '', 'g') = '91' and v_mobile like '+91%' and v_mobile !~ '^\+91[0-9]{10}$') then
    perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
  end if;
  select c.id into v_existing from public.customers c where c.tenant_id = v_job.tenant_id and c.mobile = v_mobile;
  if v_existing is not null then
    v_target := app.resolve_merged_customer(v_job.tenant_id, v_existing);
    if app.customer_status(v_job.tenant_id, v_target) <> 'active' then
      perform app.jobs_fail('customer_removed', 'This number belongs to a removed customer.');
    end if;
    -- The job's address belonged to the walk-in record; it is kept only if it is the same customer.
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = case when v_target = customer_id then address_id end
    where id = v_job.id;
  else
    v_target := v_job.customer_id;
    if (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_target) is not null then
      perform app.jobs_fail('not_number_pending', 'This customer already has a mobile number.');
    end if;
    update public.customers set mobile = v_mobile where tenant_id = v_job.tenant_id and id = v_target;
    update public.jobs set is_number_pending = false where id = v_job.id;
  end if;
  -- The other jobs of the same trip were for the same walk-in: they get the number too.
  if v_job.trip_id is not null then
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = case when v_target = customer_id then address_id end
    where tenant_id = v_job.tenant_id and trip_id = v_job.trip_id and id <> v_job.id
      and customer_id = v_job.customer_id and is_number_pending and cancelled_at is null;
  end if;
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$function$;

-- app.pay_later_open_reminder
create or replace function app.pay_later_open_reminder(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_customer uuid;
  v_cust     public.customers;
  v_wallet   public.wallets;
  v_job      public.jobs;
  v_tpl      public.message_templates;
  v_values   jsonb;
  v_currency text;
  v_amount   text;
  v_fill     jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.can_read_wallets(), false) then
    perform app.jobs_fail('not_allowed', 'You cannot see Pay Later balances.', '42501');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  select * into v_cust from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_customer;
  if v_cust.mobile is null then
    perform app.jobs_fail('no_mobile', 'This customer has no mobile number.');
  end if;
  select * into v_wallet from public.wallets w
  where w.tenant_id = v_caller.tenant_id and w.customer_id = v_customer
  for update;
  if v_wallet.id is null or v_wallet.pay_later_balance_amount <= 0 then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;
  v_job := app.pay_later_anchor_job(v_caller.tenant_id, v_customer);
  select ts.currency_code into v_currency from public.tenant_settings ts where ts.tenant_id = v_caller.tenant_id;
  v_amount := case when coalesce(v_currency, 'INR') = 'INR'
                   then '₹' || to_char(v_wallet.pay_later_balance_amount, 'FM9,99,99,99,99,990.00')
                   else v_currency || ' ' || to_char(v_wallet.pay_later_balance_amount, 'FM999,999,999,990.00') end;
  if v_job.id is not null then
    select * into v_tpl from public.message_templates t
    where t.tenant_id = v_caller.tenant_id and t.workspace_id = v_job.workspace_id
      and t.when_used = 'pay_later_reminder' and t.is_active;
    v_values := app.msg_values(v_job) || jsonb_build_object('amount due', v_amount);
  end if;
  v_fill := case when v_tpl.id is null then jsonb_build_object('text', null, 'empty', '[]'::jsonb)
                 else app.msg_fill(v_tpl.message_text, v_values) end;
  update public.wallets set last_reminder_at = now(), last_reminder_by = v_caller.staff_id where id = v_wallet.id;
  return v_fill || jsonb_build_object(
    'number', ltrim(v_cust.mobile, '+'),
    'customer_name', coalesce(v_cust.name, ''),
    'amount', v_amount,
    'trade_name', coalesce((select b.trade_name from public.branches b
                            where b.tenant_id = v_caller.tenant_id and b.id = v_job.branch_id), ''),
    'template_name', v_tpl.name);
end;
$function$;

-- app.field_issue_tracking_link
create or replace function app.field_issue_tracking_link(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job      public.jobs;
  v_settings public.tenant_settings;
  v_token    text;
  v_customer public.customers;
  v_branch   public.branches;
  v_template text;
  v_staff    public.staff_profiles;
  v_vehicle  text;
  v_cc       text;
  v_now      timestamp;
begin
  v_job := app.jobs_load(p_job_id);
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not (app.field_can_dispatch(v_job) or (app.field_on_team(v_job) and v_settings.is_contact_sharing_on)) then
    perform app.jobs_fail('not_allowed', 'You cannot send the tracking link for this job.', '42501');
  end if;
  if v_job.external_driver_id is not null then
    perform app.jobs_fail('external_driver', 'Orders with an external driver have no tracking link.');
  end if;
  if not app.field_link_allowed(v_job) then
    perform app.jobs_fail('link_not_ready', 'The link is ready once this order is dispatched on its own or started.');
  end if;

  update public.tracking_links set revoked_at = now(), revoked_by = app.current_staff_id()
  where tenant_id = v_job.tenant_id and job_id = v_job.id and revoked_at is null;
  -- 32 random bytes: a 43-character code (standard v4.1 section 1.6, DL-2500).
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '12 hours');

  select * into v_customer from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select * into v_staff from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = app.field_tracked_staff(v_job);
  select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  select t.message_text into v_template from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'dispatched_tracking' and t.is_active;
  v_cc := regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g');
  v_now := now() at time zone v_settings.time_zone;

  return jsonb_build_object(
    'token', v_token,
    'whatsapp_number', case when v_customer.mobile is not null then ltrim(v_customer.mobile, '+') end,
    'message', case when v_template is null then null else
      replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(v_template,
        '{customer name}', coalesce(v_customer.name, '')),
        '{customer label}', v_settings.customer_label_singular),
        '{job number}', v_job.job_number),
        '{staff name}', coalesce(v_staff.full_name, '')),
        '{driver name}', coalesce(v_staff.full_name, '')),
        -- The driver's own number only when the company shares contacts; otherwise the branch's.
        '{driver phone}', coalesce(case when v_settings.is_contact_sharing_on then v_staff.mobile end, v_branch.phone, '')),
        '{vehicle number}', coalesce(v_vehicle, '')),
        '{branch trade name}', v_branch.trade_name),
        '{branch phone}', coalesce(v_branch.phone, '')),
        '{workspace}', (select w.display_name from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id)),
        '{date}', to_char(v_now, 'FMDD Mon YYYY')),
        '{time}', to_char(v_now, 'FMHH12:MI AM'))
    end);
end;
$function$;

-- app.msg_whatsapp_number
create or replace function app.msg_whatsapp_number(p_job jobs)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select ltrim(c.mobile, '+')
  from public.customers c where c.tenant_id = p_job.tenant_id and c.id = p_job.customer_id and c.mobile is not null
$function$;

-- app.sms_to_mobile
create or replace function app.sms_to_mobile(p_tenant_id uuid, p_mobile text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cc     text := app.sms_country_code(p_tenant_id);
  v_mobile text := app.normalise_phone(p_mobile, '+' || app.sms_country_code(p_tenant_id));
begin
  if not app.sms_country_served(p_tenant_id) then
    perform app.admin_fail('sms_country_unsupported', 'SMS cannot be sent to numbers in this country.');
  end if;
  -- Only numbers of the company's own country, in its mobile shape, can get an SMS (DL-2645).
  if v_cc = '' or coalesce(v_mobile, '') !~ ('^\+' || v_cc || '[6-9][0-9]{9}$') then
    perform app.admin_fail('sms_mobile_invalid', 'This mobile number cannot get an SMS.');
  end if;
  return v_mobile;
end;
$function$;

-- public.find_customers
create or replace function public.find_customers(p_query text DEFAULT NULL::text, p_branch_id uuid DEFAULT NULL::uuid, p_flag_type_id uuid DEFAULT NULL::uuid, p_last_job text DEFAULT 'any'::text, p_sort text DEFAULT 'recent'::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, name text, mobile text, alternate_phone text, status text, merged_into_customer_id uuid, preferred_branch_id uuid, last_job_at timestamp with time zone, created_at timestamp with time zone, default_address text, default_pin_code text, flags jsonb, total_count bigint)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_q      text := nullif(btrim(coalesce(p_query, '')), '');
  v_digits text;
  v_typed  text;
  v_like   text;
  v_is_phone boolean;
begin
  if v_tenant is null then
    return;
  end if;
  if p_last_job not in ('any', '7d', '30d', '90d', 'over_90d', 'never') then
    raise exception 'Unknown last job filter.' using errcode = '22023';
  end if;
  if p_sort not in ('recent', 'name', 'last_job') then
    raise exception 'Unknown sort.' using errcode = '22023';
  end if;
  v_is_phone := v_q is not null and v_q ~ '^[+0-9 ()-]+$';
  if v_is_phone then
    -- Numbers are stored as +country number (DL-2641): what was typed is matched from the start of
    -- the national part, or as a whole number when it starts with + or 00. The PIN code match uses
    -- the digits as typed.
    v_typed := regexp_replace(v_q, '[^0-9]', '', 'g');
    v_digits := app.normalise_phone(v_q, app.tenant_phone_country_code(v_tenant));
    if char_length(v_typed) < 3 then
      return;
    end if;
  elsif v_q is not null then
    if char_length(v_q) < 2 then
      return;
    end if;
    v_like := '%' || replace(replace(replace(lower(v_q), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return query
  with matched as (
    select c.*
    from public.customers c
    where c.tenant_id = v_tenant
      and c.status <> 'anonymised'
      and (v_q is null
           or (v_is_phone and (c.mobile like v_digits || '%' or c.alternate_phone like v_digits || '%'
                               or (char_length(v_typed) = 6 and exists (
                                     select 1 from public.customer_addresses a
                                     where a.tenant_id = c.tenant_id and a.customer_id = c.id
                                       and a.pin_code = v_typed and a.deleted_at is null and a.erased_at is null))))
           or (not v_is_phone and lower(c.name) like v_like))
      and (p_branch_id is null or c.preferred_branch_id = p_branch_id)
      and (p_flag_type_id is null or exists (
             select 1 from public.customer_flags f
             where f.tenant_id = c.tenant_id and f.customer_id = c.id
               and f.flag_type_id = p_flag_type_id and f.removed_at is null))
      and case p_last_job
            when 'any' then true
            when '7d' then c.last_job_at >= now() - interval '7 days'
            when '30d' then c.last_job_at >= now() - interval '30 days'
            when '90d' then c.last_job_at >= now() - interval '90 days'
            when 'over_90d' then c.last_job_at < now() - interval '90 days'
            when 'never' then c.last_job_at is null
          end
  )
  select m.id, m.name, m.mobile, m.alternate_phone, m.status, m.merged_into_customer_id, m.preferred_branch_id,
         m.last_job_at, m.created_at,
         da.address_text, da.pin_code,
         coalesce((select jsonb_agg(jsonb_build_object('flag_type_id', f.flag_type_id, 'name', ft.name, 'tone', ft.tone)
                                    order by ft.sort_order, ft.name)
                   from public.customer_flags f
                   join public.flag_types ft on ft.tenant_id = f.tenant_id and ft.id = f.flag_type_id
                   where f.tenant_id = m.tenant_id and f.customer_id = m.id and f.removed_at is null), '[]'::jsonb),
         count(*) over ()
  from matched m
  left join lateral (
    select a.address_text, a.pin_code from public.customer_addresses a
    where a.tenant_id = m.tenant_id and a.customer_id = m.id and a.is_default
    limit 1
  ) da on true
  order by
    (m.status = 'active') desc,
    case when v_is_phone and m.mobile = v_digits then 0 else 1 end,
    case when p_sort = 'name' then lower(m.name) end,
    case when p_sort = 'last_job' then m.last_job_at end desc nulls last,
    case when p_sort = 'recent' then m.created_at end desc,
    m.id
  limit least(greatest(coalesce(p_limit, 50), 1), 200)
  offset greatest(coalesce(p_offset, 0), 0);
end;
$function$;

-- public.platform_onboard_tenant
create or replace function public.platform_onboard_tenant(p_session_id uuid, p_ip inet, p_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me        uuid;
  v_req       uuid;
  v_tenant    uuid;
  v_legal     text := btrim(coalesce(p_values ->> 'legal_name', ''));
  v_display   text := nullif(btrim(coalesce(p_values ->> 'display_name', '')), '');
  v_currency  text := upper(btrim(coalesce(p_values ->> 'currency_code', '')));
  v_tz        text := btrim(coalesce(p_values ->> 'time_zone', ''));
  v_phone     text := btrim(coalesce(p_values ->> 'phone_country_code', ''));
  v_cycle     text := coalesce(p_values ->> 'billing_cycle', 'monthly');
  v_owner     text := btrim(coalesce(p_values ->> 'owner_name', ''));
  v_mobile    text := btrim(coalesce(p_values ->> 'owner_mobile', ''));
  v_email     text := lower(btrim(coalesce(p_values ->> 'owner_email', '')));
  v_plan      public.plans%rowtype;
  v_branches  integer;
  v_paid      date;
  v_addon     boolean;
  v_role      uuid;
  v_staff     uuid;
  v_token     text := app.auth_new_token();
  v_expires   timestamptz := now() + interval '24 hours';
begin
  v_me := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can onboard a company.' using errcode = '42501';
  end if;

  begin
    v_req := (p_values ->> 'request_key')::uuid;
    v_branches := (p_values ->> 'allowed_branches')::integer;
    v_paid := (p_values ->> 'paid_until')::date;
    v_addon := coalesce((p_values ->> 'appointments')::boolean, false);
  exception when others then
    return jsonb_build_object('outcome', 'invalid');
  end;
  if v_req is null then return jsonb_build_object('outcome', 'invalid'); end if;
  -- A double tap: the same company, and no second link (the first one was shown).
  select o.tenant_id into v_tenant from app.p4_onboardings o where o.request_key = v_req;
  if found then return jsonb_build_object('outcome', 'ok', 'tenant_id', v_tenant, 'repeat', true); end if;

  select * into v_plan from public.plans where plan_key = coalesce(p_values ->> 'plan_key', 'core');
  if not found or not v_plan.is_active then return jsonb_build_object('outcome', 'plan'); end if;
  v_branches := coalesce(v_branches, v_plan.branches_included);
  if char_length(v_legal) not between 2 and 160 or char_length(coalesce(v_display, v_legal)) not between 2 and 160 then
    return jsonb_build_object('outcome', 'name');
  end if;
  if v_currency !~ '^[A-Z]{3}$' or v_phone !~ '^\+[0-9]{1,4}$'
     or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = v_tz) then
    return jsonb_build_object('outcome', 'region');
  end if;
  if v_cycle not in ('monthly', 'yearly') then return jsonb_build_object('outcome', 'invalid'); end if;
  if v_branches is null or v_branches < 1 or v_branches > 1000 then return jsonb_build_object('outcome', 'branches'); end if;
  -- Never in the past in the company's own time zone, or the hourly run would make it read-only at
  -- once (review nit).
  if v_paid is null or v_paid < (now() at time zone v_tz)::date then
    return jsonb_build_object('outcome', 'paid_until');
  end if;
  if char_length(v_owner) not between 2 and 120 then return jsonb_build_object('outcome', 'owner_name'); end if;
  v_mobile := app.normalise_phone(v_mobile, v_phone);
  if v_mobile is null or not app.phone_is_valid(v_mobile, v_phone) then return jsonb_build_object('outcome', 'owner_mobile'); end if;
  if char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('outcome', 'owner_email');
  end if;

  v_tenant := gen_random_uuid();
  perform app.create_tenant(v_tenant, v_legal, coalesce(v_display, v_legal), v_currency, v_tz, v_phone);
  insert into app.p4_onboardings (request_key, tenant_id) values (v_req, v_tenant);

  -- The tenant triggers gave it the sandbox defaults (Full, 1000 branches); set what was chosen.
  update public.tenant_subscriptions set plan_id = v_plan.id, billing_cycle = v_cycle,
    allowed_branches = v_branches, paid_until = v_paid, has_appointments_addon = v_addon,
    updated_by_user_id = v_me, updated_at = now()
  where tenant_id = v_tenant;
  insert into public.tenant_setup (tenant_id) values (v_tenant)
  on conflict (tenant_id) do update set finished_at = null, done_steps = '{}', skipped_steps = '{}';

  select r.id into v_role from public.roles r where r.tenant_id = v_tenant and r.base_key = 'owner' and r.is_built_in;
  insert into public.staff_profiles (tenant_id, full_name, username, mobile, email, role_id)
  values (v_tenant, v_owner, 'owner-' || substr(replace(v_tenant::text, '-', ''), 1, 12), v_mobile, v_email, v_role)
  returning id into v_staff;

  insert into app_auth.one_time_links
    (tenant_id, staff_id, purpose, token_hash, issued_by_user_id, issued_by_kind, expires_at, login_email)
  values
    (v_tenant, v_staff, 'owner_setup', app.auth_hash_token(v_token), v_me, 'super_admin', v_expires,
     app.auth_new_login_email('staff'));

  perform app.log_platform_activity('platform.tenant.onboarded', 'tenants', v_tenant, null,
    jsonb_build_object('legal_name', v_legal, 'plan_key', v_plan.plan_key, 'billing_cycle', v_cycle,
                       'allowed_branches', v_branches, 'paid_until', v_paid, 'appointments', v_addon,
                       'owner_name', v_owner));
  return jsonb_build_object('outcome', 'ok', 'tenant_id', v_tenant, 'token', v_token, 'expires_at', v_expires,
                            'owner_name', v_owner, 'owner_mobile', v_mobile, 'owner_email', v_email,
                            'company', coalesce(v_display, v_legal), 'phone_country_code', v_phone);
end;
$function$;

-- app.booking_public_view
create or replace function app.booking_public_view(p_link booking_links)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'trade_name', b.trade_name,
    'branch_phone', b.phone,
    -- The phone box on the public page starts with the company's country code (DL-2647).
    'phone_code', (select ts.phone_country_code from public.tenant_settings ts where ts.tenant_id = p_link.tenant_id),
    'booking_ahead_days', p_link.booking_ahead_days,
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
        'id', w.id, 'name', w.display_name, 'type', w.workspace_type,
        'slots', (app.booking_slot_settings(w.tenant_id, p_link.branch_id, w.id)).id is not null,
        'ahead_days', coalesce((app.booking_slot_settings(w.tenant_id, p_link.branch_id, w.id)).booking_ahead_days,
                               p_link.booking_ahead_days)))
      from app.booking_workspaces(p_link) w), '[]'::jsonb),
    'needs_pin', exists (select 1 from public.branch_pincodes p where p.tenant_id = p_link.tenant_id and p.branch_id = p_link.branch_id),
    'sms_ready', app.sms_can_send(p_link.tenant_id, 'otp_booking'),
    'time_zone', (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_link.tenant_id))
  from public.branches b where b.tenant_id = p_link.tenant_id and b.id = p_link.branch_id
$function$;

-- app.demo_refresh
create or replace function app.demo_refresh(p_tenant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '5s'
AS $function$
declare
  v_box       public.demo_sandboxes;
  v_ts        public.tenant_settings;
  v_tz        text;
  v_today     date;
  v_pack      jsonb;
  v_loyalty   public.loyalty_settings;
  v_loy_on    boolean;
  -- The company's own set-up.
  v_branches  uuid[];
  v_owner     uuid;
  v_desk      uuid[];
  v_cashier   uuid[];
  v_manager   uuid[];
  v_field     uuid[];
  v_drivers   uuid[];
  v_office    uuid[];
  v_ext       uuid[];
  v_vehicles  uuid[];
  v_t_own     uuid;
  v_t_vehicle uuid;
  v_t_ext     uuid;
  v_m_cash    public.payment_modes;
  v_m_upi     public.payment_modes;
  v_m_card    public.payment_modes;
  v_m_pl      public.payment_modes;
  v_customers uuid[];
  v_cats      uuid[];
  v_cancelcat uuid[];
  -- Loop state.
  v_n         integer;
  v_i         integer;
  v_d         date;
  v_day       integer;
  v_slot      integer;
  v_key       text;
  v_r         double precision;
  v_r2        double precision;
  v_id        uuid;
  v_job       public.jobs;
  v_ws        record;
  v_branch    uuid;
  v_cust      uuid;
  v_addr      uuid;
  v_stage     record;
  v_plan      text;
  v_staff     uuid;
  v_by        uuid;
  v_at        timestamptz;
  v_amount    numeric;
  v_mode      public.payment_modes;
  v_pay_id    uuid;
  v_is_desk   boolean;
  v_bill_no   text;
  v_count     jsonb := '{}'::jsonb;
  v_jobs_made integer := 0;
  v_days_made integer := 0;
  v_handover  record;
  v_attempt   uuid;
  v_ho        uuid;
  v_link      uuid;
  v_rating    uuid;
  v_cmp       uuid;
  v_names_f   jsonb;
  v_wallet    public.wallets;
  v_names_l   jsonb;
  v_areas     jsonb;
  v_err       text;
  v_bal       numeric;
  v_settled   integer := 0;
  v_field_pay boolean;
  v_sc        double precision := 1;
  v_hodate    date;
  v_counted   boolean;
begin
  select * into v_box from public.demo_sandboxes b where b.tenant_id = p_tenant_id;
  if v_box.tenant_id is null or not v_box.is_on then
    raise exception 'This company is not a demo sandbox.' using errcode = '42501', hint = 'not_a_sandbox';
  end if;
  if app.tenant_status(p_tenant_id) <> 'active' then
    return jsonb_build_object('skipped', 'not_active');
  end if;
  -- One refresh per company at a time.
  perform pg_advisory_xact_lock(hashtextextended('homedesk-demo-refresh|' || p_tenant_id::text, 0));

  select * into v_ts from public.tenant_settings s where s.tenant_id = p_tenant_id;
  v_tz := v_ts.time_zone;
  v_today := (p_now at time zone v_tz)::date;
  v_pack := v_box.pack;
  v_names_f := v_pack -> 'first_names';
  v_names_l := v_pack -> 'last_names';
  v_areas := v_pack -> 'areas';
  select * into v_loyalty from public.loyalty_settings l where l.tenant_id = p_tenant_id;
  v_loy_on := coalesce(v_loyalty.is_loyalty_on, false) and app.module_on(p_tenant_id, 'loyalty');

  -- The company's own branches, people and set-up. Nothing here is fixed to one company.
  select array_agg(b.id order by b.created_at, b.id) into v_branches
  from public.branches b where b.tenant_id = p_tenant_id and b.is_active;
  if coalesce(cardinality(v_branches), 0) = 0 then
    return jsonb_build_object('skipped', 'no_branches');
  end if;
  select sp.id into v_owner from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
  order by sp.created_at, sp.id limit 1;
  select array_agg(sp.id order by sp.id) filter (where r.base_key = 'receptionist'),
         array_agg(sp.id order by sp.id) filter (where r.base_key = 'cashier'),
         array_agg(sp.id order by sp.id) filter (where r.base_key = 'branch_manager'),
         array_agg(sp.id order by sp.id) filter (where r.is_driver),
         array_agg(sp.id order by sp.id) filter (where not r.is_driver and (r.base_key = 'field_staff'
                                                  or exists (select 1 from public.roles r0 where r0.id = r.copied_from_role_id and r0.base_key = 'field_staff'))),
         array_agg(sp.id order by sp.id) filter (where r.base_key in ('owner', 'branch_manager', 'receptionist', 'cashier'))
  into v_desk, v_cashier, v_manager, v_drivers, v_field, v_office
  from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active';
  if v_owner is null then
    return jsonb_build_object('skipped', 'no_owner');
  end if;
  v_desk := coalesce(v_desk, array[v_owner]);
  v_cashier := coalesce(v_cashier, v_manager, array[v_owner]);
  v_manager := coalesce(v_manager, array[v_owner]);
  v_office := coalesce(v_office, array[v_owner]);
  v_field := coalesce(v_field, '{}');
  v_drivers := coalesce(v_drivers, '{}');
  select array_agg(e.id order by e.id) into v_ext from public.external_drivers e where e.tenant_id = p_tenant_id and e.is_active;
  select array_agg(v.id order by v.id) into v_vehicles from public.vehicles v where v.tenant_id = p_tenant_id and v.is_active;
  select t.id into v_t_own from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and not t.needs_driver and not t.is_external order by t.sort_order limit 1;
  select t.id into v_t_vehicle from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and t.needs_driver order by t.sort_order limit 1;
  select t.id into v_t_ext from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and t.is_external order by t.sort_order limit 1;
  select * into v_m_cash from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'cash' and m.is_active and not m.is_locked;
  select * into v_m_upi from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'upi' and m.is_active and not m.is_locked;
  select * into v_m_card from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'card' and m.is_active and not m.is_locked;
  select * into v_m_pl from public.payment_modes m
  where m.tenant_id = p_tenant_id and m.base_key = 'pay_later' and m.is_active and not m.is_locked and v_ts.is_pay_later_on;
  if v_m_cash.id is null then
    return jsonb_build_object('skipped', 'no_cash_mode');
  end if;
  select array_agg(c.id order by c.sort_order, c.id) into v_cats from public.choice_lists c
  where c.tenant_id = p_tenant_id and c.list_key = 'complaint_category' and c.is_active;
  select array_agg(c.id order by c.id) into v_cancelcat from public.job_cancel_categories c
  where c.tenant_id = p_tenant_id and c.is_active;

  -- -------------------------------------------------------------------------
  -- 3a. Customers (once): 60, some with a second address or family members.
  -- -------------------------------------------------------------------------
  for v_i in 1..60 loop
    v_id := app.demo_id(p_tenant_id, 'customer|' || v_i);
    v_r := app.demo_rand(p_tenant_id, 'customer|' || v_i);
    v_branch := app.demo_pick_id(v_branches, app.demo_rand(p_tenant_id, 'customer-branch|' || v_i));
    if not exists (select 1 from public.customers c where c.tenant_id = p_tenant_id and c.id = v_id)
       and not exists (select 1 from public.customers c where c.tenant_id = p_tenant_id
                       and c.mobile = app.normalise_phone('70000' || lpad(v_i::text, 5, '0'), app.tenant_phone_country_code(p_tenant_id))) then
      insert into public.customers (id, tenant_id, mobile, name, gender, preferred_branch_id, source, created_at, created_by)
      values (v_id, p_tenant_id, '70000' || lpad(v_i::text, 5, '0'),
              app.demo_pick(v_names_f, v_r, 'Customer') || ' ' ||
                app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'surname|' || v_i), lpad(v_i::text, 3, '0')),
              (array['male', 'female', 'not_given'])[1 + (v_i % 3)], v_branch,
              (array['phone', 'walk_in', 'whatsapp', 'referral', 'phone'])[1 + (v_i % 5)],
              p_now - make_interval(days => 120 - v_i), app.demo_pick_id(v_desk, v_r));
      insert into public.customer_addresses (id, tenant_id, customer_id, label, address_text, landmark, pin_code, is_default,
                                             created_at, created_by)
      values (app.demo_id(p_tenant_id, 'address|' || v_i), p_tenant_id, v_id, 'home',
              (10 + v_i) || ', ' || app.demo_pick(v_areas, app.demo_rand(p_tenant_id, 'area|' || v_i), 'Main Road'),
              case when v_i % 4 = 0 then 'Near the bus stop' end,
              coalesce((select b.pin_code from public.branches b where b.tenant_id = p_tenant_id and b.id = v_branch
                        and b.pin_code ~ '^[1-9][0-9]{5}$'), '560001'),
              true, p_now - make_interval(days => 120 - v_i), app.demo_pick_id(v_desk, v_r));
      if v_i % 7 = 0 then
        insert into public.customer_addresses (id, tenant_id, customer_id, label, label_text, address_text, pin_code, is_default,
                                               created_at, created_by)
        values (app.demo_id(p_tenant_id, 'address2|' || v_i), p_tenant_id, v_id, 'work', 'Office',
                'Floor ' || (v_i % 5 + 1) || ', ' || app.demo_pick(v_areas, app.demo_rand(p_tenant_id, 'area2|' || v_i), 'Main Road'),
                coalesce((select b.pin_code from public.branches b where b.tenant_id = p_tenant_id and b.id = v_branch
                          and b.pin_code ~ '^[1-9][0-9]{5}$'), '560001'),
                false, p_now - make_interval(days => 100 - v_i), app.demo_pick_id(v_desk, v_r));
      end if;
      if v_i % 4 = 1 then
        insert into public.customer_people (id, tenant_id, customer_id, name, relation, created_at, created_by)
        values (app.demo_id(p_tenant_id, 'person|' || v_i), p_tenant_id, v_id,
                app.demo_pick(v_names_f, app.demo_rand(p_tenant_id, 'person|' || v_i), 'Family member') || ' ' ||
                  app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'surname|' || v_i), ''),
                (array['Mother', 'Father', 'Spouse', 'Child'])[1 + (v_i % 4)],
                p_now - make_interval(days => 110 - v_i), app.demo_pick_id(v_desk, v_r));
      end if;
      if v_i % 10 = 3 then
        update public.customers set is_vip = true, vip_since = p_now - make_interval(days => 30)
        where tenant_id = p_tenant_id and id = v_id;
      end if;
      if v_i % 12 = 5 then
        insert into public.customer_notes (tenant_id, customer_id, body, created_at, created_by)
        values (p_tenant_id, v_id, app.demo_pick(v_pack -> 'customer_notes', v_r, 'Prefers a call before the visit.'),
                p_now - make_interval(days => 20), app.demo_pick_id(v_office, v_r));
      end if;
      if v_i % 15 = 4 then
        insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_at, created_by)
        select p_tenant_id, v_id, f.id, p_now - make_interval(days => 10), v_owner
        from public.flag_types f where f.tenant_id = p_tenant_id and f.is_active
        order by f.sort_order, f.id limit 1;
      end if;
    end if;
  end loop;
  select array_agg(c.id order by c.id) into v_customers from public.customers c
  where c.tenant_id = p_tenant_id and c.status = 'active'
    and c.id in (select app.demo_id(p_tenant_id, 'customer|' || g) from generate_series(1, 60) g);
  if coalesce(cardinality(v_customers), 0) = 0 then
    return jsonb_build_object('skipped', 'no_customers');
  end if;

  -- -------------------------------------------------------------------------
  -- 3b. Leads, calls and announcements (once).
  -- -------------------------------------------------------------------------
  if not exists (select 1 from public.leads l where l.tenant_id = p_tenant_id and l.id = app.demo_id(p_tenant_id, 'lead|1')) then
    for v_i in 1..12 loop
      v_r := app.demo_rand(p_tenant_id, 'lead|' || v_i);
      v_plan := (array['new', 'new', 'follow_up', 'follow_up', 'follow_up', 'closed_not_interested', 'closed_invalid',
                       'closed_existing_customer', 'new', 'follow_up', 'closed_unreachable', 'new'])[v_i];
      v_branch := app.demo_pick_id(v_branches, v_r);
      insert into public.leads (id, tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                                interested_workspace_id, source, campaign_name, status, unanswered_attempts, next_call_at,
                                notes, closed_reason, created_at, created_by)
      values (app.demo_id(p_tenant_id, 'lead|' || v_i), p_tenant_id, v_branch, app.demo_pick_id(v_office, v_r),
              '71000' || lpad(v_i::text, 5, '0'),
              app.demo_pick(v_names_f, app.demo_rand(p_tenant_id, 'leadname|' || v_i), 'Lead') || ' ' ||
                app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'leadsurname|' || v_i), lpad(v_i::text, 2, '0')),
              app.demo_pick(v_areas, v_r, null), null,
              (select bw.workspace_id from public.branch_workspaces bw where bw.tenant_id = p_tenant_id and bw.branch_id = v_branch
               order by bw.workspace_id limit 1),
              (array['campaign', 'walk_in_enquiry', 'referral', 'other', 'import'])[1 + (v_i % 5)],
              case when v_i % 5 = 1 then app.demo_pick(v_pack -> 'campaigns', v_r, 'Season offer') end,
              v_plan, case when v_plan = 'closed_unreachable' then 5 when v_plan = 'follow_up' then 1 else 0 end,
              case when v_plan = 'follow_up' then p_now + make_interval(hours => v_i) end,
              null, case when v_plan = 'closed_not_interested' then 'Not needed now' end,
              p_now - make_interval(days => 15 - v_i), app.demo_pick_id(v_office, v_r));
      if v_plan in ('follow_up', 'closed_not_interested', 'closed_unreachable') then
        insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, next_call_at, reason, request_key, created_at, created_by)
        values (p_tenant_id, v_branch, app.demo_id(p_tenant_id, 'lead|' || v_i),
                case v_plan when 'follow_up' then 'interested_later' when 'closed_not_interested' then 'not_interested' else 'no_answer' end,
                case when v_plan = 'follow_up' then p_now + make_interval(hours => v_i) end,
                case when v_plan = 'closed_not_interested' then 'Not needed now' end,
                app.demo_id(p_tenant_id, 'leadcall|' || v_i), p_now - make_interval(days => 14 - v_i, hours => 2),
                app.demo_pick_id(v_office, v_r));
      end if;
    end loop;

    insert into public.announcements (id, tenant_id, title, message, branch_ids, role_ids, must_acknowledge, show_from, show_until,
                                      created_at, created_by)
    values
      (app.demo_id(p_tenant_id, 'announcement|1'), p_tenant_id,
       app.demo_pick(v_pack -> 'announcements', 0, 'Welcome to the demo company'),
       'This company is filled with demo records every night. Try any screen: nothing here is real.',
       '{}', '{}', false, p_now - interval '1 day', p_now + interval '60 days', p_now - interval '1 day', v_owner),
      (app.demo_id(p_tenant_id, 'announcement|2'), p_tenant_id,
       app.demo_pick(v_pack -> 'announcements', 0.5, 'Cash handover by 8 PM'),
       'Please hand over the cash you collected to the desk before you leave each day.',
       '{}', '{}', true, p_now - interval '2 days', p_now + interval '30 days', p_now - interval '2 days', v_owner)
    on conflict do nothing;
  end if;

  -- -------------------------------------------------------------------------
  -- 3b2. Earlier days' demo orders still open are finished (DL-2539): the invoice, the payment at the
  -- desk, any missing extra field, then Completed. Demo orders left on hold are finished too, so they
  -- do not pile up. Orders the rules still hold (a proof photo, a verification) stay open. Pending
  -- leads have their own nightly auto-cancel. Call-backs whose date has passed are cancelled
  -- ("not reachable"), so the overdue call-back list does not grow by one a day.
  -- -------------------------------------------------------------------------
  for v_job in
    select j.* from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null
      and j.is_deferred and j.call_back_on < v_today
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || r.business_date::text || '|' || g)
                   from public.demo_refresh_days r, generate_series(1, 80) g
                   where r.tenant_id = p_tenant_id and r.business_date < v_today and r.business_date >= v_today - 60)
  loop
    begin
      select j.* into v_job from public.jobs j
      where j.tenant_id = p_tenant_id and j.id = v_job.id and j.completed_at is null and j.cancelled_at is null
        and j.is_deferred and j.call_back_on < v_today
      for no key update skip locked;
      continue when not found;
      v_by := app.demo_pick_id(v_desk, app.demo_rand(p_tenant_id, 'settleby|' || v_job.id));
      update public.jobs
      set stage_id = app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'cancelled'),
          stage_changed_at = p_now, cancelled_at = p_now, cancelled_by = v_by, cancel_reason = 'not_reachable'
      where tenant_id = p_tenant_id and id = v_job.id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
      values (p_tenant_id, v_job.id, v_job.branch_id, 'cancelled', v_job.stage_id,
              app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'cancelled'), 'not_reachable', v_by, p_now);
    exception when others then
      get stacked diagnostics v_err = message_text;
      v_err := left('call-back ' || v_job.job_number || ': ' || v_err, 300);
    end;
  end loop;

  for v_job in
    select j.* from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null
      and not j.is_pending_lead and not j.is_deferred and j.cancel_requested_at is null
      and j.requested_on < v_today
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || r.business_date::text || '|' || g)
                   from public.demo_refresh_days r, generate_series(1, 80) g
                   where r.tenant_id = p_tenant_id and r.business_date < v_today and r.business_date >= v_today - 60)
    order by j.created_at
  loop
    begin
      -- The same filter again under the lock: a person may have changed the order since it was read.
      select j.* into v_job from public.jobs j
      where j.tenant_id = p_tenant_id and j.id = v_job.id and j.completed_at is null and j.cancelled_at is null
        and not j.is_pending_lead and not j.is_deferred and j.cancel_requested_at is null and j.requested_on < v_today
      for no key update skip locked;
      continue when not found;
      v_by := app.demo_pick_id(v_desk, app.demo_rand(p_tenant_id, 'settleby|' || v_job.id));
      v_d := (v_job.created_at at time zone v_tz)::date;
      if not (app.money_job_invoice_amount(p_tenant_id, v_job.id) > 0
              or exists (select 1 from public.invoice_rows r
                         where r.tenant_id = p_tenant_id and r.job_id = v_job.id and r.row_kind = 'no_invoice')) then
        insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                         request_key, created_at, created_by)
        values (p_tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), 'invoice', 'INV-' || v_job.job_number,
                -- Never less than what is already paid (an advance), so the bill is not overpaid.
                greatest((round((150 + app.demo_rand(p_tenant_id, 'amount|settle|' || v_job.id) * 2850) / 10) * 10)::numeric(14, 2),
                         coalesce((select -t.balance_due_amount from app.money_bill_totals(p_tenant_id, app.money_bill_id(v_job)) t), 0)),
                app.money_open_date(p_tenant_id, v_job.branch_id), app.demo_id(p_tenant_id, 'invkey|settle|' || v_job.id), p_now, v_by);
      end if;
      insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool,
                                            created_at, created_by)
      select p_tenant_id, v_job.id, f.id,
             case when f.field_type = 'dropdown' then f.options[1 + abs(hashtext(v_job.id::text || f.id::text)) % cardinality(f.options)]
                  when f.field_type in ('text', 'long_text') then 'Noted' end,
             case when f.field_type in ('number', 'money') then 1 end,
             case when f.field_type = 'date' then v_d end,
             case when f.field_type = 'toggle' then true end,
             p_now, v_by
      from public.workspace_custom_fields f
      where f.tenant_id = p_tenant_id and f.workspace_id = v_job.workspace_id and f.is_active and f.field_type <> 'photo'
        and (f.field_type <> 'dropdown' or cardinality(f.options) > 0)
      on conflict (tenant_id, job_id, field_id) do nothing;
      select t.balance_due_amount into v_bal from app.money_bill_totals(p_tenant_id, app.money_bill_id(v_job)) t;
      if v_bal > 0 then
        perform app.demo_payment(p_tenant_id, v_job.branch_id, v_job, 'final', coalesce(v_m_upi, v_m_cash), v_bal,
                                 v_by, null, true, app.money_open_date(p_tenant_id, v_job.branch_id), p_now, v_by,
                                 'final|settle|' || v_job.id);
      end if;
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_job.id;
      continue when app.auto_close_blocker(v_job) <> '';
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'completed';
      -- Finished late by the demo, not by a slow delivery: no lateness compensation (DL-2536).
      perform set_config('app.auto_close_run', 'on', true);
      update public.jobs set stage_id = v_stage.id, stage_changed_at = p_now, completed_at = p_now, completed_by = v_by
      where tenant_id = p_tenant_id and id = v_job.id;
      perform set_config('app.auto_close_run', 'off', true);
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_job.id, v_job.branch_id, 'moved', v_job.stage_id, v_stage.id, v_by, p_now);
      v_settled := v_settled + 1;
    exception when others then
      perform set_config('app.auto_close_run', 'off', true);
      get stacked diagnostics v_err = message_text;
      v_err := left('settle ' || v_job.job_number || ': ' || v_err, 300);
    end;
  end loop;

  -- -------------------------------------------------------------------------
  -- 3c. Orders, day by day: earlier days in their final state, today open.
  -- -------------------------------------------------------------------------
  for v_day in reverse v_box.days_back..0 loop
    v_d := v_today - v_day;
    continue when exists (select 1 from public.demo_refresh_days r where r.tenant_id = p_tenant_id and r.business_date = v_d);
    v_n := v_box.orders_per_day + (floor(app.demo_rand(p_tenant_id, 'daysize|' || v_d) * 5))::int;
    for v_slot in 1..v_n loop
      v_key := v_d::text || '|' || v_slot;
      v_id := app.demo_id(p_tenant_id, 'job|' || v_key);
      continue when exists (select 1 from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id);
      v_r := app.demo_rand(p_tenant_id, 'job|' || v_key);
      v_r2 := app.demo_rand(p_tenant_id, 'job2|' || v_key);
      -- Each order in its own step: one the database refuses is left out and the run goes on (DL-2540).
      v_counted := false;
      begin

      -- Which branch and workspace (only pairs the company offers).
      select bw.branch_id, w.id, w.workspace_type, w.job_number_prefix, w.is_pending_leads_on, w.is_advance_payment_default,
             w.is_field_payment_allowed
      into v_ws
      from public.branch_workspaces bw
      join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
      join public.branches b on b.tenant_id = bw.tenant_id and b.id = bw.branch_id and b.is_active
      where bw.tenant_id = p_tenant_id
      order by md5(v_key || bw.branch_id::text || w.id::text) limit 1;
      continue when v_ws.id is null;
      v_branch := v_ws.branch_id;
      v_cust := app.demo_pick_id(v_customers, app.demo_rand(p_tenant_id, 'cust|' || v_key));
      select a.id into v_addr from public.customer_addresses a
      where a.tenant_id = p_tenant_id and a.customer_id = v_cust and a.is_default and a.deleted_at is null limit 1;
      v_by := app.demo_pick_id(v_desk, v_r2);

      -- What happens to this order (the plan), by day and slot.
      if v_day > 0 then
        v_plan := case when v_slot <= 2 and v_ws.is_pending_leads_on then 'lead_expired'
                       when v_r < 0.07 then 'cancelled'
                       when v_r < 0.10 and v_day = 1 then 'open_unpaid'
                       else 'completed' end;
      else
        v_plan := case v_slot
                    when 1 then 'pending_lead' when 2 then 'pending_lead'
                    when 3 then 'new' when 4 then 'new' when 5 then 'ready' when 6 then 'ready'
                    when 7 then 'dispatched' when 8 then 'dispatched_paid' when 9 then 'in_progress'
                    when 10 then 'in_progress_paid' when 11 then 'on_hold' when 12 then 'completed_today'
                    when 13 then 'completed_today' when 14 then 'cancelled' when 15 then 'deferred'
                    when 16 then 'tomorrow' when 17 then 'ready_paid' else 'new' end;
        if v_plan in ('pending_lead') and not v_ws.is_pending_leads_on then
          v_plan := 'new';
        end if;
      end if;

      -- Times: earlier days spread over the working day; today from the run backwards.
      if v_day > 0 then
        v_at := ((v_d + time '08:30') at time zone v_tz) + make_interval(mins => v_slot * 25 + (v_r2 * 15)::int);
      else
        -- Today: every step of the order falls between 12:01 AM and the run, squeezed to fit (DL-2533).
        v_sc := least(1.0, greatest(extract(epoch from p_now - ((v_today + time '00:01') at time zone v_tz)) / 60.0, 1.0)
                           / (125.0 + 3.0 * v_n));
        v_at := p_now - make_interval(secs => (120 + (v_n - v_slot + 1) * 3) * 60 * v_sc);
      end if;

      insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                               order_source, requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                               stage_changed_at, first_entry_by, created_at, created_by)
      values (v_id, p_tenant_id, v_branch, v_ws.id, app.jobs_next_number(p_tenant_id, v_ws.id), v_cust, v_addr, true,
              (array['phone', 'phone', 'whatsapp', 'walk_in', 'phone', 'whatsapp'])[1 + (v_slot % 6)],
              case when v_plan = 'tomorrow' then v_d + 1 else v_d end,
              (array['Morning', 'Afternoon', 'Evening', null])[1 + (v_slot % 4)],
              app.demo_pick(coalesce(v_pack -> 'needs' -> v_ws.job_number_prefix, v_pack -> 'needs' -> v_ws.workspace_type),
                            app.demo_rand(p_tenant_id, 'needs|' || v_key), 'Order from the demo data'),
              v_plan in ('pending_lead', 'lead_expired'),
              case when v_plan in ('pending_lead', 'lead_expired') then null
                   else app.jobs_tag_stage(p_tenant_id, v_ws.id, 'new') end,
              v_at, v_by, v_at, v_by)
      returning * into v_job;
      v_jobs_made := v_jobs_made + 1;
      v_counted := true;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_id, v_branch, case when v_job.is_pending_lead then 'pending_entered' else 'entered' end,
              v_job.stage_id, v_by, v_at);

      -- Pending leads of an earlier day were not confirmed: cancelled automatically that night.
      if v_plan = 'lead_expired' then
        update public.jobs
        set is_pending_lead = false, stage_id = app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
            stage_changed_at = v_at + interval '18 hours', cancelled_at = v_at + interval '18 hours',
            cancel_reason = 'pending_not_confirmed'
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, to_stage_id, reason, created_at)
        values (p_tenant_id, v_id, v_branch, 'auto_cancelled', app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
                'pending_not_confirmed', v_at + interval '18 hours');
        continue;
      end if;
      -- The workspace's own extra fields, filled in the way staff fill them (photos are left out).
      insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool,
                                            created_at, created_by)
      select p_tenant_id, v_id, f.id,
             case when f.field_type = 'dropdown' then f.options[1 + abs(hashtext(v_key || f.id::text)) % cardinality(f.options)]
                  when f.field_type in ('text', 'long_text') then 'Noted' end,
             case when f.field_type in ('number', 'money') then 1 end,
             case when f.field_type = 'date' then v_d end,
             case when f.field_type = 'toggle' then true end,
             v_at + v_sc * interval '5 minutes', v_by
      from public.workspace_custom_fields f
      where f.tenant_id = p_tenant_id and f.workspace_id = v_ws.id and f.is_active and f.field_type <> 'photo'
        and not v_job.is_pending_lead and v_plan not in ('new', 'tomorrow')
        and (f.field_type <> 'dropdown' or cardinality(f.options) > 0);
      continue when v_plan in ('pending_lead', 'new', 'tomorrow');

      if v_plan = 'deferred' then
        update public.jobs set is_deferred = true, defer_reason = 'will_call_back', call_back_on = v_d + 2
        where tenant_id = p_tenant_id and id = v_id;
        continue;
      end if;

      if v_plan = 'cancelled' then
        update public.jobs
        set stage_id = app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'), stage_changed_at = v_at + v_sc * interval '40 minutes',
            cancelled_at = v_at + v_sc * interval '40 minutes', cancelled_by = v_by,
            cancel_reason = (array['customer_cancelled', 'not_reachable', 'duplicate', 'out_of_service_area', 'other'])[1 + (v_slot % 5)],
            cancel_reason_text = case when v_slot % 5 = 4 then 'Customer will order next week.' end
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
        values (p_tenant_id, v_id, v_branch, 'cancelled', v_job.stage_id, app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
                (array['customer_cancelled', 'not_reachable', 'duplicate', 'out_of_service_area', 'other'])[1 + (v_slot % 5)],
                v_by, v_at + v_sc * interval '40 minutes');
        continue;
      end if;

      -- Who goes: own staff (bike), a driver with the company vehicle, or an outside driver.
      v_staff := null;
      if v_r2 < 0.15 and v_t_ext is not null and cardinality(coalesce(v_ext, '{}')) > 0 and v_ws.workspace_type = 'product_delivery' then
        update public.jobs set transport_option_id = v_t_ext, external_driver_id = app.demo_pick_id(v_ext, v_r)
        where tenant_id = p_tenant_id and id = v_id;
      elsif v_r2 < 0.35 and v_t_vehicle is not null and cardinality(v_drivers) > 0 and cardinality(coalesce(v_vehicles, '{}')) > 0
            and v_ws.workspace_type = 'product_delivery' then
        v_staff := app.demo_pick_id(v_drivers, v_r);
        update public.jobs set transport_option_id = v_t_vehicle, driver_staff_id = v_staff,
                               vehicle_id = app.demo_pick_id(v_vehicles, v_r)
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_at, created_by)
        values (p_tenant_id, v_id, v_staff, 'assigned', true, v_at + v_sc * interval '20 minutes', v_by);
      elsif cardinality(v_field) + cardinality(v_drivers) > 0 and v_t_own is not null then
        v_staff := app.demo_pick_id(v_field || v_drivers, v_r);
        update public.jobs set transport_option_id = v_t_own where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_at, created_by)
        values (p_tenant_id, v_id, v_staff, 'assigned', true, v_at + v_sc * interval '20 minutes', v_by);
      end if;
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id;

      -- The bill: an invoice from the company's billing software, and what was paid.
      v_amount := (round((150 + app.demo_rand(p_tenant_id, 'amount|' || v_key) * 2850) / 10) * 10)::numeric(14, 2);
      v_bill_no := 'INV-' || to_char(v_d, 'YYMMDD') || '-' || lpad(v_slot::text, 3, '0');
      if v_plan in ('completed', 'completed_today', 'dispatched_paid', 'in_progress_paid', 'ready_paid', 'open_unpaid', 'dispatched',
                    'in_progress') then
        insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                         request_key, created_at, created_by)
        values (p_tenant_id, v_branch, v_id, app.money_bill_id(v_job), 'invoice', v_bill_no, v_amount, v_d,
                app.demo_id(p_tenant_id, 'invkey|' || v_key), v_at + v_sc * interval '10 minutes', app.demo_pick_id(v_cashier || v_desk, v_r));
      end if;

      -- Advance paid at the desk before the visit (and for workspaces paid in advance).
      if v_plan in ('dispatched_paid', 'in_progress_paid', 'ready_paid')
         or (v_plan = 'completed' and v_ws.is_advance_payment_default) then
        v_mode := case when v_r < 0.5 and v_m_upi.id is not null then v_m_upi else v_m_cash end;
        perform app.demo_payment(p_tenant_id, v_branch, v_job, 'advance', v_mode, v_amount, app.demo_pick_id(v_desk, v_r), null,
                                 true, v_d, v_at + v_sc * interval '12 minutes', app.demo_pick_id(v_desk, v_r), 'adv|' || v_key);
        insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance, created_at, created_by)
        select p_tenant_id, v_branch, v_id, true, v_at + v_sc * interval '11 minutes', v_by
        where not v_ws.is_advance_payment_default;
      end if;

      if v_plan in ('ready', 'ready_paid', 'on_hold') then
        select * into v_stage from public.workspace_stages s
        where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden
          and s.tag = case when v_plan = 'on_hold' then 'on_hold' else 'ready' end
        order by s.sort_order limit 1;
        if v_stage.id is null and v_plan = 'on_hold' then
          select * into v_stage from public.workspace_stages s
          where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'ready'
          order by s.sort_order limit 1;
        end if;
        if v_stage.id is not null then
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '30 minutes'
          where tenant_id = p_tenant_id and id = v_id;
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason_text, created_by, created_at)
          values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id,
                  case when v_stage.tag = 'on_hold' then 'Customer asked to wait.' end, v_by, v_at + v_sc * interval '30 minutes');
        end if;
        continue;
      end if;

      -- Dispatched (and, for later plans, started).
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'dispatched'
      order by s.sort_order limit 1;
      if v_stage.id is not null and (v_job.external_driver_id is not null or v_staff is not null) then
        if v_day = 0 then
          -- Today: a real stage change, so the run of driver pay and the board see a dispatch.
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '40 minutes',
                                 dispatched_at = v_at + v_sc * interval '40 minutes', dispatched_by = v_by
          where tenant_id = p_tenant_id and id = v_id;
        else
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '40 minutes',
                                 dispatched_at = v_at + v_sc * interval '40 minutes', dispatched_by = v_by
          where tenant_id = p_tenant_id and id = v_id;
        end if;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
        values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, v_by, v_at + v_sc * interval '40 minutes');
        v_job.stage_id := v_stage.id;
      end if;
      if v_plan in ('in_progress', 'in_progress_paid', 'completed', 'completed_today', 'open_unpaid') and v_staff is not null then
        select * into v_stage from public.workspace_stages s
        where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'in_progress'
        order by s.sort_order limit 1;
        if v_stage.id is not null then
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '70 minutes',
                                 started_at = v_at + v_sc * interval '70 minutes'
          where tenant_id = p_tenant_id and id = v_id;
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
          values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, v_staff, v_at + v_sc * interval '70 minutes');
          v_job.stage_id := v_stage.id;
        end if;
      end if;
      continue when v_plan not in ('completed', 'completed_today');

      -- Final payment at the door or the desk, in the company's modes.
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id;
      if not (v_plan = 'completed' and v_ws.is_advance_payment_default) then
        v_r := app.demo_rand(p_tenant_id, 'mode|' || v_key);
        v_mode := case when v_r < 0.10 and v_m_pl.id is not null then v_m_pl
                       when v_r < 0.40 and v_m_upi.id is not null then v_m_upi
                       when v_r < 0.50 and v_m_card.id is not null then v_m_card
                       else v_m_cash end;
        -- Pay Later only within the customer's limit (the database refuses more without a manager).
        if v_mode.base_key = 'pay_later' then
          select * into v_wallet from app.pay_later_wallet(p_tenant_id, v_cust, v_by);
          if v_job.is_number_pending or v_wallet.pay_later_balance_amount + v_amount > app.pay_later_limit(v_wallet) then
            v_mode := coalesce(v_m_upi, v_m_cash);
          end if;
        end if;
        -- At the desk when nobody went, for card and Pay Later, and where the workspace takes payment
        -- only at the desk (DL-1903).
        v_is_desk := v_staff is null and v_job.external_driver_id is null or v_mode.base_key in ('card', 'pay_later')
                     or not v_ws.is_field_payment_allowed;
        perform app.demo_payment(p_tenant_id, v_branch, v_job, 'final', v_mode, v_amount,
                                 case when v_is_desk then app.demo_pick_id(v_desk, v_r)
                                      when v_job.external_driver_id is null then v_staff end,
                                 case when not v_is_desk then v_job.external_driver_id end,
                                 v_is_desk, v_d, v_at + v_sc * interval '110 minutes',
                                 case when v_is_desk then app.demo_pick_id(v_desk, v_r) else coalesce(v_staff, v_by) end,
                                 'final|' || v_key);
      end if;
      -- Completed: earlier days written as they ended; today through the same change a person makes,
      -- so points, driver pay, incentives and the rest follow from the database's own rules.
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and s.tag = 'completed';
      update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '115 minutes',
                             completed_at = v_at + v_sc * interval '115 minutes', completed_by = coalesce(v_staff, v_by)
      where tenant_id = p_tenant_id and id = v_id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, coalesce(v_staff, v_by), v_at + v_sc * interval '115 minutes');

      -- Ratings for about four in ten completed orders of earlier days.
      if v_day > 0 and app.demo_rand(p_tenant_id, 'rate|' || v_key) < 0.4 then
        v_link := app.demo_id(p_tenant_id, 'ratelink|' || v_key);
        insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at, used_at, created_at)
        values (v_link, p_tenant_id, v_id, v_branch, extensions.digest(extensions.gen_random_bytes(32), 'sha256'),
                v_at + interval '7 days', v_at + interval '5 hours', v_at + interval '2 hours');
        v_r := app.demo_rand(p_tenant_id, 'stars|' || v_key);
        insert into public.ratings (id, tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars,
                                    service_stars, comment, created_at)
        values (app.demo_id(p_tenant_id, 'rating|' || v_key), p_tenant_id, v_id, v_branch, v_link, v_ws.workspace_type,
                case when v_ws.workspace_type = 'product_delivery' then (case when v_r < 0.1 then 2 when v_r < 0.3 then 4 else 5 end) end,
                case when v_ws.workspace_type = 'product_delivery' then (case when v_r < 0.15 then 3 else 5 end) end,
                case when v_ws.workspace_type = 'service' then (case when v_r < 0.1 then 2 when v_r < 0.3 then 4 else 5 end) end,
                case when v_r < 0.1 then app.demo_pick(v_pack -> 'low_rating_comments', v_r * 10, 'Came later than promised.')
                     when v_r > 0.8 then app.demo_pick(v_pack -> 'high_rating_comments', v_r, 'Very polite and quick.') end,
                v_at + interval '5 hours');
      end if;

      exception when others then
        get stacked diagnostics v_err = message_text;
        v_err := left(v_key || ': ' || v_err, 300);
        v_jobs_made := v_jobs_made - case when v_counted then 1 else 0 end;
      end;
    end loop;

    insert into public.demo_refresh_days (tenant_id, business_date, counts)
    values (p_tenant_id, v_d, jsonb_build_object('orders', v_n));
    v_days_made := v_days_made + 1;
  end loop;

  -- -------------------------------------------------------------------------
  -- 3d. Cash handovers of every earlier day, each run (DL-2539): each field person hands their cash
  -- to the desk in the evening. Yesterday's cash of one person is left in hand on purpose (cash
  -- overdue); the next run hands it over.
  -- -------------------------------------------------------------------------
  v_sc := 1;
  for v_day in reverse v_box.days_back..1 loop
    v_d := v_today - v_day;
    if v_day > 0 then
      for v_handover in
        select p.branch_id, p.collected_by_staff_id as staff_id, sum(p.amount) as amount
        from public.payments p
        where p.tenant_id = p_tenant_id and p.business_date = v_d and p.is_cash_like and not p.is_desk_collection
          and p.collected_by_staff_id is not null and p.kind in ('advance', 'final')
          and p.id in (select app.demo_id(p_tenant_id, 'pay|final|' || v_d || '|' || g) from generate_series(1, 80) g)
        group by p.branch_id, p.collected_by_staff_id
        order by p.collected_by_staff_id
      loop
        continue when v_day = 1 and v_handover.staff_id = v_field[1];
        v_staff := app.demo_pick_id(v_cashier, app.demo_rand(p_tenant_id, 'cashier|' || v_d));
        continue when v_staff = v_handover.staff_id;
        v_attempt := app.demo_id(p_tenant_id, 'attempt|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id);
        continue when exists (select 1 from public.cash_handover_attempts a where a.tenant_id = p_tenant_id and a.id = v_attempt);
        -- A waiting attempt past its time is marked expired, as the handover door does when a new one starts.
        update public.cash_handover_attempts set status = 'expired', ended_at = p_now
        where tenant_id = p_tenant_id and from_staff_id = v_handover.staff_id and status = 'waiting' and expires_at <= p_now;
        -- A person with a handover still waiting for its code keeps that one (one at a time).
        continue when exists (select 1 from public.cash_handover_attempts a where a.tenant_id = p_tenant_id
                              and a.from_staff_id = v_handover.staff_id and a.status = 'waiting');
        -- That evening, or now (dated the branch's open day) when the desk has already closed that day.
        v_at := (v_d + time '19:30') at time zone v_tz;
        v_hodate := v_d;
        if exists (select 1 from public.day_closes dc where dc.tenant_id = p_tenant_id and dc.branch_id = v_handover.branch_id
                   and dc.business_date = v_d) then
          v_at := p_now;
          v_hodate := app.money_open_date(p_tenant_id, v_handover.branch_id);
        end if;
        -- Never more than the person held that evening (even when the row is dated later): the cash they
        -- collected up to then less every
        -- handover they have made (at the desk or by an earlier run), so cash is never handed over twice.
        perform app.money_lock_holder(v_handover.staff_id);
        perform app.money_lock_branch(v_handover.branch_id);
        v_amount := least(v_handover.amount,
          coalesce((select sum(p.signed_amount) from public.payments p
                    where p.tenant_id = p_tenant_id and p.collected_by_staff_id = v_handover.staff_id and p.is_cash_like
                      and not p.is_desk_collection and p.created_at <= (v_d + time '19:30') at time zone v_tz), 0)
          - coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                      where h.tenant_id = p_tenant_id and h.from_staff_id = v_handover.staff_id), 0));
        continue when coalesce(v_amount, 0) <= 0;
        v_ho := app.demo_id(p_tenant_id, 'handover|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id);
        insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                                   counted_amount, status, expires_at, request_key, created_at, created_by)
        values (v_attempt, p_tenant_id, v_handover.branch_id, v_handover.staff_id, v_staff, v_amount, v_amount,
                'waiting', v_at + interval '10 minutes', app.demo_id(p_tenant_id, 'attemptkey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id),
                v_at, v_handover.staff_id);
        insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount,
                                           expected_amount, attempt_id, business_date, request_key, created_at, created_by)
        values (v_ho, p_tenant_id, v_handover.branch_id, 'staff', v_handover.staff_id, v_staff, v_amount,
                v_amount, v_attempt, v_hodate, app.demo_id(p_tenant_id, 'hokey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id),
                v_at + interval '2 minutes', v_staff);
        update public.cash_handover_attempts set status = 'confirmed', ended_at = v_at + interval '2 minutes', handover_id = v_ho
        where tenant_id = p_tenant_id and id = v_attempt;
      end loop;
      -- Outside drivers hand their cash to the desk too, by the same rules.
      for v_handover in
        select p.branch_id, p.collected_by_external_driver_id as driver_id, sum(p.amount) as amount
        from public.payments p
        where p.tenant_id = p_tenant_id and p.business_date = v_d and p.is_cash_like
          and p.collected_by_external_driver_id is not null
          and p.id in (select app.demo_id(p_tenant_id, 'pay|final|' || v_d || '|' || g) from generate_series(1, 80) g)
        group by p.branch_id, p.collected_by_external_driver_id
      loop
        v_ho := app.demo_id(p_tenant_id, 'exthandover|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.driver_id);
        continue when exists (select 1 from public.cash_handovers h where h.tenant_id = p_tenant_id and h.id = v_ho);
        v_staff := app.demo_pick_id(v_cashier, app.demo_rand(p_tenant_id, 'cashier|' || v_d));
        v_at := (v_d + time '20:00') at time zone v_tz;
        v_hodate := v_d;
        if exists (select 1 from public.day_closes dc where dc.tenant_id = p_tenant_id and dc.branch_id = v_handover.branch_id
                   and dc.business_date = v_d) then
          v_at := p_now;
          v_hodate := app.money_open_date(p_tenant_id, v_handover.branch_id);
        end if;
        perform app.money_lock_holder(v_handover.driver_id);
        perform app.money_lock_branch(v_handover.branch_id);
        v_amount := least(v_handover.amount,
          coalesce((select sum(p.signed_amount) from public.payments p
                    where p.tenant_id = p_tenant_id and p.collected_by_external_driver_id = v_handover.driver_id
                      and p.is_cash_like and p.created_at <= (v_d + time '20:00') at time zone v_tz), 0)
          - coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                      where h.tenant_id = p_tenant_id and h.from_external_driver_id = v_handover.driver_id), 0));
        continue when coalesce(v_amount, 0) <= 0;
        insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount,
                                           expected_amount, business_date, request_key, created_at, created_by)
        values (v_ho, p_tenant_id, v_handover.branch_id, 'external_driver', v_handover.driver_id, v_staff, v_amount, v_amount, v_hodate,
                app.demo_id(p_tenant_id, 'exthokey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.driver_id),
                v_at, v_staff)
        on conflict do nothing;
      end loop;
    end if;
  end loop;

  -- Bell notices the stage changes of finished orders raised in this run are shown as read:
  -- nobody needs to act on an order that was delivered days ago.
  update public.notifications n set read_at = p_now
  where n.tenant_id = p_tenant_id and n.read_at is null and n.created_at = now() and n.record_type = 'jobs'
    and n.record_id in (select j.id from public.jobs j where j.tenant_id = p_tenant_id
                        and (j.completed_at is not null or j.cancelled_at is not null));

  -- -------------------------------------------------------------------------
  -- 3f. After the orders (once): Pay Later settlements, complaints, a redo visit, referrals.
  -- -------------------------------------------------------------------------
  -- Two customers settle what they owe on Pay Later, at the desk.
  for v_handover in
    select w.customer_id, w.pay_later_balance_amount as amount, row_number() over (order by w.customer_id) as n
    from public.wallets w
    where w.tenant_id = p_tenant_id and w.pay_later_balance_amount > 0 and w.customer_id = any (v_customers)
      and not exists (select 1 from public.payments p where p.tenant_id = p_tenant_id
                      and p.id = app.demo_id(p_tenant_id, 'pay|settle|' || w.customer_id))
    order by w.customer_id limit 2
  loop
    continue when v_handover.n > 2 or v_m_upi.id is null;
    v_job := app.pay_later_anchor_job(p_tenant_id, v_handover.customer_id);
    continue when v_job.id is null;
    perform app.demo_payment(p_tenant_id, v_job.branch_id, v_job, 'pay_later_settlement', v_m_upi,
                             v_handover.amount, app.demo_pick_id(v_desk, 0.3), null, true, v_today,
                             p_now - interval '1 hour', app.demo_pick_id(v_desk, 0.3), 'settle|' || v_handover.customer_id,
                             v_handover.customer_id);
  end loop;

  -- Complaints in each status, on completed orders of earlier days.
  if coalesce(cardinality(v_cats), 0) > 0
     and not exists (select 1 from public.complaints c where c.tenant_id = p_tenant_id and c.id = app.demo_id(p_tenant_id, 'complaint|1')) then
    v_i := 0;
    for v_job in
      select j.* from public.jobs j
      where j.tenant_id = p_tenant_id and j.completed_at is not null and j.created_at < p_now - interval '1 day'
        and j.id in (select app.demo_id(p_tenant_id, 'job|' || (v_today - g)::text || '|' || s) from generate_series(1, 6) g, generate_series(1, 30) s)
      order by j.completed_at desc limit 5
    loop
      v_i := v_i + 1;
      v_cmp := app.demo_id(p_tenant_id, 'complaint|' || v_i);
      v_plan := (array['open', 'in_progress', 'resolved', 'closed', 'reopened'])[v_i];
      v_staff := app.demo_pick_id(v_manager, app.demo_rand(p_tenant_id, 'cmp|' || v_i));
      insert into public.complaints (id, tenant_id, branch_id, complaint_number, customer_id, job_id, category_id, priority,
                                     description, assigned_staff_id, status, resolution_note, resolved_at, closed_at,
                                     created_at, created_by)
      values (v_cmp, p_tenant_id, v_job.branch_id, app.complaints_next_number(p_tenant_id), v_job.customer_id, v_job.id,
              app.demo_pick_id(v_cats, app.demo_rand(p_tenant_id, 'cmpcat|' || v_i)),
              (array['normal', 'high', 'normal', 'low', 'high'])[v_i],
              app.demo_pick(v_pack -> 'complaints', app.demo_rand(p_tenant_id, 'cmptext|' || v_i), 'The visit was later than promised.'),
              v_staff, v_plan,
              case when v_plan in ('resolved', 'closed') then 'Called the customer and sorted it out.' end,
              case when v_plan in ('resolved', 'closed') then v_job.completed_at + interval '1 day' end,
              case when v_plan = 'closed' then v_job.completed_at + interval '2 days' end,
              v_job.completed_at + interval '3 hours', app.demo_pick_id(v_desk, 0.2));
      insert into public.complaint_updates (tenant_id, complaint_id, update_kind, from_status, to_status, note, request_key, created_at, created_by)
      select p_tenant_id, v_cmp, 'note', null, null, 'Spoke to the customer.', app.demo_id(p_tenant_id, 'cmpu1|' || v_i),
             v_job.completed_at + interval '4 hours', v_staff
      union all
      select p_tenant_id, v_cmp, 'status', 'open', v_plan, null, app.demo_id(p_tenant_id, 'cmpu2|' || v_i),
             v_job.completed_at + interval '1 day', v_staff
      where v_plan <> 'open';
      -- One complaint gets a free repeat visit (redo), still open.
      if v_i = 2 then
        insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                                 order_source, requested_on, needs_text, is_pending_lead, stage_id, stage_changed_at,
                                 first_entry_by, created_at, created_by, redo_of_job_id, redo_reason)
        values (app.demo_id(p_tenant_id, 'redo|' || v_i), p_tenant_id, v_job.branch_id, v_job.workspace_id,
                app.jobs_next_number(p_tenant_id, v_job.workspace_id), v_job.customer_id, v_job.address_id, true, 'redo',
                v_today, v_job.needs_text, false, app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'new'),
                p_now - interval '20 minutes', v_staff, p_now - interval '20 minutes', v_staff, v_job.id,
                'Repeat visit for complaint')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  -- Referrals (when the company has Loyalty and referrals on): one waiting, one rewarded.
  if v_loy_on and coalesce(v_loyalty.is_referrals_on, false)
     and not exists (select 1 from public.referrals r where r.tenant_id = p_tenant_id and r.id = app.demo_id(p_tenant_id, 'referral|1')) then
    insert into public.referrals (id, tenant_id, branch_id, new_customer_id, referrer_customer_id, first_job_id, status, created_at)
    select app.demo_id(p_tenant_id, 'referral|1'), p_tenant_id, j.branch_id, j.customer_id, v_customers[1], j.id, 'waiting', j.created_at
    from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
      and j.customer_id <> v_customers[1]
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || v_today::text || '|' || s) from generate_series(1, 30) s)
      and not exists (select 1 from public.referrals r where r.tenant_id = p_tenant_id and r.new_customer_id = j.customer_id)
    order by j.created_at limit 1
    on conflict do nothing;
  end if;

  -- Every deferred money rule is checked now, so a broken run fails here, as a whole, and not at the
  -- end of someone else's step (DL-2540).
  -- Every deferrable constraint in the schema is initially deferred (checked by 99_auto_close_demo),
  -- so "all deferred" puts them back as they were.
  set constraints all immediate;
  set constraints all deferred;
  update public.demo_sandboxes set last_run_at = p_now, last_error = v_err where tenant_id = p_tenant_id;
  v_count := jsonb_build_object('days', v_days_made, 'orders', v_jobs_made, 'settled', v_settled, 'today', v_today,
                                'error', v_err);
  return v_count;
end;
$function$;
