-- Standard 8.1 §11.3 and §5.7 (DL-5871, card TC-P22M13-29). Three notices are about the safety of a person's own
-- account: two-step sign-in starts for them, it was reset, a backup code of theirs was used (new). They go by email as
-- well as to the bell, whatever the company switched off, and nobody can switch that off. The Audit Trail also keeps
-- every failed second step. Changes no row.
create function app.email_always_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.two_factor_required', 'access.two_factor_reset', 'access.backup_code_used']
$$;
comment on function app.email_always_events() is 'Notices whose email no company can switch off (standard 8.1 §11.3). src/core/notifications/catalogue.ts holds the same list.';
revoke all on function app.email_always_events() from public, anon;
grant execute on function app.email_always_events() to authenticated, service_role;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'security notices: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.swap('app.notification_catalogue()',
$a$    ('access.two_factor_reset', false, array[]::text[]),
$a$,
$a$    ('access.two_factor_reset', false, array[]::text[]),
    ('access.backup_code_used', false, array['left']),
$a$);
select pg_temp.swap('app.notification_channel_on(uuid,text,text)',
$a$  if p_channel = 'in_app' then
    return true;
  end if;
$a$,
$a$  if p_channel = 'in_app' or (p_channel = 'email' and p_event_key = any (app.email_always_events())) then
    return true;
  end if;
$a$);
select pg_temp.swap('app.msg_save_event_channel(jsonb)',
$a$  if v_ch not in ('push', 'email')$a$,
$a$  if v_ch = 'email' and v_event = any (app.email_always_events()) then
    perform app.jobs_fail('email_always_on', 'The email of this notice cannot be switched off.', '22023');
  end if;
  if v_ch not in ('push', 'email')$a$);
-- Emails that wait when a company switches its alert emails off are dropped, but never these.
select pg_temp.swap('app.msg_save_channels(jsonb)',
$a$    update public.notification_outbox set taken_at = now(), done_at = now(), outcome = 'not_configured'
    where tenant_id = v_tenant and done_at is null and not v_mail;
$a$,
$a$    update public.notification_outbox o set taken_at = now(), done_at = now(), outcome = 'not_configured'
    where o.tenant_id = v_tenant and o.done_at is null and not v_mail
      and not exists (select 1 from public.notifications n where n.tenant_id = o.tenant_id and n.id = o.notification_id
                                                             and n.event_key = any (app.email_always_events()));
$a$);

-- A backup code opens the account without the phone: its owner is told each time.
select pg_temp.swap('public.auth_two_factor_backup(uuid,inet,text,text)',
$a$                                                       where b.user_id = v_s.user_id and b.used_at is null)));
$a$,
$a$                                                       where b.user_id = v_s.user_id and b.used_at is null)));
  perform app.notify(v_s.tenant_id, v_s.staff_id, 'access.backup_code_used',
                     jsonb_build_object('left', (select count(*)::text from app_auth.backup_codes b
                                                 where b.user_id = v_s.user_id and b.used_at is null)),
                     'staff_profiles', v_s.staff_id, '/me');
$a$);

-- Every failed second step is in the Audit Trail: app or backup code, then the email code.
select pg_temp.swap('app.two_factor_fail(app_auth.sessions,inet)',
$a$  perform app.auth_record_address_failure(p_ip);
$a$,
$a$  perform app.auth_record_address_failure(p_ip);
  perform app.log_activity(p_s.tenant_id, 'access.two_factor.failed', 'staff_profiles', p_s.staff_id, null, null,
                           jsonb_build_object('step', p_s.second_step));
$a$);
select pg_temp.swap('public.auth_verify_session_code(uuid,text,inet)',
$a$  v_outcome := app.auth_check_code(v_code_id, p_code, p_ip);
$a$,
$a$  v_outcome := app.auth_check_code(v_code_id, p_code, p_ip);
  if v_outcome in ('wrong', 'too_many') then
    perform app.log_activity(s.tenant_id, 'access.two_factor.failed', 'staff_profiles', s.staff_id, null, null,
                             jsonb_build_object('step', 'email'))
    from app_auth.sessions s where s.session_id = p_session_id and s.staff_id is not null;
  end if;
$a$);
select pg_temp.swap('public.auth_two_factor_backup(uuid,inet,text,text)',
$a$    return app.two_factor_fail(v_s, p_ip);
$a$,
$a$    v_s.second_step := 'backup_code';  -- what was tried, for the Audit Trail
    return app.two_factor_fail(v_s, p_ip);
$a$);
-- Wrong codes lock the person, and an admin who then resets them is exactly what they should hear of.
select pg_temp.swap('public.notification_email_take_due(uuid,integer)',
$a$         case when sp.status = 'active' and not$a$,
$a$         case when (sp.status = 'active' or sp.status = 'locked' and n.event_key = any (app.email_always_events()))
                   and not$a$);

drop function pg_temp.swap(regprocedure, text, text);
