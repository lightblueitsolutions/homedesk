-- AI connector 2/3: the database rules (DL-1004 to DL-1007). Tier C: permissions, tenant separation.

-- ---------------------------------------------------------------------------
-- 1. Is the current request an AI assistant's?
-- ---------------------------------------------------------------------------

create or replace function app.session_is_ai_connector() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((
    select s.is_ai_connector
    from app_auth.sessions s
    where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
  ), false)
$$;

comment on function app.session_is_ai_connector() is
  'True while the request runs as a connected AI assistant''s session (DL-1000).';

-- The permissions an AI assistant may ever use (DL-1005). Reading orders, leads, customers and the
-- day's board; making a first entry; moving an order's stage; adding a customer note (any person
-- who can see the customer may add one). Never money, cancelling, verification decisions,
-- dispatch, settings, staff, imports, merges, exports or the recycle bin.
create or replace function app.ai_connector_allows(p_key text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_key = any (array[
    'jobs.view_queue',
    'jobs.create_first_entry',
    'jobs.move_stage',
    'customers.view',
    'leads.work_own',
    'access.all_branches'
  ])
$$;

comment on function app.ai_connector_allows(text) is
  'The permission keys a connected AI assistant may use; every other key reads as not granted for it.';

-- ---------------------------------------------------------------------------
-- 2. The allow-list, enforced where every permission is decided
-- ---------------------------------------------------------------------------

-- The Owner's assistant is not the Owner (DL-1005, review B1). About a hundred rules and doors ask
-- app.is_owner() directly (company settings, branches, the company record, vehicles, job rules).
-- For an AI session it answers false, so the Owner's assistant gets only what the allow-list gives
-- it through permission_scope below, and every Owner-only rule refuses it, including future ones.
create or replace function app.is_owner_person() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_profiles sp
    join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
    where sp.user_id = (select app.session_user_id()) and sp.status = 'active'
      and r.is_built_in and r.base_key = 'owner'
  )
$$;

comment on function app.is_owner_person() is
  'True when the signed-in person has the built-in Owner role, whether they act on a screen or through an AI assistant. Only permission_scope uses it.';

create or replace function app.is_owner() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (select app.is_owner_person()) and not (select app.session_is_ai_connector())
$$;

comment on function app.is_owner() is
  'True when the signed-in user has the built-in Owner role and is not acting through an AI assistant (DL-1005).';

-- Same body as before (core helpers, with the live-session swap of PR 5), with one new first line:
-- an AI session gets nothing outside the allow-list, whatever the person's role, Owner included.
-- The Owner's assistant gets "full" for allow-listed keys from the raw Owner check.
create or replace function app.permission_scope(p_key text) returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when (select app.session_is_ai_connector()) and not app.ai_connector_allows(p_key) then null
    when (select app.is_owner_person()) then 'full'
    else (
      select case
               when bool_or(rp.scope = 'full') then 'full'
               when bool_or(rp.scope = 'own') then 'own'
               else min(rp.scope)
             end
      from public.staff_profiles sp
      join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
      join public.role_permissions rp on rp.role_id = r.id and rp.tenant_id = sp.tenant_id
      where sp.user_id = (select app.session_user_id()) and sp.status = 'active'
        and rp.permission_key = p_key and rp.is_granted
    )
  end
$$;

comment on function app.permission_scope(text) is
  'full / own / verification_only for the signed-in user, or null when the permission is not granted. An AI assistant''s session gets only the AI allow-list (DL-1005).';

-- ---------------------------------------------------------------------------
-- 3. The activity log marks every AI change, whoever wrote the row
-- ---------------------------------------------------------------------------

create or replace function app.tg_activity_log_via() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- Never what the caller sent: only the database's own reading of the session.
  new.via := case when app.session_is_ai_connector() then 'ai_connector' end;
  return new;
end;
$$;

create trigger activity_log_via before insert on public.activity_log
  for each row execute function app.tg_activity_log_via();

-- ---------------------------------------------------------------------------
-- 4. May this staff member use the connector right now? (company switch, role, account)
-- ---------------------------------------------------------------------------

create or replace function app.ai_staff_may_connect(p_tenant_id uuid, p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_profiles sp
    join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
    join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
    where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'active'
      and ts.is_ai_connector_on
      and (app.auth_is_owner_role(r.id)
           or (r.is_active and exists (
                 select 1 from public.role_permissions rp
                 where rp.role_id = r.id and rp.tenant_id = sp.tenant_id
                   and rp.permission_key = 'access.use_ai_connector' and rp.is_granted)))
  )
$$;

comment on function app.ai_staff_may_connect(uuid, uuid) is
  'True when the company connector is on and the person is active with "Connect an AI assistant" (or is the Owner).';

-- ---------------------------------------------------------------------------
-- 5. Ending connections
-- ---------------------------------------------------------------------------

create or replace function app.ai_revoke_grant(p_grant_id uuid, p_reason text, p_by uuid default null)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_session uuid;
begin
  update app_auth.ai_grants g
  set revoked_at = now(), revoked_reason = p_reason, revoked_by = p_by
  where g.id = p_grant_id and g.revoked_at is null
  returning g.session_id into v_session;
  if v_session is not null then
    update app_auth.sessions s
    set revoked_at = now(), revoked_reason = 'ai_disconnected'
    where s.session_id = v_session and s.revoked_at is null;
  end if;
end;
$$;

-- Turning the company switch off disconnects every assistant of the company, at once and for good
-- (DL-1002): turning it on again needs each person to connect again. An AI session can never
-- change the switch.
create or replace function app.tg_tenant_settings_ai_connector() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_grant uuid;
begin
  if new.is_ai_connector_on is distinct from old.is_ai_connector_on then
    if app.session_is_ai_connector() then
      raise exception 'An AI assistant cannot change the AI connector switch.' using errcode = '42501',
        hint = 'not_allowed';
    end if;
    if app.is_untrusted() and not app.is_owner() and not app.is_super_admin() then
      raise exception 'Only the Owner can turn the AI connector on or off.' using errcode = '42501',
        hint = 'not_allowed';
    end if;
    if not new.is_ai_connector_on then
      for v_grant in
        select g.id from app_auth.ai_grants g where g.tenant_id = new.tenant_id and g.revoked_at is null
      loop
        perform app.ai_revoke_grant(v_grant, 'connector_off', app.current_staff_id());
      end loop;
    end if;
  end if;
  return new;
end;
$$;

create trigger tenant_settings_ai_connector before update of is_ai_connector_on on public.tenant_settings
  for each row execute function app.tg_tenant_settings_ai_connector();

-- An AI session can never give or take away permissions, even through a role editor the Owner
-- could reach (the allow-list already refuses the keys; this is the second lock).
create or replace function app.tg_refuse_ai_session() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.session_is_ai_connector() then
    raise exception 'An AI assistant cannot change this.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return coalesce(new, old);
end;
$$;

create trigger role_permissions_no_ai before insert or update or delete on public.role_permissions
  for each row execute function app.tg_refuse_ai_session();
create trigger roles_no_ai before insert or update or delete on public.roles
  for each row execute function app.tg_refuse_ai_session();
create trigger staff_profiles_no_ai before insert or update or delete on public.staff_profiles
  for each row execute function app.tg_refuse_ai_session();

-- An assistant never completes or cancels an order (DL-1013, review S4). Completing fires incentive
-- lines, closes the trip and can send the rating message; cancelling is not on the allow-list. This
-- holds whatever stage the move targets and whichever door is used.
create or replace function app.tg_jobs_no_ai_close() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.session_is_ai_connector()
     and (new.completed_at is distinct from old.completed_at
          or new.cancelled_at is distinct from old.cancelled_at) then
    raise exception 'An AI assistant cannot complete or cancel an order. Do it on the HomeDesk screen.'
      using errcode = '42501', hint = 'ai_cannot_close';
  end if;
  return new;
end;
$$;

-- Named to run after every other before-trigger, so it sees completed_at as they leave it.
create trigger jobs_zz_no_ai_close before update on public.jobs
  for each row execute function app.tg_jobs_no_ai_close();

-- The one money read that does not go through a permission (a branch's in-charge cash receiver
-- reads their own desk statement) refuses an AI session too (review B1). The body stays as PR 11
-- wrote it apart from that one condition; this fails loudly if the function changes shape.
do $$
declare
  v_def text := pg_get_functiondef('public.money_desk_statement(date, uuid)'::regprocedure);
  v_old text := 'if v_tenant is null or p_day is null then';
begin
  if position(v_old in v_def) = 0 then
    raise exception 'money_desk_statement changed shape; update the AI connector guard.';
  end if;
  execute replace(v_def, v_old,
    'if v_tenant is null or p_day is null or (select app.session_is_ai_connector()) then');
end;
$$;

revoke execute on function app.session_is_ai_connector(), app.ai_connector_allows(text),
  app.ai_staff_may_connect(uuid, uuid), app.ai_revoke_grant(uuid, text, uuid),
  app.tg_activity_log_via(), app.tg_tenant_settings_ai_connector(), app.tg_refuse_ai_session(),
  app.tg_jobs_no_ai_close(), app.is_owner_person()
from public, anon;
-- Policies and helpers that signed-in people run call these.
grant execute on function app.session_is_ai_connector(), app.ai_connector_allows(text),
  app.is_owner_person() to authenticated;
revoke execute on function app.ai_staff_may_connect(uuid, uuid), app.ai_revoke_grant(uuid, text, uuid)
from authenticated;
grant execute on all functions in schema app to service_role;
