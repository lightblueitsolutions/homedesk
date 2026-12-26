-- Standard 8.1 §5.6 (DL-5941). A Super Admin's email is the key to the company, so nobody in the
-- company changes it in the app, not even the Super Admin: a new email is a new person and a
-- handover with a code to both. When that cannot be done (the old mailbox is gone), the Product
-- Admin moves it in the console, on a support request with a written reason, in both logs.
-- An old account without any email still gives its first one, so that nobody is shut out.
-- Changes no row.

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

select pg_temp.change_function('app.admin_save_staff(jsonb)',
$find$  -- the person. An Owner's email only the Owner themselves (here) or the super admin changes.$find$,
$put$  -- the person. An Owner's email only the Product Admin moves (standard 8.1 §5.6); an Owner
  -- without one gives the first one here.$put$);
select pg_temp.change_function('app.admin_save_staff(jsonb)',
$find$    if app.auth_is_owner_role(v_old.role_id) and v_id <> v_me then
      perform app.admin_fail('email_owner_only',
        'Only that Owner, or the HomeDesk super admin, can change an Owner''s email.', '42501');$find$,
$put$    if app.auth_is_owner_role(v_old.role_id) and (v_id <> v_me or v_old.email is not null) then
      perform app.admin_fail('email_owner_only',
        'An Owner''s email is not changed here: hand over to a new person, or ask support.', '42501');$put$);

-- An Owner handover is confirmed with codes sent to two email addresses. When one of the two changes,
-- whoever holds the old address (or typed the new one) could finish it, so it ends and starts anew.
create function app.tg_staff_email_ends_handover() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.owner_handovers%rowtype;
begin
  for v_h in
    update public.owner_handovers h set status = 'cancelled', ended_at = now()
    where h.tenant_id = new.tenant_id and h.status in ('confirming', 'waiting_receiver')
      and new.id in (h.from_staff_id, h.to_staff_id)
    returning h.*
  loop
    update app_auth.sign_in_codes set cancelled_at = now()
    where handover_id = v_h.id and used_at is null and cancelled_at is null;
    -- The other person of the two is told, as when it is cancelled by hand. A receiver who was not
    -- asked yet knows nothing of it.
    if new.id = v_h.to_staff_id or v_h.from_confirmed_at is not null then
      perform app.notify(new.tenant_id, case when new.id = v_h.to_staff_id then v_h.from_staff_id else v_h.to_staff_id end,
        'access.owner_handover_cancelled', jsonb_build_object('staff_name', new.full_name), 'owner_handovers', v_h.id, '/owner-handover');
    end if;
    perform app.log_activity(new.tenant_id, 'access.owner_handover.ended', 'owner_handovers', v_h.id, null, null,
                             jsonb_build_object('by', 'email_changed'));
  end loop;
  return null;
end;
$$;
revoke all on function app.tg_staff_email_ends_handover() from public, anon, authenticated;
create trigger staff_profiles_email_ends_handover after update of email on public.staff_profiles
  for each row when (old.email is distinct from new.email) execute function app.tg_staff_email_ends_handover();

-- Moves the email of one Super Admin. Everything the old mailbox could still open ends with it:
-- sessions, codes, links and remembered computers. The checks of who may do it are the caller's.
create function app.console_change_email(p_tenant uuid, p_staff uuid, p_email text) returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sp    public.staff_profiles%rowtype;
  v_email text := lower(btrim(coalesce(p_email, '')));
begin
  select * into v_sp from public.staff_profiles where id = p_staff and tenant_id = p_tenant for update;
  if not found then return 'person_not_found'; end if;
  if not app.auth_is_owner_role(v_sp.role_id) then return 'not_super_admin'; end if;
  if char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then return 'email_invalid'; end if;
  if v_email = lower(v_sp.email) then return 'email_same'; end if;
  if exists (select 1 from public.staff_profiles s where lower(s.email) = v_email and s.id <> v_sp.id) then return 'email_in_use'; end if;
  update public.staff_profiles set email = v_email where id = v_sp.id;
  update app_auth.sign_in_codes set cancelled_at = now()
  where used_at is null and cancelled_at is null and (staff_id = v_sp.id or user_id = v_sp.user_id);
  update app_auth.one_time_links set cancelled_at = now()
  where staff_id = v_sp.id and used_at is null and cancelled_at is null;
  if v_sp.user_id is not null then
    delete from app_auth.trusted_devices where user_id = v_sp.user_id;
    perform app.auth_revoke_sessions(v_sp.user_id, 'email_changed');
  end if;
  -- An open session takes its AI connections along; this ends them also when none is open.
  perform app.ai_end_where(p_tenant, v_sp.id, null, 'signed_out_everywhere', null);
  return 'ok';
end;
$$;
revoke all on function app.console_change_email(uuid, uuid, text) from public, anon, authenticated;

select pg_temp.change_function('app.console_support(uuid, inet, uuid, jsonb)',
$find$    perform public.platform_two_factor_reset(p_session, p_ip, v_staff, v_reason);
  else$find$,
$put$    perform public.platform_two_factor_reset(p_session, p_ip, v_staff, v_reason);
  elsif v_do = 'change_email' then
    perform app.auth_act_as_session(p_session);
    perform app.auth_note_visitor_ip(p_ip);
    -- Both logs keep the reason, and neither holds an email address.
    if v_reason like '%@%' then return '{"outcome": "reason_no_email"}'; end if;
    v_out := jsonb_build_object('outcome', app.console_change_email(p_tenant, v_staff, p_values ->> 'new_email'));
    if v_out ->> 'outcome' <> 'ok' then return v_out; end if;
  else$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
