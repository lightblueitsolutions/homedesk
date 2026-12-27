-- Standard 8.1 §5.7 "Weakening two-factor" (DL-5872, card TC-P22M13-30). Making the two-step sign-in of a role
-- weaker asks for a second step of the last 5 minutes, given on the same device: Mandatory to Optional or Off, Optional to
-- Off (else the others could be done in two saves), letting people turn it off themselves, taking away the authenticator
-- app, more days to remember a computer, and email codes for the Super Admin role beside the app that was alone. So an
-- open screen or a stolen session cannot lower the protection of a company, not even with the mailbox next to it. For
-- the same reason a Super Admin who can give a second step already gives it before another app or new backup codes take
-- its place, and before they turn their own off. Changes no row.
-- A long read must not make every page wait behind this: rather fail and go again.
set local lock_timeout = '5s';

alter table app_auth.sessions add column fresh_step_at timestamptz;
comment on column app_auth.sessions.fresh_step_at is
  'When the person last gave a second step in this open session to confirm a change. Counts for 5 minutes.';

create function app.two_factor_is_fresh(p_session_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app_auth.sessions s
                 where s.session_id = p_session_id
                   and (s.fresh_step_at > now() - interval '5 minutes'
                        or s.second_step is not null and s.code_verified_at > now() - interval '5 minutes'))
$$;
revoke all on function app.two_factor_is_fresh(uuid) from public, anon, authenticated;

-- Email codes are a way that this person has: they used one at their present address and have a password.
create function app.two_factor_email_known(p_user uuid, p_email_ready boolean) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(p_email_ready, false) and app.two_factor_ready('{"methods": ["email"]}', p_user)
     and exists (select 1 from public.staff_profiles sp where sp.user_id = p_user and sp.email is not null)
$$;
revoke all on function app.two_factor_email_known(uuid, boolean) from public, anon, authenticated;

-- How the person of this session gives it: with the app; with an email code if they came in with a password (never an
-- email code after an email code) and the address is older than this session. With an app the email code stands in only
-- where sign-in itself takes it, or asks for no second step at all: the phone may be lost. The address is then older than
-- the app too, else whoever holds an open session could give a first address and come back with it. The first is the
-- usual one.
create function app.two_factor_fresh_ways(p_session_id uuid, p_email_ready boolean) returns text[]
language sql stable security definer
set search_path = ''
as $$
  select array_remove(array[
           case when (t.tf ->> 'has_app')::boolean then 'app' end,
           case when s.signed_in_by = 'password' and app.two_factor_email_known(s.user_id, p_email_ready)
                     and coalesce((select st.email_changed_at < least(s.created_at, (select a.confirmed_at from app_auth.totp a where a.user_id = s.user_id))
                                   from app_auth.sign_in_state st where st.user_id = s.user_id), true)
                     and (not (t.tf ->> 'has_app')::boolean or not (t.tf ->> 'applies')::boolean or (t.tf -> 'methods') ? 'email')
                then 'email' end], null)
  from app_auth.sessions s
  cross join lateral (select app.two_factor_state(s.staff_id, p_email_ready) as tf) t
  where s.session_id = p_session_id and s.kind = 'staff' and not s.is_ai_connector
$$;
revoke all on function app.two_factor_fresh_ways(uuid, boolean) from public, anon, authenticated;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'fresh second step: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$    -- The date of a role that is Mandatory already does not move.
$a$,
$a$    -- Weaker than it stands: a fresh second step first (DL-5872).
    if (v_rt.mode = 'mandatory' and v_mode <> 'mandatory' or v_rt.mode <> 'off' and v_mode = 'off'
        or v_mode = 'optional' and coalesce((p_args ->> 'self_off')::boolean, false) and not v_rt.self_off and v_rt.mode <> 'off'
        or v_mode <> 'off' and v_rt.mode <> 'off'
           and ('app' = any (v_rt.methods) and not 'app' = any (v_methods) or v_days > v_rt.remember_days
                or app.auth_is_owner_role(v_rt.role_id) and 'email' = any (v_methods) and not 'email' = any (v_rt.methods)))
       and not app.two_factor_is_fresh(p_session_id) then
      if coalesce(cardinality(app.two_factor_fresh_ways(p_session_id, v_ready)), 0) = 0 then
        perform app.admin_fail('two_factor_first', 'Set up two-step sign-in for yourself first.');
      end if;
      perform app.admin_fail('fresh_step_needed', 'Confirm with your second step first.');
    end if;
    -- The date of a role that is Mandatory already does not move.
$a$);
select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$  elsif p_action = 'my_backup_codes' then
$a$,
$a$  elsif p_action = 'fresh_step' then
    -- {email_ready, by}: how I give a second step now; by "email" asks for the email code in place of the
    -- app. For the server alone: it checks the code of the app against the secret, or sends the email
    -- code. Neither goes to the browser.
    v_methods := coalesce(app.two_factor_fresh_ways(p_session_id, v_ready), '{}');
    v_mode := case when p_args ->> 'by' = 'email' and 'email' = any (v_methods) then 'email' else v_methods[1] end;
    if v_mode = 'app' then
      return (select jsonb_build_object('how', 'app', 'secret_enc', t.secret_enc, 'last_step', t.last_step,
                                        'or_email', 'email' = any (v_methods))
              from app_auth.totp t where t.user_id = v_user);
    elsif v_mode = 'email' then
      if not app.auth_code_quota_ok('session', v_user) then
        return jsonb_build_object('how', 'email', 'outcome', 'too_many_codes');
      end if;
      return jsonb_build_object('how', 'email', 'outcome', 'send', 'code', app.auth_issue_code(v_user, p_session_id, p_ip) ->> 'code',
                                'email', (select sp.email from public.staff_profiles sp where sp.id = v_me));
    end if;
    return jsonb_build_object('how', 'none');

  elsif p_action = 'fresh_step_give' then
    -- {step} the 30-second step of a right code of the app (null: the code was wrong), or {code} from the email.
    -- A wrong code counts as at sign-in, so the answer says so and nothing is raised.
    if app.auth_address_blocked_until(p_ip) is not null then
      return jsonb_build_object('outcome', 'address_blocked');
    end if;
    v_methods := coalesce(app.two_factor_fresh_ways(p_session_id, true), '{}');
    v_mode := case when p_args ? 'code' then 'email' else 'app' end;
    if v_mode = 'email' and 'email' = any (v_methods) then
      v_name := app.auth_check_code((select c.id from app_auth.sign_in_codes c
                                     where c.session_id = p_session_id and c.purpose = 'sign_in' and c.used_at is null and c.cancelled_at is null
                                     order by c.created_at desc limit 1), p_args ->> 'code', p_ip);
      if v_name in ('wrong', 'too_many') then
        perform app.log_activity(v_tenant, 'access.two_factor.failed', 'staff_profiles', v_me, null, null,
                                 jsonb_build_object('step', 'email'));
      end if;
    elsif p_args ? 'step' and 'app' = any (v_methods) then
      if p_args ->> 'step' is not null then
        update app_auth.totp set last_step = (p_args ->> 'step')::bigint
        where user_id = v_user and last_step < (p_args ->> 'step')::bigint returning true into v_on;
      end if;
      if not coalesce(v_on, false) then
        select * into v_target from app_auth.sessions where session_id = p_session_id;
        v_target.second_step := 'app';
        return app.two_factor_fail(v_target, p_ip);
      end if;
      v_name := 'ok';
    else
      return jsonb_build_object('outcome', 'expired');
    end if;
    if v_name = 'ok' then
      update app_auth.sessions set fresh_step_at = now() where session_id = p_session_id;
      update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_user;
      perform app.log_activity(v_tenant, 'access.two_factor.confirmed', 'staff_profiles', v_me, null, null,
                               jsonb_build_object('method', v_mode));
    end if;
    return jsonb_build_object('outcome', v_name);

  elsif p_action = 'my_backup_codes' then
$a$);

-- A new app gives the "fresh" step from then on, and backup codes open the second step at sign-in. So a Super Admin,
-- who alone can weaken a role, gives a fresh one before they are replaced or added to. The first way of all is free.
create function app.two_factor_replace_check(p_session_id uuid, p_tf jsonb, p_user uuid, p_email_ready boolean) returns void
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if (p_tf ->> 'is_super_admin')::boolean and ((p_tf ->> 'has_app')::boolean or app.two_factor_email_known(p_user, p_email_ready))
     and not app.two_factor_is_fresh(p_session_id) then
    if coalesce(cardinality(app.two_factor_fresh_ways(p_session_id, p_email_ready)), 0) = 0 then
      perform app.admin_fail('app_in_use', 'Sign out and sign in again, then do this.');
    end if;
    perform app.admin_fail('fresh_step_needed', 'Confirm with your second step first.');
  end if;
end;
$$;
revoke all on function app.two_factor_replace_check(uuid, jsonb, uuid, boolean) from public, anon, authenticated;

select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$    if char_length(coalesce(p_args ->> 'secret_enc', '')) not between 20 and 400 or (p_args ->> 'step') is null then
$a$,
$a$    perform app.two_factor_replace_check(p_session_id, v_tf, v_user, v_ready);
    -- {check}: the page asks before it shows a new key.
    if (p_args ->> 'check')::boolean then
      return jsonb_build_object('saved', false);
    end if;
    if char_length(coalesce(p_args ->> 'secret_enc', '')) not between 20 and 400 or (p_args ->> 'step') is null then
$a$);
select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$    if jsonb_typeof(p_args -> 'hashes') <> 'array' or jsonb_array_length(p_args -> 'hashes') <> 10
$a$,
$a$    perform app.two_factor_replace_check(p_session_id, v_tf, v_user, v_ready);
    if jsonb_typeof(p_args -> 'hashes') <> 'array' or jsonb_array_length(p_args -> 'hashes') <> 10
$a$);

-- And before a Super Admin turns their own off, because an email code could then stand in for the app.
select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$    if v_on and not ((v_tf -> 'methods') ? 'email' or (v_tf ->> 'has_app')::boolean) then
$a$,
$a$    if not v_on and (v_tf ->> 'user_on')::boolean then
      perform app.two_factor_replace_check(p_session_id, v_tf, v_user, v_ready);
    end if;
    if v_on and not ((v_tf -> 'methods') ? 'email' or (v_tf ->> 'has_app')::boolean) then
$a$);

-- The same wall where an open screen is sent to the second step because its role became Mandatory: a Super Admin who
-- uses email codes gives that code there, and sets up an app afterwards. Else the holder of the screen would make the
-- role Mandatory and then answer with an app of their own.
create function app.two_factor_email_first(p_tf jsonb, p_user uuid, p_email_ready boolean) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (p_tf ->> 'is_super_admin')::boolean and not (p_tf ->> 'has_app')::boolean and (p_tf -> 'methods') ? 'email'
     and app.two_factor_email_known(p_user, p_email_ready)
$$;
revoke all on function app.two_factor_email_first(jsonb, uuid, boolean) from public, anon, authenticated;
select pg_temp.swap('public.auth_two_factor_owe(uuid,boolean)',
$a$       when 'app_setup' then (v_tf -> 'methods') ? 'app' and not (v_tf ->> 'has_app')::boolean
$a$,
$a$       when 'app_setup' then (v_tf -> 'methods') ? 'app' and not (v_tf ->> 'has_app')::boolean
                             and not app.two_factor_email_first(v_tf, v_s.user_id, p_email_ready)
$a$);
select pg_temp.swap('public.auth_two_factor_owe(uuid,boolean)',
$a$    when (v_tf -> 'methods') ? 'app' then 'app_setup'
$a$,
$a$    when (v_tf -> 'methods') ? 'app' and not app.two_factor_email_first(v_tf, v_s.user_id, p_email_ready) then 'app_setup'
$a$);
select pg_temp.swap('public.auth_two_factor_use_app(uuid)',
$a$((v_tf ->> 'has_app')::boolean or v_s.second_step_due_at is not null)) then$a$,
$a$((v_tf ->> 'has_app')::boolean
          or v_s.second_step_due_at is not null and not app.two_factor_email_first(v_tf, v_s.user_id, true))) then$a$);
select pg_temp.swap('public.auth_two_factor_step(uuid,boolean)',
$a$((v_tf ->> 'has_app')::boolean or v_s.second_step_due_at is not null),$a$,
$a$((v_tf ->> 'has_app')::boolean
                        or v_s.second_step_due_at is not null and not app.two_factor_email_first(v_tf, v_s.user_id, p_email_ready)),$a$);

drop function pg_temp.swap(regprocedure, text, text);
