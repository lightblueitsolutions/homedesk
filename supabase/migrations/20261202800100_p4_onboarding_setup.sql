-- P4 steps 4 and 5 (P4-M3): hidden tenant onboarding with the Owner's one-time set-up link, and the
-- Owner's setup wizard progress. Tier C (tenant creation, Owner access). Cards TC-P4M3-01 to
-- TC-P4M3-04; decisions DL-1535 to DL-1544.
--
--   * public.platform_onboard_tenant: Super admin only, server only. Creates the company (Active,
--     the default settings of 01 section 3.2 through app.create_tenant and the tenant triggers),
--     sets its plan, cycle, allowed branches, paid until and Appointments add-on, adds the Owner
--     (no sign-in yet) and makes the Owner's one-time set-up link (24 hours, works once). A repeated
--     request key returns the same company without a second link (DL-1535 to DL-1538).
--   * public.tenant_setup: the wizard's saved progress, one row per company. Companies that existed
--     before onboarding count as finished (DL-1540).
--   * public.setup_wizard_mark: the Owner marks a step done or skipped; steps 1 to 3 cannot be
--     skipped and need the data in place; "finish" needs steps 1 to 3 (DL-1541 to DL-1543).

-- ===========================================================================
-- 1. Saved progress of the setup wizard
-- ===========================================================================

create table public.tenant_setup (
  tenant_id    uuid primary key references public.tenants (id) on delete restrict,
  done_steps   text[] not null default '{}',
  skipped_steps text[] not null default '{}',
  finished_at  timestamptz,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (done_steps <@ array['company', 'branch', 'workspaces', 'payment_modes', 'transport', 'staff',
                             'templates', 'incentive']),
  check (skipped_steps <@ array['payment_modes', 'transport', 'staff', 'templates', 'incentive'])
);
create index tenant_setup_created_by_idx on public.tenant_setup (tenant_id, created_by);
comment on table public.tenant_setup is
  'The Owner''s setup wizard progress (Phase 4 section 5). Finished companies no longer see the wizard.';

-- Every company that exists now was set up by hand before onboarding existed: finished. Companies
-- with no row at all (seeds) also count as finished; only onboarding writes an unfinished row.
insert into public.tenant_setup (tenant_id, finished_at)
select t.id, now() from public.tenants t
on conflict (tenant_id) do nothing;

-- Every company made later gets a finished row too (seeds, tests, scripts); only onboarding turns
-- its own new company's row back to unfinished.
create or replace function app.tg_p4_tenant_setup_row() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.tenant_setup (tenant_id, finished_at) values (new.id, now())
  on conflict (tenant_id) do nothing;
  return new;
end;
$$;
revoke execute on function app.tg_p4_tenant_setup_row() from public, anon, authenticated;
create trigger tenants_setup_row after insert on public.tenants
  for each row execute function app.tg_p4_tenant_setup_row();

alter table public.tenant_setup enable row level security;
revoke all on public.tenant_setup from public, anon, authenticated, service_role;
grant select on public.tenant_setup to authenticated, service_role;
create policy tenant_setup_select on public.tenant_setup for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())) or (select app.is_super_admin()));

create trigger tenant_setup_row_defaults before insert or update on public.tenant_setup
  for each row execute function app.tg_row_defaults();
create trigger tenant_setup_refuse_delete before delete on public.tenant_setup
  for each row execute function app.tg_refuse_change();

-- ===========================================================================
-- 2. Onboarding (Super admin, hidden page)
-- ===========================================================================

create table app.p4_onboardings (
  request_key  uuid primary key,
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  created_at   timestamptz not null default now()
);
revoke all on app.p4_onboardings from public, anon, authenticated;

create or replace function public.platform_onboard_tenant(p_session_id uuid, p_ip inet, p_values jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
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
  v_mobile    text := regexp_replace(coalesce(p_values ->> 'owner_mobile', ''), '[^0-9]', '', 'g');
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
  if v_mobile !~ '^[0-9]{6,15}$' then return jsonb_build_object('outcome', 'owner_mobile'); end if;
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
$$;

-- ===========================================================================
-- 3. The Owner's wizard
-- ===========================================================================

-- Marks one step done or skipped, or finishes. Steps 1 to 3 cannot be skipped and need their data:
-- a display name (always there), at least one active branch, at least one active workspace.
create or replace function public.setup_wizard_mark(p_session_id uuid, p_ip inet, p_step text, p_action text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_row    public.tenant_setup%rowtype;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_tenant := app.current_tenant_id();
  if (select app.session_user_id()) is null or v_tenant is null or not app.is_owner() then
    raise exception 'Only the Owner can set up the company.' using errcode = '42501';
  end if;
  select * into v_row from public.tenant_setup where tenant_id = v_tenant for update;
  -- No row: a company set up by hand before onboarding existed (or by a seed) counts as finished.
  if not found or v_row.finished_at is not null then return jsonb_build_object('outcome', 'finished'); end if;

  if p_action = 'finish' then
    if not (array['company', 'branch', 'workspaces'] <@ v_row.done_steps) then
      return jsonb_build_object('outcome', 'steps_needed');
    end if;
    update public.tenant_setup set finished_at = now() where tenant_id = v_tenant;
    perform app.log_activity(v_tenant, 'setup.wizard.finished', 'tenant_setup', v_tenant, null, null, null);
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_step is null or not (p_step = any (array['company', 'branch', 'workspaces', 'payment_modes', 'transport',
                                                'staff', 'templates', 'incentive'])) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  if p_action = 'skip' then
    if p_step in ('company', 'branch', 'workspaces') then return jsonb_build_object('outcome', 'cannot_skip'); end if;
    update public.tenant_setup set skipped_steps = array(select distinct unnest(skipped_steps || p_step)),
      done_steps = array_remove(done_steps, p_step)
    where tenant_id = v_tenant;
    return jsonb_build_object('outcome', 'ok');
  end if;
  if p_action <> 'done' then return jsonb_build_object('outcome', 'invalid'); end if;
  if p_step = 'branch' and not exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.is_active) then
    return jsonb_build_object('outcome', 'branch_needed');
  end if;
  if p_step = 'workspaces' and not exists (select 1 from public.workspaces w where w.tenant_id = v_tenant and w.is_active) then
    return jsonb_build_object('outcome', 'workspace_needed');
  end if;
  update public.tenant_setup set done_steps = array(select distinct unnest(done_steps || p_step)),
    skipped_steps = array_remove(skipped_steps, p_step)
  where tenant_id = v_tenant;
  return jsonb_build_object('outcome', 'ok');
end;
$$;

-- ===========================================================================
-- 4. Rights and re-syncs
-- ===========================================================================

revoke execute on function public.platform_onboard_tenant(uuid, inet, jsonb) from public, anon, authenticated;
grant execute on function public.platform_onboard_tenant(uuid, inet, jsonb) to service_role;
revoke execute on function public.setup_wizard_mark(uuid, inet, text, text) from public, anon, authenticated;
grant execute on function public.setup_wizard_mark(uuid, inet, text, text) to service_role;

select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();
