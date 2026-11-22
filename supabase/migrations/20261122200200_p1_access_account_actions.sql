-- P1 access 3/3: account actions: unblock, disable, re-enable, sign out everywhere, set-up and reset
-- links, and the sign-in overview for staff screens. Tier C (login and permissions).
-- Phase 1 sections 3.1 (super admin tenant detail), 4.3, 4.4, 4.6.
--
-- Who may do what (checked here, in the database, and again by the server before calling):
--   Unblock (Locked -> Active)      Owner, any role with "Unblock accounts" (their branches), super admin
--   Disable (Active/Locked -> Disabled) Owner, or "Manage staff" (their branches), super admin
--   Any action on an Owner or Branch Manager account: only the Owner or the super admin (same rule
--                                   as the core schema's staff guard, PR 3 review)
--   Re-enable (Disabled -> Active)  Owner only, or super admin; reason required
--   Sign out everywhere             Owner, or super admin
--   Set-up / reset link             Owner, or "Issue reset links" (their branches), super admin;
--                                   an Owner's link only by the super admin
-- Nobody acts on their own account here. A staff member of another tenant, or one the caller may
-- not see, gets the same refusal as one that does not exist.

create or replace function app.auth_target_staff(p_staff_id uuid, p_permission text)
returns public.staff_profiles
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id;
  if not found then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  if app.is_super_admin() then
    return v_sp;
  end if;
  if v_sp.tenant_id is distinct from app.current_tenant_id()
     or v_sp.id = app.current_staff_id()
     or not (app.is_owner() or (p_permission is not null and app.has_permission(p_permission)
                                and app.can_see_staff(v_sp.id))) then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  -- Only the Owner touches an Owner or Branch Manager account (sign-in, status, links).
  if not app.is_owner() and exists (select 1 from public.roles r where r.id = v_sp.role_id
                                    and r.is_built_in and r.base_key in ('owner', 'branch_manager')) then
    raise exception 'Only the Owner can do this for an Owner or Branch Manager.' using errcode = '42501';
  end if;
  return v_sp;
end;
$$;

create or replace function app.auth_role_key(p_staff_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select r.base_key from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.id = p_staff_id
$$;

-- Unblock: Locked -> Active. Never re-enables a Disabled account (Phase 1 section 4.3).
create or replace function public.access_unblock(p_staff_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.unblock_accounts');
begin
  if v_sp.status = 'disabled' then
    raise exception 'A disabled account cannot be unblocked. The Owner can re-enable it.' using errcode = '42501';
  end if;
  if v_sp.status <> 'locked' then
    raise exception 'This account is not locked.' using errcode = '22023';
  end if;
  update public.staff_profiles set status = 'active' where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_sp.user_id;
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.unblocked', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', 'locked'), jsonb_build_object('status', 'active'));
end;
$$;

-- Disable (staff left). Ends every session at once. History is kept.
create or replace function public.access_disable(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.manage_staff');
  v_key text := app.auth_role_key(p_staff_id);
begin
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if v_key = 'owner' and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can disable an Owner.' using errcode = '42501';
  end if;
  if v_sp.status = 'disabled' then
    raise exception 'This account is already disabled.' using errcode = '22023';
  end if;
  update public.staff_profiles
  set status = 'disabled', disabled_at = now(), disabled_reason = left(btrim(p_reason), 500)
  where id = v_sp.id;
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'disabled');
  end if;
  update app_auth.one_time_links set cancelled_at = now()
  where staff_id = v_sp.id and used_at is null and cancelled_at is null;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.disabled', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status),
                           jsonb_build_object('status', 'disabled', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- Re-enable: Disabled -> Active. Owner only (or super admin), with a reason.
create or replace function public.access_reenable(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, null);
begin
  if not (app.is_owner() or app.is_super_admin()) then
    raise exception 'Only the Owner can re-enable an account.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if v_sp.status <> 'disabled' then
    raise exception 'This account is not disabled.' using errcode = '22023';
  end if;
  update public.staff_profiles set status = 'active', disabled_at = null, disabled_reason = null where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_sp.user_id;
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.re_enabled', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', 'disabled'),
                           jsonb_build_object('status', 'active', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- Sign out everywhere: ends every session of the person at once. Owner or super admin.
create or replace function public.access_sign_out_everywhere(p_staff_id uuid) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, null);
  v_count integer := 0;
begin
  if not (app.is_owner() or app.is_super_admin()) then
    raise exception 'Only the Owner can sign a person out of all devices.' using errcode = '42501';
  end if;
  if v_sp.user_id is not null then
    v_count := app.auth_revoke_sessions(v_sp.user_id, 'signed_out_everywhere');
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.signed_out_everywhere', 'staff_profiles', v_sp.id, null,
                           null, jsonb_build_object('sessions_ended', v_count));
  return v_count;
end;
$$;

-- Issues a set-up link (no sign-in yet) or a reset link (has one). Valid 24 hours, single use;
-- any earlier unused link of the person stops working. Returns the link token once: the server
-- builds the web address for "Copy link" or wa.me. The issuer never sees or sets the password.
create or replace function public.access_issue_link(p_staff_id uuid) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp      public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.issue_reset_links');
  v_key     text := app.auth_role_key(p_staff_id);
  v_purpose text;
  v_token   text := app.auth_new_token();
  v_expires timestamptz := now() + interval '24 hours';
begin
  if v_key = 'owner' and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can issue a link for the Owner.' using errcode = '42501';
  end if;
  if v_sp.status = 'disabled' then
    raise exception 'A disabled account cannot get a link. Re-enable it first.' using errcode = '22023';
  end if;
  v_purpose := case
    when v_sp.user_id is not null then 'password_reset'
    when v_key = 'owner' then 'owner_setup'
    else 'staff_setup' end;
  update app_auth.one_time_links set cancelled_at = now()
  where staff_id = v_sp.id and used_at is null and cancelled_at is null;
  insert into app_auth.one_time_links
    (tenant_id, staff_id, purpose, token_hash, issued_by_user_id, issued_by_kind, expires_at)
  values
    (v_sp.tenant_id, v_sp.id, v_purpose, app.auth_hash_token(v_token), auth.uid(),
     case when app.current_staff_id() is not null then 'staff' else 'super_admin' end, v_expires);
  perform app.log_activity(v_sp.tenant_id, 'access.one_time_link.issued', 'staff_profiles', v_sp.id, null, null,
                           jsonb_build_object('purpose', v_purpose, 'expires_at', v_expires));
  return jsonb_build_object('token', v_token, 'purpose', v_purpose, 'expires_at', v_expires,
                            'full_name', v_sp.full_name, 'mobile', v_sp.mobile);
end;
$$;

-- Sign-in facts for the staff the caller manages (or every staff member of a tenant, for the
-- super admin): has a sign-in, live sessions, last sign-in, an unused link. No secrets.
create or replace function public.access_sign_in_overview(p_tenant_id uuid default null)
returns table (staff_id uuid, has_sign_in boolean, live_sessions integer, last_signed_in_at timestamptz,
               link_expires_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
  select sp.id,
         sp.user_id is not null,
         (select count(*)::int from app_auth.sessions s
          where s.user_id = sp.user_id and s.revoked_at is null and s.last_seen_at > now() - interval '8 hours'),
         st.last_signed_in_at,
         (select max(l.expires_at) from app_auth.one_time_links l
          where l.staff_id = sp.id and l.used_at is null and l.cancelled_at is null and l.expires_at > now())
  from public.staff_profiles sp
  left join app_auth.sign_in_state st on st.user_id = sp.user_id
  where (app.is_super_admin() and sp.tenant_id = p_tenant_id)
     or (sp.tenant_id = app.current_tenant_id()
         and (app.is_owner() or (app.has_permission('access.manage_staff') and app.can_see_staff(sp.id))))
  order by sp.full_name
$$;

revoke execute on function app.auth_target_staff(uuid, text), app.auth_role_key(uuid)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function
  public.access_unblock(uuid), public.access_disable(uuid, text), public.access_reenable(uuid, text),
  public.access_sign_out_everywhere(uuid), public.access_issue_link(uuid), public.access_sign_in_overview(uuid)
from public, anon;
grant execute on function
  public.access_unblock(uuid), public.access_disable(uuid, text), public.access_reenable(uuid, text),
  public.access_sign_out_everywhere(uuid), public.access_issue_link(uuid), public.access_sign_in_overview(uuid)
to authenticated, service_role;
