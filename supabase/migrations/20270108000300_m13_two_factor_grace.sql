-- Standard 8.1 §5.7 "When a role becomes Mandatory" (DL-5943, card TC-P22M4-28). Until now a role that
-- became Mandatory counted from each person's next sign-in, so an open session could go on for days
-- without a second step. Now:
--   * whoever makes a role Mandatory gives a grace period: now, or 1 to 14 days (7 when nothing is said);
--   * open sessions work on until then; from that moment each one without a second step reads and saves
--     nothing until its person has given it. It is not signed out;
--   * the Super Admin role is Mandatory while any role is, and whoever saves it has two-factor of their
--     own first, so that they cannot shut themselves out;
--   * the people are told, with the day it starts.
-- Nobody is locked out: a person who has no way to give a second step keeps working (DL-3125).
-- Changes no row: a role that is Mandatory today stays in force as it is, from the next sign-in.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

alter table app_auth.role_two_factor
  add column mandatory_from timestamptz,
  add constraint role_two_factor_mandatory_from_check check (mandatory_from is null or mode = 'mandatory');
comment on column app_auth.role_two_factor.mandatory_from is
  'The end of the grace period of a Mandatory role. Null on a Mandatory role: in force already.';
alter table app_auth.sessions
  add column second_step_due_at timestamptz,
  add column step_started_at timestamptz,
  add column step_wrong_tries integer not null default 0;
comment on column app_auth.sessions.step_wrong_tries is
  'Wrong codes at the second step of a session that owed it, however often the step was started. The tenth ends the session.';
comment on column app_auth.sessions.second_step_due_at is
  'From this moment the open session does nothing until its second step is given. Null: it owes none.';
comment on column app_auth.sessions.step_started_at is
  'When the second step of a session that owed it was last put before the person.';
alter table app_auth.sign_in_state add column email_changed_at timestamptz;
comment on column app_auth.sign_in_state.email_changed_at is
  'When the person''s email address last changed. A code entered before it proves nothing about the new one.';
create function app.tg_staff_email_unproven() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into app_auth.sign_in_state (user_id, email_changed_at) values (new.user_id, now())
  on conflict (user_id) do update set email_changed_at = excluded.email_changed_at;
  return null;
end;
$$;
create trigger staff_profiles_email_unproven after update of email on public.staff_profiles
for each row when (old.email is distinct from new.email and new.user_id is not null) execute function app.tg_staff_email_unproven();

-- ---------------------------------------------------------------- what the database checks on every request
select pg_temp.change_function('app.session_user_id()',
$find$    and (not s.needs_code or s.code_verified_at is not null)
$find$,
$put$    and (not s.needs_code or s.code_verified_at is not null)
    -- A role became Mandatory while the session was open (standard 5.7, DL-5943).
    and (s.second_step_due_at is null or s.second_step_due_at > now())
$put$);
select pg_temp.change_function('app.auth_session_is_live(app_auth.sessions,integer)',
$find$     and (not p_s.needs_code or p_s.code_verified_at is not null)
$find$,
$put$     and (not p_s.needs_code or p_s.code_verified_at is not null)
     and (p_s.second_step_due_at is null or p_s.second_step_due_at > now())
$put$);
-- A session that stands at the second step: it has half an hour, whatever the idle limit is.
create function app.two_factor_at_step(p_s app_auth.sessions) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(p_s.second_step_due_at <= now() and p_s.needs_code and p_s.code_verified_at is null
                  and p_s.step_started_at > now() - interval '30 minutes', false)
$$;
-- A session that was left alone is idle first: a code does not bring it back.
select pg_temp.change_function('public.my_session()',
$find$      when v_s.needs_code and v_s.code_verified_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) then 'idle'
$find$,
$put$      when v_s.needs_code and v_s.code_verified_at is null and v_s.second_step_due_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) and not app.two_factor_at_step(v_s) then 'idle'
      when v_s.second_step_due_at <= now() then 'needs_code'
$put$);
select pg_temp.change_function('public.my_session()',
$find$                 and v_s.needs_code and v_s.code_verified_at is null;
$find$,
$put$                 and (v_s.needs_code and v_s.code_verified_at is null or coalesce(v_s.second_step_due_at <= now(), false));
$put$);
select pg_temp.change_function('public.my_session()',
$find$    'expires_at', v_expires,
$find$,
$put$    'expires_at', v_expires,
    'second_step_due_at', v_s.second_step_due_at,
$put$);
select pg_temp.change_function('public.my_suspended_company()',
$find$     or (v_s.needs_code and v_s.code_verified_at is null)
$find$,
$put$     or (v_s.needs_code and v_s.code_verified_at is null)
     or v_s.second_step_due_at <= now()
$put$);
-- The lists of devices keep a session that owes it: a stolen one must be seen to be signed out.
select pg_temp.change_function('app.auth_session_rows(uuid,uuid)',
$find$           'is_assistant', coalesce(s.is_ai_connector, false),
$find$,
$put$           'is_assistant', coalesce(s.is_ai_connector, false),
           'owes_second_step', coalesce(s.second_step_due_at <= now(), false),
$put$);
select pg_temp.change_function('app.auth_session_rows(uuid,uuid)',
$find$    and app.auth_session_is_live(s, ts.idle_sign_out_minutes)$find$,
$put$    and (app.auth_session_is_live(s, ts.idle_sign_out_minutes)
         or s.second_step_due_at <= now() and s.revoked_at is null
            and s.created_at > now() - interval '7 days' and (s.ends_at is null or s.ends_at > now())
            and (s.last_seen_at > now() - make_interval(mins => ts.idle_sign_out_minutes) or app.two_factor_at_step(s)))$put$);
select pg_temp.change_function('app.tg_audit_session_end()',
$find$not new.needs_code or new.code_verified_at is not null;$find$,
$put$not new.needs_code or new.code_verified_at is not null or new.second_step_due_at is not null;$put$);

-- ---------------------------------------------------------------- whether two-factor applies to a person
select pg_temp.change_function('app.two_factor_role(uuid)',
$find$ false, true, now())::app_auth.role_two_factor$find$,
$put$ false, true, now(), null)::app_auth.role_two_factor$put$);
select pg_temp.change_function('app.two_factor_state(uuid,boolean)',
$find$  v_applies := v_role.mode = 'mandatory' or (v_role.mode = 'optional' and v_on);
$find$,
$put$  -- During the grace period a person who has set it up, or had it on, gives the second step already.
  v_applies := case v_role.mode
    when 'mandatory' then coalesce(v_role.mandatory_from <= now(), true) or v_on or (v_app and 'app' = any (v_role.methods))
    when 'optional' then v_on
    else false end;
$put$);
select pg_temp.change_function('app.two_factor_state(uuid,boolean)',
$find$    'applies', v_applies,
$find$,
$put$    'applies', v_applies,
    'starts_at', case when v_role.mandatory_from > now() then v_role.mandatory_from end,
$put$);
-- A new password without the old one is for a sign-in by email code of the last 15 minutes. That was read
-- from code_verified_at, which a second step given later moves too: now from the sign-in itself.
select pg_temp.change_function('app.auth_session_is_recovery(uuid)',
$find$                   and s.code_verified_at > now() - interval '15 minutes'$find$,
$put$                   and s.code_verified_at is not null and s.second_step is null
                   and s.created_at > now() - interval '15 minutes'$put$);
-- A Mandatory role gets no password reset by email, in the grace period neither.
select pg_temp.change_function('app.auth_session_is_recovery(uuid)',
$find$                   and not coalesce((app.two_factor_state(s.staff_id, true) ->> 'applies')::boolean, false))$find$,
$put$                   and not coalesce((app.two_factor_state(s.staff_id, true) ->> 'applies')::boolean, false)
                   and coalesce(app.two_factor_state(s.staff_id, true) ->> 'mode', '') <> 'mandatory')$put$);

-- Can this person give a second step with what they have set up: the app, or an email code after their
-- password. The address of today must have proved itself by a code that was entered: it may be wrong.
create function app.two_factor_ready(p_tf jsonb, p_user_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((p_tf -> 'methods') ? 'app' and (p_tf ->> 'has_app')::boolean, false)
      or coalesce((p_tf -> 'methods') ? 'email', false)
         and exists (select 1 from app_auth.credentials k where k.user_id = p_user_id and k.password_hash is not null)
         and exists (select 1 from app_auth.sign_in_codes c
                     where c.user_id = p_user_id and c.used_at is not null
                       and c.created_at > coalesce((select st.email_changed_at from app_auth.sign_in_state st
                                                    where st.user_id = p_user_id), '-infinity'))
$$;

-- ---------------------------------------------------------------- a sign-in during the grace period
select pg_temp.change_function('public.auth_start_session(text,uuid,uuid,inet,text,boolean,text,text,boolean)',
$find$    v_tf := app.two_factor_state(v_sp.id, p_email_ready);
$find$,
$put$    -- A role made Mandatory at this very moment waits for this sign-in, or this sign-in for it.
    perform pg_advisory_xact_lock_shared(hashtextextended('homedesk.two_factor:' || v_sp.tenant_id, 0));
    v_tf := app.two_factor_state(v_sp.id, p_email_ready);
$put$);
select pg_temp.change_function('public.auth_start_session(text,uuid,uuid,inet,text,boolean,text,text,boolean)',
$find$                                   ip_address, device_label, needs_password_change, signed_in_by, place, ends_at,
                                   second_step)
$find$,
$put$                                   ip_address, device_label, needs_password_change, signed_in_by, place, ends_at,
                                   second_step, second_step_due_at)
$put$);
select pg_temp.change_function('public.auth_start_session(text,uuid,uuid,inet,text,boolean,text,text,boolean)',
$find$            app.auth_clean_place(p_place), app.auth_daily_sign_out_after(v_sp.tenant_id, now()), v_step);
$find$,
$put$            app.auth_clean_place(p_place), app.auth_daily_sign_out_after(v_sp.tenant_id, now()), v_step,
            case when v_step is null and v_trust is null and v_tf -> 'methods' <> '[]'::jsonb
                 then (v_tf ->> 'starts_at')::timestamptz end);
$put$);

-- ---------------------------------------------------------------- the second step of an open session
select pg_temp.change_function('app.two_factor_waiting(uuid)',
$find$    and s.created_at > now() - interval '30 minutes'$find$,
$put$    and coalesce(s.step_started_at, s.created_at) > now() - interval '30 minutes'$put$);
select pg_temp.change_function('app.two_factor_pass(app_auth.sessions,text,text)',
$find$  update app_auth.sessions set code_verified_at = now(), last_seen_at = now() where$find$,
$put$  update app_auth.sessions set code_verified_at = now(), last_seen_at = now(), second_step_due_at = null, step_started_at = null, step_wrong_tries = 0
  where$put$);
select pg_temp.change_function('public.auth_verify_session_code(uuid,text,inet)',
$find$    update app_auth.sessions set code_verified_at = now(), last_seen_at = now() where$find$,
$put$    update app_auth.sessions set code_verified_at = now(), last_seen_at = now(), second_step_due_at = null, step_started_at = null, step_wrong_tries = 0
    where$put$);
select pg_temp.change_function('public.auth_resend_session_code(uuid,inet)',
$find$  if (select count(*) from app_auth.sign_in_codes c where c.session_id = p_session_id) >= 3 then$find$,
$put$  if (select count(*) from app_auth.sign_in_codes c where c.session_id = p_session_id
        and c.created_at >= coalesce(v_s.step_started_at, v_s.created_at)) >= 3 then$put$);
-- Ten wrong codes in one session end it. Its page can start anew for days, so the limit of each start is not enough.
create function app.two_factor_wrong_try(p_session_id uuid) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_ended boolean;
begin
  update app_auth.sessions
  set step_wrong_tries = step_wrong_tries + 1,
      revoked_at = case when step_wrong_tries >= 9 then now() end,
      revoked_reason = case when step_wrong_tries >= 9 then 'too_many_code_tries' end
  where session_id = p_session_id and revoked_at is null and second_step_due_at is not null
  returning revoked_at is not null into v_ended;
  return coalesce(v_ended, false);
end;
$$;
select pg_temp.change_function('app.two_factor_fail(app_auth.sessions,inet)',
$find$  return jsonb_build_object('outcome', 'wrong');
$find$,
$put$  if app.two_factor_wrong_try(p_s.session_id) then
    return jsonb_build_object('outcome', 'too_many');
  end if;
  return jsonb_build_object('outcome', 'wrong');
$put$);
select pg_temp.change_function('public.auth_verify_session_code(uuid,text,inet)',
$find$  elsif v_outcome = 'too_many' then
$find$,
$put$  elsif v_outcome = 'wrong' then
    if app.two_factor_wrong_try(p_session_id) then
      v_outcome := 'too_many';
    end if;
  elsif v_outcome = 'too_many' then
$put$);
-- A reset signs the person out everywhere (standard 5.7): the phone that was lost may hold an open session,
-- and that session must not be the one to set up the new app.
select pg_temp.change_function('app.two_factor_reset(public.staff_profiles,text,text)',
$find$    delete from app_auth.trusted_devices where user_id = p_sp.user_id;
$find$,
$put$    delete from app_auth.trusted_devices where user_id = p_sp.user_id;
    perform app.auth_revoke_sessions(p_sp.user_id, 'signed_out_everywhere');
$put$);
-- From the email code back to the app: in an open session also to setting the app up, because the
-- email address may be wrong.
select pg_temp.change_function('public.auth_two_factor_step(uuid,boolean)',
$find$(v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean,$find$,
$put$(v_tf -> 'methods') ? 'app'
                   and ((v_tf ->> 'has_app')::boolean or v_s.second_step_due_at is not null),$put$);
select pg_temp.change_function('public.auth_two_factor_step(uuid,boolean)',
$find$    'step', v_s.second_step,
$find$,
$put$    'step', v_s.second_step,
    -- An open session was sent here: the page says why, and no code went out yet.
    'owed', v_s.second_step_due_at is not null,
    'code_sent', exists (select 1 from app_auth.sign_in_codes c
                         where c.session_id = v_s.session_id and c.used_at is null and c.cancelled_at is null),
$put$);
select pg_temp.change_function('public.auth_two_factor_use_app(uuid)',
$find$  if not ((v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean) then$find$,
$put$  if not ((v_tf -> 'methods') ? 'app' and ((v_tf ->> 'has_app')::boolean or v_s.second_step_due_at is not null)) then$put$);
select pg_temp.change_function('public.auth_two_factor_use_app(uuid)',
$find$  update app_auth.sessions set second_step = 'app' where$find$,
$put$  update app_auth.sessions set second_step = case when (v_tf ->> 'has_app')::boolean then 'app' else 'app_setup' end where$put$);

-- Somebody of the role who signs in by email code alone could not go on where email codes are the only
-- second step: two email codes are never enough (standard 5.7). The saver themselves is asked to be ready.
create function app.two_factor_without_password(p_role_id uuid, p_methods text[], p_saver uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_methods = array['email'] and exists (
    select 1 from public.staff_profiles sp
    where sp.role_id = p_role_id and sp.status <> 'disabled' and sp.user_id is not null and sp.email is not null
      and sp.id <> p_saver
      and not exists (select 1 from app_auth.credentials k where k.user_id = sp.user_id and k.password_hash is not null))
$$;

-- What a session owed is dropped: it goes on as it was before. Of one role, or of one person; not of a
-- person who still uses two-factor and has a way to give it.
create function app.two_factor_release(p_tenant_id uuid, p_role_id uuid, p_staff_id uuid, p_email_ready boolean) returns void
language sql volatile security definer
set search_path = ''
as $$
  update app_auth.sessions s
  set needs_code = case when w.waits then s.signed_in_by = 'code' else s.needs_code end,
      code_verified_at = case when w.waits then case when s.signed_in_by = 'code' then s.created_at end else s.code_verified_at end,
      second_step = case when w.waits then null else s.second_step end,
      second_step_due_at = null, step_started_at = null, step_wrong_tries = 0
  from (select x.session_id, x.staff_id, x.needs_code and x.code_verified_at is null and x.step_started_at is not null as waits
        from app_auth.sessions x
        where x.tenant_id = p_tenant_id and x.second_step_due_at is not null and x.revoked_at is null
          and (p_staff_id is null or x.staff_id = p_staff_id)
          and (p_role_id is null or x.staff_id in (select sp.id from public.staff_profiles sp
                                                   where sp.tenant_id = p_tenant_id and sp.role_id = p_role_id))) w
       cross join lateral (select app.two_factor_state(w.staff_id, p_email_ready) as tf) t
  where s.session_id = w.session_id
    and (not coalesce((t.tf ->> 'applies')::boolean, false) or t.tf -> 'methods' = '[]'::jsonb)
$$;

-- The code page asks: does this session owe a second step, and which one? Puts it before the person;
-- after half an hour without an answer it starts anew. No code is sent by opening the page.
create function public.auth_two_factor_owe(p_session_id uuid, p_email_ready boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s    app_auth.sessions%rowtype;
  v_tf   jsonb;
  v_step text;
begin
  -- The person first: two of their devices may be let go at the same moment.
  perform 1 from public.staff_profiles sp
  where sp.id = (select s.staff_id from app_auth.sessions s where s.session_id = p_session_id and s.second_step_due_at <= now())
  for no key update;
  select * into v_s from app_auth.sessions s
  where s.session_id = p_session_id and s.kind = 'staff' and s.revoked_at is null and s.second_step_due_at <= now()
  for update;
  if not found
     or v_s.created_at <= now() - interval '7 days' or v_s.ends_at <= now()
     or v_s.last_seen_at <= now() - make_interval(mins => coalesce(
          (select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30))
        and not app.two_factor_at_step(v_s) then
    return jsonb_build_object('outcome', 'nothing');
  end if;
  v_tf := app.two_factor_state(v_s.staff_id, p_email_ready);
  if not coalesce((v_tf ->> 'applies')::boolean, false) or v_tf -> 'methods' = '[]'::jsonb then
    -- It no longer applies, or there is no way to give it: nobody is locked out (DL-3125).
    if coalesce((v_tf ->> 'applies')::boolean, false) then
      perform app.log_activity(v_s.tenant_id, 'access.two_factor.skipped', 'staff_profiles', v_s.staff_id, null, null,
                               jsonb_build_object('reason', 'email_not_ready'));
    end if;
    perform app.two_factor_release(v_s.tenant_id, null, v_s.staff_id, p_email_ready);
    return jsonb_build_object('outcome', 'released');
  end if;
  -- It stands at a step that the person can still give. If the app was set up on another device meanwhile,
  -- it starts anew with the app code.
  if app.two_factor_at_step(v_s) and (case v_s.second_step
       when 'app' then (v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean
       when 'app_setup' then (v_tf -> 'methods') ? 'app' and not (v_tf ->> 'has_app')::boolean
       else (v_tf -> 'methods') ? 'email' end) then
    return jsonb_build_object('outcome', 'waiting');
  end if;
  v_step := case
    when (v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean then 'app'
    when (v_tf -> 'methods') ? 'app' then 'app_setup'
    when v_s.signed_in_by = 'password' then 'email'
  end;
  if v_step is null then
    -- Never an email code after an email code (standard 5.7).
    return jsonb_build_object('outcome', 'use_password');
  end if;
  update app_auth.sign_in_codes set cancelled_at = now()
  where session_id = p_session_id and used_at is null and cancelled_at is null;
  update app_auth.sessions
  set needs_code = true, code_verified_at = null, second_step = v_step, step_started_at = now(), last_seen_at = now()
  where session_id = p_session_id;
  return jsonb_build_object('outcome', 'waiting');
end;
$$;

-- ---------------------------------------------------------------- a role becomes Mandatory
-- Its open sessions without a second step owe it from p_from, and its people are told. A person who has
-- no way to give one is left out.
create function app.two_factor_start(p_tenant_id uuid, p_role_id uuid, p_from timestamptz, p_was text, p_by uuid, p_email_ready boolean)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_person record;
  v_tf     jsonb;
  v_rs     jsonb := app.regional_for(p_tenant_id);
  v_local  timestamp := p_from at time zone (v_rs ->> 'time_zone');
  v_text   text := app.fmt_date(v_local::date, v_rs) || ', ' || app.fmt_time(v_local::time, v_rs);
begin
  for v_person in
    select sp.id, sp.user_id from public.staff_profiles sp
    where sp.tenant_id = p_tenant_id and sp.role_id = p_role_id and sp.status <> 'disabled' and sp.user_id is not null
    order by sp.id
  loop
    v_tf := app.two_factor_state(v_person.id, p_email_ready);
    continue when v_tf -> 'methods' = '[]'::jsonb;
    -- The alert first: it takes the person's row, as every other change of a person does before their sessions.
    if v_person.id is distinct from p_by and not (p_was = 'optional' and (v_tf ->> 'user_on')::boolean) then
      perform app.notify(p_tenant_id, v_person.id, 'access.two_factor_required', jsonb_build_object('from', v_text),
                         'staff_profiles', v_person.id, '/me');
    end if;
    update app_auth.sessions s set second_step_due_at = p_from
    where s.user_id = v_person.user_id and s.kind = 'staff' and s.revoked_at is null and not s.is_ai_connector
      and not (s.needs_code and s.code_verified_at is null)
      and not (s.second_step is not null and s.code_verified_at is not null)
      and not exists (select 1 from app_auth.trusted_devices td where td.session_id = s.session_id and td.user_id = s.user_id);
  end loop;
end;
$$;

select pg_temp.change_function('app.notification_catalogue()',
  $f$  select * from (values
$f$,
  $f$  select * from (values
    ('access.two_factor_required', false, array['from']),
$f$);

select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$  v_clashes jsonb;
begin
$find$,
$put$  v_clashes jsonb;
  v_grace  integer;
  v_from   timestamptz;
  v_own    app_auth.role_two_factor;
  v_own_from timestamptz;
  v_passed boolean;
begin
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$    -- {role_id, mode, methods, remember_days, self_off, backup_codes, email_ready}. The Super Admin
    -- role's two-factor section is the one part of it that may change.
$find$,
$put$    -- {role_id, mode, methods, remember_days, self_off, backup_codes, email_ready, grace_days}. The Super
    -- Admin role's two-factor section is the one part of it that may change. grace_days counts only
    -- when the role becomes Mandatory: 0 is now, 7 when it is not given.
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$    select * into v_rt from app_auth.role_two_factor where role_id = nullif(p_args ->> 'role_id', '')::uuid for update;
$find$,
$put$    perform pg_advisory_xact_lock(hashtextextended('homedesk.two_factor:' || v_tenant, 0));
    select * into v_rt from app_auth.role_two_factor where role_id = nullif(p_args ->> 'role_id', '')::uuid for update;
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$      v_days := (p_args ->> 'remember_days')::integer;
$find$,
$put$      v_days := (p_args ->> 'remember_days')::integer;
      v_grace := coalesce((p_args ->> 'grace_days')::integer, 7);
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$       or v_days is null or v_days not between 0 and 30 then
$find$,
$put$       or v_days is null or v_days not between 0 and 30 or v_grace not between 0 and 14 then
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$    insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes, updated_at)
$find$,
$put$    -- The Super Admin can change every other setting, so their role is covered while any role is.
    if v_mode <> 'mandatory' and app.auth_is_owner_role(v_rt.role_id)
       and exists (select 1 from app_auth.role_two_factor r
                   where r.tenant_id = v_tenant and r.role_id <> v_rt.role_id and r.mode = 'mandatory'
                     and not app.auth_is_owner_role(r.role_id)) then
      perform app.admin_fail('super_admin_covered', 'The Super Admin role stays Mandatory while another role is.');
    end if;
    if v_mode = 'mandatory' and app.two_factor_without_password(v_rt.role_id, v_methods, v_me) then
      perform app.admin_fail('password_missing', 'Somebody in this role has no password yet: allow the authenticator app.');
    end if;
    -- The date of a role that is Mandatory already does not move.
    v_from := case when v_mode <> 'mandatory' then null
                   when v_rt.mode = 'mandatory' then v_rt.mandatory_from
                   else now() + make_interval(days => v_grace) end;
    insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes, updated_at,
                                          mandatory_from)
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$                 else v_rt.backup_codes end, now())
    on conflict (role_id) do update
$find$,
$put$                 else v_rt.backup_codes end, now(), v_from)
    on conflict (role_id) do update
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$        self_off = excluded.self_off, backup_codes = excluded.backup_codes, updated_at = now();
$find$,
$put$        self_off = excluded.self_off, backup_codes = excluded.backup_codes, updated_at = now(),
        mandatory_from = excluded.mandatory_from;
    if v_mode = 'mandatory' and v_rt.mode <> 'mandatory' then
      perform app.two_factor_start(v_tenant, v_rt.role_id, v_from, v_rt.mode, v_me, v_ready);
    elsif v_mode <> 'mandatory' then
      perform app.two_factor_release(v_tenant, v_rt.role_id, null, v_ready);
    end if;
    -- The Super Admin roles with it, no later than the role itself.
    if v_mode = 'mandatory' and not app.auth_is_owner_role(v_rt.role_id) then
      for v_own in
        select o.* from public.roles r cross join lateral (select (app.two_factor_role(r.id)).*) o
        where r.tenant_id = v_tenant and app.auth_is_owner_role(r.id)
      loop
        continue when v_own.mode = 'mandatory'
          and (v_rt.mode = 'mandatory' or v_own.mandatory_from is null
               or v_from is not null and v_own.mandatory_from <= v_from);
        -- The role was Mandatory before this rule: the Super Admins get their days from now.
        v_own_from := case when v_rt.mode = 'mandatory' then now() + make_interval(days => v_grace) else v_from end;
        if v_own.methods = array['email'] and not v_ready then
          perform app.admin_fail('email_not_ready', 'Email sending is not set up yet: allow the authenticator app.');
        end if;
        if app.two_factor_without_password(v_own.role_id, v_own.methods, v_me) then
          perform app.admin_fail('password_missing', 'Somebody in the Super Admin role has no password yet: allow the authenticator app.');
        end if;
        insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes, updated_at,
                                              mandatory_from)
        values (v_own.role_id, v_tenant, 'mandatory', v_own.methods, v_own.remember_days, false, v_own.backup_codes, now(), v_own_from)
        on conflict (role_id) do update
        set mode = 'mandatory', self_off = false, updated_at = now(), mandatory_from = excluded.mandatory_from;
        perform app.two_factor_start(v_tenant, v_own.role_id, coalesce(v_own_from, now()), v_own.mode, v_me, v_ready);
        perform app.log_activity(v_tenant, 'access.role.two_factor_changed', 'roles', v_own.role_id, null,
                                 jsonb_build_object('mode', v_own.mode, 'mandatory_from', v_own.mandatory_from),
                                 jsonb_build_object('mode', 'mandatory', 'mandatory_from', v_own_from, 'because_of_role', v_rt.role_id));
      end loop;
    end if;
    -- Whoever saves a setting that covers themselves has it set up first: nobody shuts themselves out.
    if (select (s.tf ->> 'mode' = 'mandatory' or (s.tf ->> 'applies')::boolean) and not app.two_factor_ready(s.tf, v_user)
        from (select app.two_factor_state(v_me, v_ready) as tf) s) then
      perform app.admin_fail('two_factor_first', 'Set up two-step sign-in for yourself first.');
    end if;
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$                                                'self_off', v_rt.self_off, 'backup_codes', v_rt.backup_codes),
$find$,
$put$                                                'self_off', v_rt.self_off, 'backup_codes', v_rt.backup_codes,
                                                'mandatory_from', v_rt.mandatory_from),
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$                                                        'self_off', r.self_off, 'backup_codes', r.backup_codes)
$find$,
$put$                                                        'self_off', r.self_off, 'backup_codes', r.backup_codes,
                                                        'mandatory_from', r.mandatory_from)
$put$);
create function app.two_factor_passed(p_session_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app_auth.sessions s
                 where s.session_id = p_session_id
                   and (s.second_step is not null and s.code_verified_at is not null
                        or exists (select 1 from app_auth.trusted_devices td
                                   where td.session_id = s.session_id and td.user_id = s.user_id)))
$$;
-- Where no sign-in asks for the app, a sign-in of the last 15 minutes is the proof that it is the person.
create function app.two_factor_just_signed_in(p_session_id uuid, p_tf jsonb) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select not coalesce((p_tf ->> 'applies')::boolean, false)
     and exists (select 1 from app_auth.sessions s
                 where s.session_id = p_session_id and s.created_at > now() - interval '15 minutes')
$$;
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$      perform app.admin_fail('not_allowed', 'Backup codes are for Super Admins.', '42501');
    end if;
$find$,
$put$      perform app.admin_fail('not_allowed', 'Backup codes are for Super Admins.', '42501');
    end if;
    -- A backup code opens the second step, so making them asks for the same as replacing the app.
    if (v_tf ->> 'has_app')::boolean and not app.two_factor_passed(p_session_id)
       and not app.two_factor_just_signed_in(p_session_id, v_tf) then
      perform app.admin_fail('app_in_use', 'Sign out and sign in again, then make the backup codes.');
    end if;
$put$);
-- A Super Admin may always set up the app: it is the way out when their role names email codes only.
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$    if not ((v_tf -> 'role_methods') ? 'app') then
      perform app.admin_fail('not_allowed', 'Your role does not use the authenticator app.', '42501');
    end if;
$find$,
$put$    if not ((v_tf -> 'role_methods') ? 'app' or (v_tf ->> 'is_super_admin')::boolean) then
      perform app.admin_fail('not_allowed', 'Your role does not use the authenticator app.', '42501');
    end if;
    -- Whoever holds only an open session does not put their own app in the place of the person's.
    v_passed := app.two_factor_passed(p_session_id);
    if (v_tf ->> 'has_app')::boolean and not v_passed and not app.two_factor_just_signed_in(p_session_id, v_tf) then
      perform app.admin_fail('app_in_use', 'Sign out and sign in again, then set up the new app.');
    end if;
$put$);
select pg_temp.change_function('public.sign_in_action(uuid,inet,text,jsonb)',
$find$    delete from app_auth.trusted_devices where user_id = v_user;
    perform app.log_activity(v_tenant, 'access.two_factor.app_set_up'$find$,
$put$    delete from app_auth.trusted_devices where user_id = v_user;
    -- The first set-up, or a new app in a session that gave a second step: the code just entered is this
    -- session's second step, also for a role that starts to ask later. Other devices give one when it starts.
    if v_passed or not (v_tf ->> 'has_app')::boolean then
      update app_auth.sessions
      set needs_code = true, code_verified_at = now(), second_step = 'app', second_step_due_at = null, step_started_at = null, step_wrong_tries = 0
      where session_id = p_session_id;
    end if;
    perform app.log_activity(v_tenant, 'access.two_factor.app_set_up'$put$);

-- A person who moves to a role that does not ask for it owes nothing. The other way counts from their
-- next sign-in (standard 5.7).
create function app.tg_staff_role_releases_two_factor() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if (app.two_factor_role(new.role_id)).mode <> 'mandatory' then
    perform app.two_factor_release(new.tenant_id, null, new.id, true);
  end if;
  return null;
end;
$$;
create trigger staff_profiles_role_releases_two_factor after update of role_id on public.staff_profiles
for each row when (old.role_id is distinct from new.role_id) execute function app.tg_staff_role_releases_two_factor();

-- ---------------------------------------------------------------- what every page can say during the grace period
-- Null for everybody whose session owes nothing, and for a person who has set the app up already.
create function app.my_two_factor_notice() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s  app_auth.sessions%rowtype;
  v_tf jsonb;
begin
  select * into v_s from app_auth.sessions s
  where s.session_id = app.auth_my_session_id() and s.user_id = auth.uid() and s.second_step_due_at > now();
  if not found then
    return null;
  end if;
  v_tf := app.two_factor_state(v_s.staff_id, true);
  if (v_tf -> 'role_methods') ? 'app' and (v_tf ->> 'has_app')::boolean then
    return null;
  end if;
  return jsonb_build_object('starts_at', v_s.second_step_due_at, 'set_up', (v_tf -> 'role_methods') ? 'app');
end;
$$;
select pg_temp.change_function('public.my_access()',
$find$    'permissions', v_perms);
$find$,
$put$    'two_factor', app.my_two_factor_notice(),
    'permissions', v_perms);
$put$);

-- ---------------------------------------------------------------- what the role page shows
select pg_temp.change_function('public.access_role_two_factor(uuid)',
$find$                            'is_super_admin_role', app.auth_is_owner_role(r.id))
$find$,
$put$                            'is_super_admin_role', app.auth_is_owner_role(r.id),
                            'starts_at', case when rt.mandatory_from > now() then rt.mandatory_from end,
                            'covered', app.auth_is_owner_role(r.id) and exists (
                              select 1 from app_auth.role_two_factor o
                              where o.tenant_id = r.tenant_id and o.mode = 'mandatory' and not app.auth_is_owner_role(o.role_id)),
                            -- What the reader can give, and what their own role allows: they are covered too.
                            'my_ways', to_jsonb(array(
                              select w from unnest(array['app', 'email']) w
                              where app.two_factor_ready(app.two_factor_state(app.current_staff_id(), true)
                                                         || jsonb_build_object('methods', jsonb_build_array(w)), app.session_user_id()))),
                            'my_role_methods', (select to_jsonb((app.two_factor_role(me.role_id)).methods)
                                                from public.staff_profiles me where me.id = app.current_staff_id()))
$put$);

revoke execute on function app.two_factor_ready(jsonb, uuid), app.two_factor_release(uuid, uuid, uuid, boolean),
  app.two_factor_at_step(app_auth.sessions), app.tg_staff_email_unproven(),
  app.two_factor_wrong_try(uuid), app.two_factor_without_password(uuid, text[], uuid), app.two_factor_passed(uuid),
  app.two_factor_just_signed_in(uuid, jsonb),
  app.two_factor_start(uuid, uuid, timestamptz, text, uuid, boolean), app.tg_staff_role_releases_two_factor(),
  app.my_two_factor_notice()
from public, anon, authenticated;
revoke execute on function public.auth_two_factor_owe(uuid, boolean) from public, anon, authenticated;
grant execute on function public.auth_two_factor_owe(uuid, boolean) to service_role;

drop function pg_temp.change_function(regprocedure, text, text, integer);
