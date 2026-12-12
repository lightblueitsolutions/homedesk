-- Standard 6.1 §5.5, sessions (DL-3110 to DL-3119). Tier C: login and permissions.
-- See docs/tier-c/p61-m12-sessions.md for the plain-language review cards (TC-P61M12-01..04).
--
--   1. Automatic sign-out after inactivity: 1 hour to 30 days, default 8 hours (Ibrahim, answer 12
--      to the 6.1 audit, 12 Dec 2026). Companies already below 1 hour may keep what they have.
--   2. Optional fixed daily sign-out time in the company's time zone: every session started before
--      that time ends at it (set when the session starts; a change applies from the next sign-in).
--   3. Each session keeps an approximate place (city, region, country from the hosting platform's
--      own headers; no paid lookup).
--   4. Session lists: every person sees their own signed-in devices and can sign out any other one
--      or all others; the Owner (shown as Super Admin) sees each person's devices and one list for
--      the whole company, and can sign out a chosen device.
-- Saves go through one server-only door, public.sign_in_action, called with the person's verified
-- session id and visitor address like the account actions (DL-3115).

-- ---------------------------------------------------------------------------
-- 1 and 2. Company settings
-- ---------------------------------------------------------------------------

alter table public.tenant_settings drop constraint if exists tenant_settings_idle_sign_out_minutes_check;
alter table public.tenant_settings
  add constraint tenant_settings_idle_sign_out_minutes_check check (idle_sign_out_minutes between 5 and 43200),
  add column daily_sign_out_time time;
comment on column public.tenant_settings.idle_sign_out_minutes is
  'Automatic sign-out after this many minutes without activity: 60 to 43200 (1 hour to 30 days) for any change; default 480 (standard 5.5).';
comment on column public.tenant_settings.daily_sign_out_time is
  'Optional fixed time of day (company time zone) at which every session ends (standard 5.5). Null: none.';

-- ---------------------------------------------------------------------------
-- 3. Sessions: place and the fixed end
-- ---------------------------------------------------------------------------

alter table app_auth.sessions
  add column place text check (char_length(place) <= 120),
  add column ends_at timestamptz;
comment on column app_auth.sessions.place is 'Approximate place of the sign-in (city, region, country), from the hosting platform''s headers.';
comment on column app_auth.sessions.ends_at is 'The company''s daily sign-out time after the sign-in, when the company set one (standard 5.5).';

alter table app_auth.sessions drop constraint sessions_revoked_reason_check;
alter table app_auth.sessions add constraint sessions_revoked_reason_check
  check (revoked_reason in ('signed_out', 'idle', 'signed_out_everywhere', 'disabled', 'locked', 'password_changed',
                            'too_many_code_tries', 'ai_disconnected', 'suspended', 'email_changed',
                            'ended_by_admin', 'ended_by_self'));

-- A place as the server passes it: printable, short, or nothing.
create or replace function app.auth_clean_place(p_place text) returns text
language sql immutable
set search_path = ''
as $$
  select nullif(left(btrim(regexp_replace(coalesce(p_place, ''), '[[:cntrl:]<>]', '', 'g')), 120), '')
$$;

-- The first daily sign-out time after p_from in the company's time zone, or null when the company
-- has none. Day by day in local time, so a clock change is handled.
create or replace function app.auth_daily_sign_out_after(p_tenant_id uuid, p_from timestamptz) returns timestamptz
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_time time;
  v_tz   text;
  v_at   timestamptz;
begin
  select ts.daily_sign_out_time, ts.time_zone into v_time, v_tz
  from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  if v_time is null then
    return null;
  end if;
  v_at := ((p_from at time zone v_tz)::date + v_time) at time zone v_tz;
  if v_at <= p_from then
    v_at := (((p_from at time zone v_tz)::date + 1) + v_time) at time zone v_tz;
  end if;
  return v_at;
end;
$$;

revoke execute on function app.auth_clean_place(text), app.auth_daily_sign_out_after(uuid, timestamptz)
  from public, anon, authenticated;

-- The live-session check: as in step 9 (20261211710000), plus the daily sign-out time.
create or replace function app.session_user_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select s.user_id
  from app_auth.sessions s
  left join public.tenant_settings ts on ts.tenant_id = s.tenant_id
  left join public.tenant_subscriptions sub on sub.tenant_id = s.tenant_id
  where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
    and s.user_id = (select auth.uid())
    and s.revoked_at is null
    and (not s.needs_code or s.code_verified_at is not null)
    and not s.needs_password_change
    and s.last_seen_at > now() - make_interval(mins => coalesce(ts.idle_sign_out_minutes, 30) + 2)
    and (s.is_ai_connector or s.created_at > now() - interval '7 days')
    and (s.ends_at is null or s.ends_at > now())
    and (sub.status is null or sub.status in ('active', 'read_only')
         or (sub.status = 'scheduled_for_removal' and not coalesce(s.is_ai_connector, false)
             and app.p4_is_company_owner(s.user_id, s.tenant_id)))
$$;

-- The gatekeeper's answer: as in step 9, and the session's end is the earlier of 7 days and the
-- daily sign-out time, with its own reason.
create or replace function public.my_session() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s       app_auth.sessions%rowtype;
  v_idle    integer;
  v_paused  boolean;
  v_export  boolean;
  v_expires timestamptz;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  v_export := v_s.tenant_id is not null and app.tenant_status(v_s.tenant_id) = 'scheduled_for_removal'
              and not coalesce(v_s.is_ai_connector, false) and app.p4_is_company_owner(v_s.user_id, v_s.tenant_id);
  v_paused := app.tenant_paused(v_s.tenant_id) and not v_export;
  v_expires := case when v_s.is_ai_connector then null
                    else least(v_s.created_at + interval '7 days', coalesce(v_s.ends_at, 'infinity'::timestamptz)) end;
  return jsonb_build_object(
    'status', case
      when v_s.revoked_at is not null then 'ended'
      when v_paused then 'ended'
      when v_expires is not null and v_expires <= now() then 'ended'
      when v_s.needs_code and v_s.code_verified_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) then 'idle'
      when v_s.needs_password_change then 'needs_password'
      else 'live' end,
    'export_only', v_export,
    'ended_reason', case when v_s.revoked_at is not null then v_s.revoked_reason
                         when v_paused then 'company_paused'
                         when v_s.ends_at is not null and v_s.ends_at <= now()
                              and v_s.ends_at < v_s.created_at + interval '7 days' then 'daily_sign_out'
                         when v_expires is not null and v_expires <= now() then 'expired' end,
    'kind', v_s.kind,
    'idle_minutes', v_idle,
    'last_seen_at', v_s.last_seen_at,
    'expires_at', v_expires,
    'company_status', case when v_s.tenant_id is null then null else app.tenant_status(v_s.tenant_id) end,
    'modules_off', case when v_s.tenant_id is null then '[]'::jsonb else
      (select coalesce(jsonb_agg(k), '[]'::jsonb) from unnest(app.p4_module_keys() || array['appointments']) as k
       where not app.module_on(v_s.tenant_id, k)) end);
end;
$$;

-- Starting a session: as in step 9, plus the approximate place and the daily sign-out time.
drop function public.auth_start_session(text, uuid, uuid, inet, text, boolean);
create or replace function public.auth_start_session(
  p_portal text, p_user_id uuid, p_session_id uuid, p_ip inet, p_device_label text, p_code_verified boolean,
  p_place text default null
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp         public.staff_profiles%rowtype;
  v_needs_code boolean;
  v_email      text;
  v_code       jsonb;
  v_landing    text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if p_portal = 'staff' then
    select * into v_sp from public.staff_profiles where user_id = p_user_id and status = 'active';
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    -- A code alone never starts a session in a password-plus-code company (DL-2895).
    if p_code_verified and (select ts.sign_in_method from public.tenant_settings ts
                            where ts.tenant_id = v_sp.tenant_id) = 'password_email_otp' then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    v_needs_code := coalesce(app.auth_staff_needs_code(v_sp.id), false);
    v_email := v_sp.email;
    v_landing := app.auth_landing(v_sp.id);
    insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, code_verified_at,
                                   ip_address, device_label, needs_password_change, signed_in_by, place, ends_at)
    values (p_session_id, p_user_id, 'staff', v_sp.tenant_id, v_sp.id, v_needs_code or p_code_verified,
            case when p_code_verified then now() end, p_ip, left(p_device_label, 200),
            v_sp.force_password_reset, case when p_code_verified then 'code' else 'password' end,
            app.auth_clean_place(p_place), app.auth_daily_sign_out_after(v_sp.tenant_id, now()));
    perform app.log_activity(v_sp.tenant_id, 'access.sign_in.succeeded', 'staff_profiles', v_sp.id, null, null,
                             jsonb_build_object('session_started', true,
                                                'by', case when p_code_verified then 'code' else 'password' end));
  elsif p_portal = 'platform' then
    select pl.email into v_email
    from app_auth.platform_logins pl join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.user_id = p_user_id and pa.is_active and pl.locked_at is null;
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    v_needs_code := true;
    v_landing := 'platform';
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label,
                                   signed_in_by, place)
    values (p_session_id, p_user_id, 'platform', true, case when p_code_verified then now() end, p_ip,
            left(p_device_label, 200), 'password', app.auth_clean_place(p_place));
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_needs_code and not p_code_verified then
    if not app.auth_code_quota_ok('session', p_user_id) then
      return jsonb_build_object('needs_code', true, 'too_many_codes', true, 'landing', v_landing);
    end if;
    v_code := app.auth_issue_code(p_user_id, p_session_id, p_ip);
    return jsonb_build_object('needs_code', true, 'code', v_code ->> 'code', 'email', v_email, 'landing', v_landing,
                              'needs_password', v_sp.force_password_reset);
  end if;
  return jsonb_build_object('needs_code', false, 'landing', v_landing,
                            'needs_password', coalesce(v_sp.force_password_reset, false));
end;
$$;

revoke execute on function public.auth_start_session(text, uuid, uuid, inet, text, boolean, text)
  from public, anon, authenticated;
grant execute on function public.auth_start_session(text, uuid, uuid, inet, text, boolean, text) to service_role;

-- The company settings door: as before (20261211200000), with the new sign-out range.
create or replace function app.admin_save_company_settings(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_display text := app.admin_text(p, 'display_name');
  v_sing text := app.admin_text(p, 'customer_label_singular');
  v_plur text := app.admin_text(p, 'customer_label_plural');
  v_desk text := app.admin_text(p, 'front_desk_label');
  v_idle integer := (p ->> 'idle_sign_out_minutes')::integer;
  v_overdue integer := (p ->> 'cash_overdue_after_hours')::integer;
  v_limit numeric := (p ->> 'external_driver_cash_limit_amount')::numeric;
  v_sup_name text := app.admin_text(p, 'support_name');
  v_sup_email text := lower(app.admin_text(p, 'support_email'));
  v_sup_phone text := app.admin_text(p, 'support_phone');
  v_country text := upper(app.admin_text(p, 'country_code'));
  v_state text := app.admin_text(p, 'state_code');
  v_time text := app.admin_text(p, 'time_format');
  v_date text := app.admin_text(p, 'date_format');
  v_number text := app.admin_text(p, 'number_format');
  v_addr record;
  v_has_addr boolean := coalesce(app.admin_text(p, 'registered_address_line1'), app.admin_text(p, 'registered_address_line2'),
                                 app.admin_text(p, 'registered_address_line3'), app.admin_text(p, 'registered_city'),
                                 app.admin_text(p, 'registered_postal_code')) is not null;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if v_display is null or char_length(v_display) not between 2 and 120 then
    perform app.admin_fail('display_name_invalid', 'Give the company display name.');
  end if;
  if v_sing is null or v_plur is null or char_length(v_sing) > 40 or char_length(v_plur) > 40 then
    perform app.admin_fail('label_invalid', 'Give the customer word, one and many, up to 40 characters.');
  end if;
  if v_desk is null or char_length(v_desk) > 40 then
    perform app.admin_fail('desk_label_invalid', 'Give the front-desk label, up to 40 characters.');
  end if;
  if coalesce(p ->> 'sign_in_method', '') not in ('password', 'password_email_otp', 'email_otp') then
    perform app.admin_fail('value_invalid', 'Choose a sign-in method.', '22023');
  end if;
  -- Standard 5.5 (Ibrahim, answer 12): 1 hour to 30 days. A shorter time a company already has
  -- (demo and test companies: 30 minutes) may be kept unchanged (DL-3111).
  if v_idle is null or (v_idle not between 60 and 43200
     and v_idle is distinct from (select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_tenant)) then
    perform app.admin_fail('idle_invalid', 'Automatic sign-out is 1 hour to 30 days.');
  end if;
  if v_overdue is null or v_overdue not between 1 and 72 then
    perform app.admin_fail('overdue_invalid', 'Cash is overdue after 1 to 72 hours.');
  end if;
  if v_limit is null or v_limit < 0 or v_limit > 9999999 or v_limit <> round(v_limit, 2) then
    perform app.admin_fail('limit_invalid', 'Give a cash limit of 0 or more, with at most two decimals.');
  end if;
  if coalesce(p ->> 'cancellation_control', '') not in ('any_staff_with_reason', 'needs_approval', 'needs_customer_code') then
    perform app.admin_fail('value_invalid', 'Choose a cancellation control.', '22023');
  end if;
  -- Standard 2.3: the support contact is required.
  if v_sup_name is null or char_length(v_sup_name) not between 2 and 120 then
    perform app.admin_fail('support_name_invalid', 'Give the support name, 2 to 120 characters.');
  end if;
  if v_sup_email is null or char_length(v_sup_email) > 254
     or v_sup_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    perform app.admin_fail('support_email_invalid', 'Give a valid support email.');
  end if;
  if v_sup_phone is null or v_sup_phone !~ '^\+[1-9][0-9]{6,14}$' then
    perform app.admin_fail('support_phone_invalid', 'Give a valid support number.');
  end if;
  -- Standard 2.4: country and formats.
  if v_country is null or not exists (select 1 from public.region_countries c where c.code = v_country) then
    perform app.admin_fail('country_invalid', 'Choose a country.');
  end if;
  if v_state is not null and (char_length(v_state) not between 2 and 80
     or (exists (select 1 from public.region_states s where s.country_code = v_country)
         and not exists (select 1 from public.region_states s where s.country_code = v_country and s.code = v_state))) then
    perform app.admin_fail('state_invalid', 'Choose a state from the list.');
  end if;
  if coalesce(v_time, '') not in ('12h', '24h')
     or coalesce(v_date, '') not in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD', 'DD-MM-YYYY', 'DD.MM.YYYY', 'D MMM YYYY')
     or coalesce(v_number, '') not in ('comma_dot', 'indian', 'dot_comma', 'space_comma', 'apostrophe_dot') then
    perform app.admin_fail('format_invalid', 'Choose a time, date and number format.');
  end if;
  -- Standard 2.3 / 12.5 (step 6): the registered address, optional until first given, then kept.
  if v_has_addr then
    select * into v_addr from app.admin_address_parts(p, 'registered_');
  elsif exists (select 1 from public.tenant_settings ts where ts.tenant_id = v_tenant and ts.address_line1 is not null) then
    perform app.admin_fail('address_line1_invalid', 'The registered address can be changed but not removed.');
  else
    select null::text as line1, null::text as line2, null::text as line3, null::text as city,
           null::text as state_code, null::text as country_code, null::text as postal_code into v_addr;
  end if;

  update public.tenants set display_name = v_display where id = v_tenant and display_name is distinct from v_display;
  update public.tenant_settings
  set customer_label_singular = v_sing,
      customer_label_plural = v_plur,
      front_desk_label = v_desk,
      sign_in_method = p ->> 'sign_in_method',
      is_own_password_change_allowed = coalesce((p ->> 'is_own_password_change_allowed')::boolean, false),
      idle_sign_out_minutes = v_idle,
      is_front_desk_hub_tenant_wide = coalesce((p ->> 'is_front_desk_hub_tenant_wide')::boolean, false),
      is_contact_sharing_on = coalesce((p ->> 'is_contact_sharing_on')::boolean, true),
      cash_overdue_after_hours = v_overdue,
      external_driver_cash_limit_amount = v_limit,
      cancellation_control = p ->> 'cancellation_control',
      support_name = v_sup_name,
      support_email = v_sup_email,
      support_phone = v_sup_phone,
      country_code = v_country,
      state_code = v_state,
      time_format = v_time,
      date_format = v_date,
      number_format = v_number,
      address_line1 = v_addr.line1,
      address_line2 = v_addr.line2,
      address_line3 = v_addr.line3,
      address_city = v_addr.city,
      address_state_code = v_addr.state_code,
      address_country_code = v_addr.country_code,
      address_postal_code = v_addr.postal_code
  where tenant_id = v_tenant;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Session lists
-- ---------------------------------------------------------------------------

-- Is a session still signed in? Not ended, not past 7 days or the daily time, not idle.
create or replace function app.auth_session_is_live(p_s app_auth.sessions, p_idle integer) returns boolean
language sql stable
set search_path = ''
as $$
  select p_s.revoked_at is null
     and (not p_s.needs_code or p_s.code_verified_at is not null)
     and (p_s.is_ai_connector or p_s.created_at > now() - interval '7 days')
     and (p_s.ends_at is null or p_s.ends_at > now())
     and p_s.last_seen_at > now() - make_interval(mins => coalesce(p_idle, 30))
$$;

-- One row per signed-in device of the given people: what the lists show. Never the token.
create or replace function app.auth_session_rows(p_tenant_id uuid, p_staff_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'session_id', s.session_id,
           'staff_id', s.staff_id,
           'staff_name', sp.full_name,
           'device', s.device_label,
           'ip_address', host(s.ip_address),
           'place', s.place,
           'signed_in_at', s.created_at,
           'last_active_at', s.last_seen_at,
           'signed_in_by', s.signed_in_by,
           'is_assistant', coalesce(s.is_ai_connector, false),
           'is_current', s.session_id = app.auth_my_session_id())
         order by s.last_seen_at desc), '[]'::jsonb)
  from app_auth.sessions s
  join public.staff_profiles sp on sp.id = s.staff_id
  join public.tenant_settings ts on ts.tenant_id = s.tenant_id
  where s.tenant_id = p_tenant_id and s.kind = 'staff'
    and (p_staff_id is null or s.staff_id = p_staff_id)
    and app.auth_session_is_live(s, ts.idle_sign_out_minutes)
$$;

revoke execute on function app.auth_session_is_live(app_auth.sessions, integer), app.auth_session_rows(uuid, uuid)
  from public, anon, authenticated;

-- My signed-in devices (My profile).
create or replace function public.my_sessions() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.session_user_id() is null or app.current_staff_id() is null then '[]'::jsonb
              else app.auth_session_rows(app.current_tenant_id(), app.current_staff_id()) end
$$;

-- One person's devices, or the whole company's (p_staff_id null): the Owner (Super Admin) only,
-- standard 5.5. A person in another company reads nothing.
create or replace function public.access_sessions(p_staff_id uuid default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if app.session_user_id() is null or not app.is_owner() then
    return '[]'::jsonb;
  end if;
  if p_staff_id is not null and not exists (select 1 from public.staff_profiles sp
                                            where sp.id = p_staff_id and sp.tenant_id = app.current_tenant_id()) then
    return '[]'::jsonb;
  end if;
  return app.auth_session_rows(app.current_tenant_id(), p_staff_id);
end;
$$;

revoke execute on function public.my_sessions(), public.access_sessions(uuid) from public, anon;
grant execute on function public.my_sessions(), public.access_sessions(uuid) to authenticated;

-- The sign-in door (server only): the person's verified session id and visitor address.
--   end_session       {session_id}: sign out one device. Your own other device, or (Owner) anyone's
--                     in the company. Not the device you are using (use Sign out for that).
--   end_my_others     {}: sign out all my other devices.
--   save_rules        {idle_sign_out_minutes, daily_sign_out_time}: the Owner's sign-out rules.
create or replace function public.sign_in_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user   uuid := app.auth_act_as_session(p_session_id);
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_target app_auth.sessions%rowtype;
  v_count  integer;
  v_idle   integer;
  v_daily  time;
  v_old    public.tenant_settings%rowtype;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_me is null then
    perform app.admin_fail('not_allowed', 'Only company staff use this.', '42501');
  end if;
  p_args := coalesce(p_args, '{}'::jsonb);

  if p_action = 'end_session' then
    select * into v_target from app_auth.sessions s
    where s.session_id = nullif(p_args ->> 'session_id', '')::uuid and s.tenant_id = v_tenant and s.kind = 'staff'
    for update;
    if not found or v_target.revoked_at is not null then
      perform app.admin_fail('session_gone', 'That device is already signed out.');
    end if;
    if v_target.session_id = p_session_id then
      perform app.admin_fail('value_invalid', 'Use Sign out for this device.', '22023');
    end if;
    if v_target.staff_id <> v_me and not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin signs out someone else''s device.', '42501');
    end if;
    update app_auth.sessions
    set revoked_at = now(), revoked_reason = case when v_target.staff_id = v_me then 'ended_by_self' else 'ended_by_admin' end
    where session_id = v_target.session_id;
    begin
      delete from auth.sessions a where a.id = v_target.session_id;
    exception when others then
      null; -- HomeDesk's own session row is what counts (as app.auth_revoke_sessions).
    end;
    perform app.log_activity(v_tenant, 'access.session.ended', 'staff_profiles', v_target.staff_id, null, null,
                             jsonb_build_object('device', v_target.device_label, 'place', v_target.place,
                                                'by', case when v_target.staff_id = v_me then 'self' else 'super_admin' end));
    return jsonb_build_object('ended', 1);

  elsif p_action = 'end_my_others' then
    update app_auth.sessions s set revoked_at = now(), revoked_reason = 'ended_by_self'
    where s.user_id = v_user and s.revoked_at is null and s.session_id <> p_session_id
      and not coalesce(s.is_ai_connector, false);
    get diagnostics v_count = row_count;
    begin
      delete from auth.sessions a where a.user_id = v_user and a.id <> p_session_id
        and not exists (select 1 from app_auth.sessions s where s.session_id = a.id and s.revoked_at is null);
    exception when others then
      null;
    end;
    perform app.log_activity(v_tenant, 'access.session.ended_others', 'staff_profiles', v_me, null, null,
                             jsonb_build_object('count', v_count));
    return jsonb_build_object('ended', v_count);

  elsif p_action = 'save_rules' then
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin changes sign-in rules.', '42501');
    end if;
    select * into v_old from public.tenant_settings where tenant_id = v_tenant for update;
    begin
      v_idle := (p_args ->> 'idle_sign_out_minutes')::integer;
      v_daily := nullif(p_args ->> 'daily_sign_out_time', '')::time;
    exception when others then
      perform app.admin_fail('value_invalid', 'Give the sign-out rules.', '22023');
    end;
    if v_idle is null or (v_idle not between 60 and 43200 and v_idle is distinct from v_old.idle_sign_out_minutes) then
      perform app.admin_fail('idle_invalid', 'Automatic sign-out is 1 hour to 30 days.');
    end if;
    if v_daily is not null and extract(second from v_daily) <> 0 then
      perform app.admin_fail('value_invalid', 'Give the daily sign-out time in hours and minutes.', '22023');
    end if;
    update public.tenant_settings set idle_sign_out_minutes = v_idle, daily_sign_out_time = v_daily
    where tenant_id = v_tenant;
    perform app.log_activity(v_tenant, 'access.sign_in_rules.updated', 'tenant_settings', v_tenant, null,
                             jsonb_build_object('idle_sign_out_minutes', v_old.idle_sign_out_minutes,
                                                'daily_sign_out_time', v_old.daily_sign_out_time),
                             jsonb_build_object('idle_sign_out_minutes', v_idle, 'daily_sign_out_time', v_daily));
    return jsonb_build_object('idle_sign_out_minutes', v_idle, 'daily_sign_out_time', v_daily);
  end if;

  perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
end;
$$;

revoke execute on function public.sign_in_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.sign_in_action(uuid, inet, text, jsonb) to service_role;

-- The Owner's sign-in rules screen reads them here.
create or replace function public.sign_in_rules() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('idle_sign_out_minutes', ts.idle_sign_out_minutes,
                            'daily_sign_out_time', to_char(ts.daily_sign_out_time, 'HH24:MI'),
                            'time_zone', ts.time_zone)
  from public.tenant_settings ts
  where ts.tenant_id = app.current_tenant_id() and app.session_user_id() is not null and app.is_owner()
$$;

revoke execute on function public.sign_in_rules() from public, anon;
grant execute on function public.sign_in_rules() to authenticated;
