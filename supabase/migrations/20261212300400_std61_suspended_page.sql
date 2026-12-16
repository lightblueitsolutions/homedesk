-- Standard 6.1 §2.6 (Ibrahim's answer 10, 12 Dec 2026): when a company's subscription lapses into
-- "suspended", its people may still sign in, but they see only a "Subscription suspended" page;
-- the Super Admin also sees the subscription details there. Tier C (sign-in), card TC-P9M613-05,
-- decisions DL-3360..3363.
--
-- Nothing else opens: app.session_user_id() and public.my_session() are NOT changed, so a
-- suspended company's session still reads no company row through row rules and every save is
-- still refused (DL-1520). This one function is the page's only source. It answers only for a
-- staff session that is otherwise in good standing (not ended, not idle, not past 7 days, code
-- entered, no password change waiting, not an AI assistant, person still active) of a company
-- whose state is exactly "suspended"; for anything else it answers null and the person is signed
-- out as before. Scheduled-for-removal and removed companies keep their own rules (DL-1529).

create or replace function public.my_suspended_company() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s     app_auth.sessions%rowtype;
  v_idle  integer;
  v_sub   public.tenant_subscriptions%rowtype;
  v_super boolean;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found
     or v_s.kind <> 'staff'
     or v_s.tenant_id is null
     or v_s.revoked_at is not null
     or coalesce(v_s.is_ai_connector, false)
     or (v_s.needs_code and v_s.code_verified_at is null)
     or v_s.needs_password_change
     or v_s.created_at <= now() - interval '7 days'
     or (v_s.ends_at is not null and v_s.ends_at <= now()) then
    return null;
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  if v_s.last_seen_at <= now() - make_interval(mins => v_idle) then
    return null;
  end if;
  select * into v_sub from public.tenant_subscriptions s where s.tenant_id = v_s.tenant_id;
  if not found or v_sub.status <> 'suspended' then
    return null;
  end if;
  if not exists (select 1 from public.staff_profiles sp
                 where sp.id = v_s.staff_id and sp.tenant_id = v_s.tenant_id and sp.status = 'active') then
    return null;
  end if;
  v_super := app.p4_is_company_owner(v_s.user_id, v_s.tenant_id);
  return jsonb_build_object(
    'company', (select t.display_name from public.tenants t where t.id = v_s.tenant_id),
    -- The company's own time zone and date format, so the dates read as everywhere else.
    'time_zone', (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id),
    'date_format', (select ts.date_format from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id),
    'suspended_at', v_sub.suspended_at,
    -- Data is kept 90 days after suspension (standard §2.6; the hourly state run, DL-1526).
    'kept_until', case when v_sub.suspended_at is null then null
                       else (v_sub.suspended_at + interval '90 days') end,
    'is_super_admin', v_super,
    -- The subscription details are for the Super Admin only (standard §2.6).
    'plan_name', case when v_super then (select p.name from public.plans p where p.id = v_sub.plan_id) end,
    'billing_cycle', case when v_super then v_sub.billing_cycle end,
    'paid_until', case when v_super then v_sub.paid_until end);
end;
$$;
comment on function public.my_suspended_company() is
  'Standard 6.1 §2.6: what the "Subscription suspended" page shows to a signed-in person of a suspended company (the subscription details only to the Super Admin); null for every other session (DL-3360).';

revoke execute on function public.my_suspended_company() from public, anon;
grant execute on function public.my_suspended_company() to authenticated;
