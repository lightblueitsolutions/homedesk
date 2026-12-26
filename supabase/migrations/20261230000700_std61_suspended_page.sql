-- Standard 6.1 §2.6 (Ibrahim's answer 10, 12 Dec 2026): when a company's subscription lapses into
-- "suspended", its people may still sign in, but they see only a "Subscription suspended" page;
-- the Super Admin also sees the subscription details there. Tier C (sign-in), card TC-P9M613-05,
-- decisions DL-3360..3364.
--
-- Nothing else opens: app.session_user_id() is NOT changed, so a suspended company's session still
-- reads no company row through row rules and every save is still refused (DL-1520).
-- public.my_suspended_company() is the page's only source. It answers only for a staff session that
-- is otherwise in good standing (not ended, not idle, not past 7 days, code entered, not an AI
-- assistant, person still active) of a company whose state is exactly "suspended"; for anything
-- else it answers null and the person is signed out as before. Scheduled-for-removal and removed
-- companies keep their own rules (DL-1529).
--
-- public.my_session() changes in one place: a suspended company's sign-in that still waits for its
-- second step says so, instead of "ended". Otherwise nobody with two-step sign-in could ever get as
-- far as the page. The second step itself opens nothing: with the code entered the session is
-- "ended, company_paused" as before. Someone who was asked for a new password sees the page too; the
-- new password is asked for once the company is active again (DL-3364).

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

create or replace function public.my_session() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s         app_auth.sessions%rowtype;
  v_idle      integer;
  v_status    text;
  v_paused    boolean;
  v_code_step boolean;
  v_export    boolean;
  v_expires   timestamptz;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  v_status := case when v_s.tenant_id is not null then app.tenant_status(v_s.tenant_id) end;
  v_export := v_s.tenant_id is not null and v_status = 'scheduled_for_removal'
              and not coalesce(v_s.is_ai_connector, false) and app.p4_is_company_owner(v_s.user_id, v_s.tenant_id);
  -- A suspended company's person part-way through signing in may finish the second step (DL-3364).
  v_code_step := v_s.kind = 'staff' and v_status = 'suspended' and not coalesce(v_s.is_ai_connector, false)
                 and v_s.needs_code and v_s.code_verified_at is null;
  v_paused := app.tenant_paused(v_s.tenant_id) and not v_export and not coalesce(v_code_step, false);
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
    'company_status', v_status,
    'modules_off', case when v_s.tenant_id is null then '[]'::jsonb else
      (select coalesce(jsonb_agg(k), '[]'::jsonb) from unnest(app.p4_module_keys() || array['appointments']) as k
       where not app.module_on(v_s.tenant_id, k)) end);
end;
$$;
