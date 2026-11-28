-- P4 steps 3, 6, 7 and 8 (P4-M2): module switch layer, plans and overrides, branch limits, upgrade and
-- downgrade, tenant states with the removal process, subscription payments and SMS prices. Tier C
-- (permissions, tenant separation, money, destructive operations). Cards TC-P4M2-01 to TC-P4M2-09;
-- decisions DL-1517 to DL-1534.
--
--   * app.module_on(tenant, key): a company's module is on when it is required, or its override says
--     on, or (override "from plan") its plan includes it. "appointments" is the add-on (DL-1517).
--   * One write guard on every company table: a signed-in company user cannot create, change or
--     delete rows while the company is not Active, or rows of a module that is off; reading stays
--     (DL-1518, DL-1519). Scheduled runs and server steps with no person signed in are not guarded.
--   * A suspended, scheduled-for-removal or removed company's people are signed out at once and
--     cannot sign in; its public tracking and rating links stop (DL-1520, DL-1521).
--   * Branch limit for signed-in people (DL-1522).
--   * public.platform_tenant_action: the Super admin's one door for plans, overrides, branches, the
--     add-on, states, paid until, payments and reversals, SMS prices and removal (DL-1523 onward).
--   * app.run_subscription_states(): hourly; downgrades that are due, then the automatic state moves
--     (DL-1525, DL-1526).
--   * Removal deletes every row of the company outside the billing records, its sign-ins and queues
--     its stored files; it needs the typed company name and 7 days after scheduling (DL-1528).

-- ===========================================================================
-- 1. Module state
-- ===========================================================================

create or replace function app.tenant_status(p_tenant_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select s.status from public.tenant_subscriptions s where s.tenant_id = p_tenant_id), 'active')
$$;
comment on function app.tenant_status(uuid) is
  'The company''s subscription state (active, read_only, suspended, scheduled_for_removal, removed); active when it has none.';

create or replace function app.module_on(p_tenant_id uuid, p_module_key text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select case
    when p_module_key = any (app.p4_required_module_keys()) then true
    when p_module_key = 'appointments' then
      coalesce((select s.has_appointments_addon from public.tenant_subscriptions s where s.tenant_id = p_tenant_id), false)
    else coalesce(
      (select case o.override_state when 'on' then true when 'off' then false end
       from public.tenant_module_overrides o
       where o.tenant_id = p_tenant_id and o.module_key = p_module_key and o.override_state <> 'from_plan'),
      (select pm.is_on from public.tenant_subscriptions s
       join public.plan_modules pm on pm.plan_id = s.plan_id and pm.module_key = p_module_key
       where s.tenant_id = p_tenant_id),
      true)
  end
$$;
comment on function app.module_on(uuid, text) is
  'True when the company''s module is on: required, override on, or in its plan (override from plan). "appointments" is the add-on (DL-1517).';

-- The signed-in company's plan state, for the screens (menu, banner, wizard). Nothing for others.
create or replace function public.my_company_plan() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when t.tid is null then null else jsonb_build_object(
    'status', app.tenant_status(t.tid),
    'paid_until', (select s.paid_until from public.tenant_subscriptions s where s.tenant_id = t.tid),
    'plan_name', (select p.name from public.tenant_subscriptions s join public.plans p on p.id = s.plan_id where s.tenant_id = t.tid),
    'allowed_branches', (select s.allowed_branches from public.tenant_subscriptions s where s.tenant_id = t.tid),
    'modules', (select jsonb_object_agg(k, app.module_on(t.tid, k))
                from unnest(app.p4_module_keys() || array['appointments']) as k))
  end
  from (select app.current_tenant_id() as tid) t
$$;

-- A company made outside the onboarding door (seed, sandbox) keeps everything it had: the
-- Appointments add-on, and no branch limit (1000, the most allowed) until the Super admin sets one.
-- The onboarding door (step 4) sets the real values (DL-1517, DL-1522).
create or replace function app.p4_tenant_defaults(p_tenant_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.tenant_subscriptions (tenant_id, plan_id, billing_cycle, allowed_branches, has_appointments_addon)
  select p_tenant_id, p.id, 'monthly', 1000, true
  from public.plans p where p.plan_key = 'full'
  on conflict (tenant_id) do nothing;
  insert into public.tenant_module_overrides (tenant_id, module_key)
  select p_tenant_id, k from unnest(app.p4_module_keys()) as k
  on conflict (tenant_id, module_key) do nothing;
end;
$$;
update public.tenant_subscriptions set has_appointments_addon = true, allowed_branches = 1000 where created_by is null;

-- ===========================================================================
-- 2. Which company tables belong to a switchable module (DL-1519)
-- ===========================================================================

create or replace function app.p4_table_module(p_table text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_table in ('leads', 'lead_calls') then 'leads'
    when p_table in ('recurring_plans', 'recurring_plan_calls', 'recurring_plan_changes',
                     'recurring_incentive_overrides') then 'recurring_orders'
    when p_table in ('loyalty_settings', 'point_entries', 'vouchers', 'voucher_codes', 'voucher_uses',
                     'vip_settings', 'membership_packages', 'customer_memberships', 'membership_entries',
                     'wallets', 'wallet_entries', 'referrals', 'promoters',
                     -- Free delivery and late compensation are loyalty benefits too (review S2-3).
                     -- urgent_surcharges and promoter_pay_lines join this list when they land.
                     'free_delivery_entitlements', 'compensation_settings', 'compensations') then 'loyalty'
    when p_table in ('saved_reports', 'scorecard_settings') then 'insights'
    when p_table in ('appointment_settings', 'appointment_slots') then 'appointments'
  end
$$;

-- Company tables the guard leaves alone: billing records the Super admin keeps, and records written
-- by reading (sign-in log, map loads, document views, device registration, notices read).
create or replace function app.p4_unguarded_tables() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['tenant_subscriptions', 'subscription_payments', 'tenant_module_overrides',
               'tenant_status_history', 'sms_price', 'activity_log', 'map_usage', 'document_views',
               'push_subscriptions', 'notifications', 'announcement_reads', 'rating_viewers']
$$;

-- ===========================================================================
-- 3. The write guard (DL-1518)
-- ===========================================================================

create or replace function app.tg_p4_write_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_key    text;
begin
  -- Scheduled runs, sign-in steps and server steps with no person signed in are not guarded, and
  -- neither is the Super admin. Support has no write rights anywhere. The first test is the cheap
  -- one (no signed-in user at all), so bulk work by the system pays almost nothing per row.
  if auth.uid() is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_table_name = 'tenants' then
    if tg_op = 'DELETE' then v_tenant := old.id; else v_tenant := new.id; end if;
  elsif tg_op = 'DELETE' then
    v_tenant := old.tenant_id;
  else
    v_tenant := new.tenant_id;
  end if;
  if v_tenant is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  -- One full check per statement, company and module: a door that writes many rows pays once.
  v_key := concat_ws('|', auth.jwt() ->> 'session_id', v_tenant, tg_argv[0], statement_timestamp());
  if current_setting('app.p4_guard_ok', true) = v_key then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if (select app.session_user_id()) is null then
    -- A signed-in person with no live session (a door acting for an ended session) never writes
    -- into a paused company (review S3-1). Sign-in steps run before auth.uid() is set.
    if app.tenant_paused(v_tenant) then
      raise exception 'Your company''s HomeDesk subscription is overdue, so HomeDesk is read-only. Contact HomeDesk.'
        using errcode = '42501', hint = 'company_read_only';
    end if;
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if (select app.is_platform_user()) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if app.tenant_status(v_tenant) <> 'active' then
    raise exception 'Your company''s HomeDesk subscription is overdue, so HomeDesk is read-only. Contact HomeDesk.'
      using errcode = '42501', hint = 'company_read_only';
  end if;
  if tg_nargs > 0 and not app.module_on(v_tenant, tg_argv[0]) then
    raise exception 'This part of HomeDesk is not in your company''s plan. Its records can be read but not changed.'
      using errcode = '42501', hint = 'module_off';
  end if;
  perform set_config('app.p4_guard_ok', v_key, true);
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

-- Puts the guard on every company table (re-sync: drops and adds). Later migrations that add a
-- company table end with `select app.p4_attach_write_guards();` (DL-1518).
create or replace function app.p4_attach_write_guards() returns integer
language plpgsql
set search_path = ''
as $$
declare
  r       record;
  v_mod   text;
  v_count integer := 0;
begin
  for r in
    select c.relname from pg_catalog.pg_trigger t
    join pg_catalog.pg_class c on c.oid = t.tgrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and t.tgname = 'a0_p4_write_guard'
  loop
    execute format('drop trigger a0_p4_write_guard on public.%I', r.relname);
  end loop;
  for r in
    select c.relname from information_schema.columns col
    join pg_catalog.pg_class c on c.relname = col.table_name and c.relkind = 'r'
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
    where col.table_schema = 'public' and col.column_name = 'tenant_id'
      and col.table_name <> all (app.p4_unguarded_tables())
  loop
    v_mod := app.p4_table_module(r.relname);
    execute format(
      'create trigger a0_p4_write_guard before insert or update or delete on public.%I '
      'for each row execute function app.tg_p4_write_guard(%s)',
      r.relname, coalesce(quote_literal(v_mod), ''));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

select app.p4_attach_write_guards();

-- ===========================================================================
-- 4. Paused companies are signed out and their public links stop (DL-1520, DL-1521)
-- ===========================================================================

create or replace function app.tenant_paused(p_tenant_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_tenant_id is not null and app.tenant_status(p_tenant_id) in ('suspended', 'scheduled_for_removal', 'removed')
$$;

-- The company's active Owner (built-in Owner role). Used by the session check, so it reads the
-- staff row by user directly (is_owner_person would ask the session check again).
create or replace function app.p4_is_company_owner(p_user uuid, p_tenant uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff_profiles sp
    join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
    where sp.user_id = p_user and sp.tenant_id = p_tenant and sp.status = 'active'
      and r.is_built_in and r.base_key = 'owner')
$$;

-- Same as P1 (20261122200000), plus: no live session for a person of a paused company, except the
-- Owner of a company scheduled for removal, on a screen (never an AI assistant), who may still sign
-- in to download the company's data (review S2-4, DL-1529). The write guard refuses every change.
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
    and s.last_seen_at > now() - make_interval(mins => coalesce(ts.idle_sign_out_minutes, 30) + 2)
    and (sub.status is null or sub.status in ('active', 'read_only')
         or (sub.status = 'scheduled_for_removal' and not coalesce(s.is_ai_connector, false)
             and app.p4_is_company_owner(s.user_id, s.tenant_id)))
$$;
comment on function app.session_user_id() is
  'The signed-in user''s id, but only while their HomeDesk session is live (not ended, not idle, code entered when needed) and their company is not paused (DL-1520); the Owner of a company scheduled for removal keeps a download-only session (DL-1529).';

-- Same as P1, plus the company state: a paused company's session reads "ended, company_paused".
create or replace function public.my_session() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s      app_auth.sessions%rowtype;
  v_idle   integer;
  v_paused boolean;
  v_export boolean;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  -- The Owner of a company scheduled for removal keeps a download-only session (DL-1529).
  v_export := v_s.tenant_id is not null and app.tenant_status(v_s.tenant_id) = 'scheduled_for_removal'
              and not coalesce(v_s.is_ai_connector, false) and app.p4_is_company_owner(v_s.user_id, v_s.tenant_id);
  v_paused := app.tenant_paused(v_s.tenant_id) and not v_export;
  return jsonb_build_object(
    'status', case
      when v_s.revoked_at is not null then 'ended'
      when v_paused then 'ended'
      when v_s.needs_code and v_s.code_verified_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) then 'idle'
      else 'live' end,
    'export_only', v_export,
    'ended_reason', case when v_s.revoked_at is null and v_paused then 'company_paused'
                         else v_s.revoked_reason end,
    'kind', v_s.kind,
    'idle_minutes', v_idle,
    'last_seen_at', v_s.last_seen_at,
    'company_status', case when v_s.tenant_id is null then null else app.tenant_status(v_s.tenant_id) end,
    'modules_off', case when v_s.tenant_id is null then '[]'::jsonb else
      (select coalesce(jsonb_agg(k), '[]'::jsonb) from unnest(app.p4_module_keys() || array['appointments']) as k
       where not app.module_on(v_s.tenant_id, k)) end);
end;
$$;

-- Public links: the link's company must not be paused. The original functions are kept under a new
-- name, callable only from here.
alter function public.tracking_page(text, inet, boolean) rename to p4_tracking_page_inner;
alter function public.p4_tracking_page_inner(text, inet, boolean) set schema app;
alter function public.rating_page(text) rename to p4_rating_page_inner;
alter function public.p4_rating_page_inner(text) set schema app;
alter function public.submit_rating(text, smallint, smallint, smallint, text) rename to p4_submit_rating_inner;
alter function public.p4_submit_rating_inner(text, smallint, smallint, smallint, text) set schema app;
revoke execute on function app.p4_tracking_page_inner(text, inet, boolean), app.p4_rating_page_inner(text),
  app.p4_submit_rating_inner(text, smallint, smallint, smallint, text) from public, anon, authenticated, service_role;

create or replace function public.tracking_page(p_token text, p_ip inet default null, p_count_map boolean default false)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_token ~ '^[A-Za-z0-9_-]{22,64}$' and app.tenant_paused(
       (select l.tenant_id from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256'))) then
    return jsonb_build_object('state', 'not_found');
  end if;
  return app.p4_tracking_page_inner(p_token, p_ip, p_count_map);
end;
$$;

create or replace function public.rating_page(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if p_token ~ '^[A-Za-z0-9_-]{20,64}$' and app.tenant_paused(
       (select l.tenant_id from public.rating_links l where l.token_hash = extensions.digest(p_token, 'sha256'))) then
    return jsonb_build_object('state', 'not_found');
  end if;
  return app.p4_rating_page_inner(p_token);
end;
$$;

create or replace function public.submit_rating(p_token text, p_product smallint, p_driver smallint,
                                                p_service smallint, p_comment text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_token ~ '^[A-Za-z0-9_-]{20,64}$' and app.tenant_paused(
       (select l.tenant_id from public.rating_links l where l.token_hash = extensions.digest(p_token, 'sha256'))) then
    return jsonb_build_object('state', 'not_found');
  end if;
  return app.p4_submit_rating_inner(p_token, p_product, p_driver, p_service, p_comment);
end;
$$;

revoke execute on function public.tracking_page(text, inet, boolean), public.rating_page(text),
  public.submit_rating(text, smallint, smallint, smallint, text) from public, anon, authenticated;
grant execute on function public.tracking_page(text, inet, boolean), public.rating_page(text),
  public.submit_rating(text, smallint, smallint, smallint, text) to service_role;

-- ---------------------------------------------------------------------------
-- Customer location link: a paused company's link is not found (review S2-2)
-- ---------------------------------------------------------------------------

create or replace function app.locate_find(p_code text, p_ip inet, out link public.location_requests, out state text)
language plpgsql
set search_path = ''
as $$
declare
  v_ip inet := case when p_ip is null then null
                    when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
                    else host(p_ip)::inet end;
  v_on boolean;
begin
  -- Wrong codes are counted per visitor address, but a real code always works: many phones share
  -- one mobile network address, and a 256-bit code cannot be guessed anyway (review S4).
  if p_code is null or p_code !~ '^[A-Za-z0-9_-]{40,64}$' then
    if v_ip is not null then insert into locate_private.misses (ip_address) values (v_ip); end if;
    state := 'not_found';
    return;
  end if;
  select * into link from public.location_requests r
  where r.token_hash = extensions.digest(p_code, 'sha256')
  for update;
  if link.id is null then
    if v_ip is not null then insert into locate_private.misses (ip_address) values (v_ip); end if;
    state := 'not_found';
    link := null;
    return;
  end if;
  -- P4 (review S2-2): a paused company's links look like they do not exist, so nothing about the
  -- company leaks and no point can be saved while it is suspended or being removed.
  if app.tenant_paused(link.tenant_id) then
    state := 'not_found';
    link := null;
    return;
  end if;
  select ts.is_location_link_on into v_on from public.tenant_settings ts where ts.tenant_id = link.tenant_id;
  if not coalesce(v_on, false) then
    state := 'off';
  elsif link.revoked_at is not null or link.expires_at <= now()
        or exists (select 1 from public.jobs j
                   where j.tenant_id = link.tenant_id and j.id = link.job_id and j.cancelled_at is not null) then
    -- A cancelled order's link ends too (review S1).
    state := 'expired';
  elsif link.use_count >= link.max_uses then
    state := 'used';
  else
    state := 'ready';
  end if;
end;
$$;

-- Scheduled runs (delay alerts, money and pending-lead reminders) make no bells or phone alerts for a
-- paused company: nobody there can sign in, and phones should stay quiet (DL-1520).
create or replace function app.tg_p4_quiet_paused() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.tenant_paused(new.tenant_id) then
    return null;
  end if;
  return new;
end;
$$;
revoke execute on function app.tg_p4_quiet_paused() from public, anon;

create trigger p4_quiet_paused before insert on public.notifications
  for each row execute function app.tg_p4_quiet_paused();

-- Scheduled module runs skip companies whose module is off or that are not Active (section 13: hidden
-- "including scheduled jobs"). Points expiry is the only switchable-module run so far (DL-1519).
create or replace function app.run_points_expiry() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_b record;
  v_k integer;
  v_n integer := 0;
begin
  for v_b in
    select b.tenant_id, b.customer_id, b.id
    from public.point_entries b
    where b.batch_id is null and b.expires_on is not null and b.expires_on < app.tenant_today(b.tenant_id)
      -- Phase 4: nothing expires while Loyalty is off for the company or the company is not Active.
      and app.module_on(b.tenant_id, 'loyalty') and app.tenant_status(b.tenant_id) = 'active'
      and b.points + coalesce((select sum(x.signed_points) from public.point_entries x
                               where x.tenant_id = b.tenant_id and x.batch_id = b.id), 0) > 0
    order by b.tenant_id, b.customer_id
  loop
    begin
      perform app.points_lock(v_b.tenant_id, v_b.customer_id);
      insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, business_date,
                                        request_key)
      select v_b.tenant_id, l.branch_id, l.customer_id, 'expire', l.left_points, l.batch_id,
             app.tenant_today(v_b.tenant_id), md5('expire:' || l.batch_id::text)::uuid
      from app.points_batches(v_b.tenant_id, v_b.customer_id) l
      where l.batch_id = v_b.id and l.left_points > 0
      on conflict do nothing;
      get diagnostics v_k = row_count;
      v_n := v_n + v_k;
    exception when others then
      raise warning 'Points expiry skipped batch %: %', v_b.id, sqlerrm;
    end;
  end loop;
  return v_n;
end;
$$;

-- Same as P3 vouchers (20261130400000), plus: only companies with Loyalty on and Active (DL-1519).
create or replace function app.run_auto_vip() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_n integer := 0;
begin
  perform set_config('app.vip_writer', 'on', true);
  with sales as (
    select j.tenant_id, j.customer_id, sum(r.amount) as amount
    from public.invoice_rows r
    join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
    where j.completed_at is not null and j.cancelled_at is null and j.completed_at > now() - interval '12 months'
    group by j.tenant_id, j.customer_id
  ), up as (
    update public.customers c set is_vip = true, vip_since = now()
    from sales s
    join public.vip_settings v on v.tenant_id = s.tenant_id and v.auto_vip_sales_amount is not null
    where c.tenant_id = s.tenant_id and c.id = s.customer_id and not c.is_vip and c.status = 'active'
      and s.amount > v.auto_vip_sales_amount
      and app.module_on(s.tenant_id, 'loyalty') and app.tenant_status(s.tenant_id) = 'active'
    returning c.id
  )
  select count(*) into v_n from up;
  perform set_config('app.vip_writer', '', true);
  return v_n;
end;
$$;

-- ===========================================================================
-- 5. Branch limit (DL-1522)
-- ===========================================================================

create or replace function app.tg_p4_branch_limit() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_allowed integer;
  v_active  integer;
begin
  if not new.is_active or (tg_op = 'UPDATE' and old.is_active) then return new; end if;
  if (select app.session_user_id()) is null or (select app.is_platform_user()) then return new; end if;
  select s.allowed_branches into v_allowed from public.tenant_subscriptions s where s.tenant_id = new.tenant_id;
  if v_allowed is null then return new; end if;
  -- One company's branch changes wait for each other, so two at once cannot pass the limit.
  perform 1 from public.tenant_subscriptions s where s.tenant_id = new.tenant_id for update;
  select count(*) into v_active from public.branches b
  where b.tenant_id = new.tenant_id and b.is_active and b.id <> new.id;
  if v_active >= v_allowed then
    raise exception 'Your plan allows % branches. Contact HomeDesk to add more.', v_allowed
      using errcode = 'P0001', hint = 'branch_limit';
  end if;
  return new;
end;
$$;

create trigger p4_branch_limit before insert or update of is_active on public.branches
  for each row execute function app.tg_p4_branch_limit();

-- ===========================================================================
-- 6. Removal of a company (DL-1528)
-- ===========================================================================

-- Append-only and refuse-delete rules stay exactly as they are for everyone. Only the removal step
-- (section 7, after the 7-day wait and the typed name) switches the user triggers of the company
-- tables off inside its own transaction, deletes that one company's rows and switches them back on
-- before it ends; foreign keys stay enforced throughout. Any failure rolls all of it back.

-- Stored files of removed companies, waiting for the scheduled file run to delete them.
create table app.p4_storage_removals (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null,
  bucket      text not null,
  path        text not null,
  status      text not null default 'pending' check (status in ('pending', 'removed', 'failed')),
  attempts    integer not null default 0,
  last_error  text check (char_length(last_error) <= 300),
  created_at  timestamptz not null default now(),
  removed_at  timestamptz,
  unique (bucket, path)
);
revoke all on app.p4_storage_removals from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- The Owner's full download (review S2-4, DL-1529)
-- ---------------------------------------------------------------------------

-- Every company table, by name: public tables with a tenant_id, and the tenants row. Device push keys
-- and sign-in codes are left out; hashed link codes and stored secret ids are left out by column.
create or replace function app.p4_export_tables() returns text[]
language sql stable
set search_path = ''
as $$
  select coalesce(array_agg(c.relname::text order by c.relname), '{}')
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relispartition
    and (c.relname = 'tenants'
         or exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped))
    and c.relname not in ('push_subscriptions', 'sms_otps')
$$;

create or replace function app.p4_export_owner_tenant() returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if not (select app.is_owner()) or app.current_tenant_id() is null then
    raise exception 'Only the Owner can download all company data.' using errcode = '42501';
  end if;
  return app.current_tenant_id();
end;
$$;

create or replace function public.company_export_tables() returns text[]
language plpgsql stable security definer
set search_path = ''
as $$
begin
  perform app.p4_export_owner_tenant();
  return app.p4_export_tables();
end;
$$;

-- One page of one table, in primary key order, as JSON rows. Only the Owner's own company.
create or replace function public.company_export_page(p_table text, p_offset integer default 0, p_limit integer default 1000)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.p4_export_owner_tenant();
  v_rel    regclass;
  v_cols   text;
  v_order  text;
  v_rows   jsonb;
begin
  if p_table is null or not (p_table = any (app.p4_export_tables())) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  v_rel := format('public.%I', p_table)::regclass;
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into v_cols
  from pg_attribute a
  where a.attrelid = v_rel and a.attnum > 0 and not a.attisdropped and a.attname !~ '(_hash|_secret_id)$';
  select string_agg(quote_ident(a.attname), ', ' order by array_position(i.indkey::int2[], a.attnum)) into v_order
  from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
  where i.indrelid = v_rel and i.indisprimary;
  execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from '
                 '(select %s from public.%I where %I = $1 order by %s offset $2 limit $3) x',
                 v_cols, p_table, case when p_table = 'tenants' then 'id' else 'tenant_id' end, coalesce(v_order, 'ctid'))
    into v_rows
    using v_tenant, greatest(coalesce(p_offset, 0), 0), least(greatest(coalesce(p_limit, 1000), 1), 2000);
  return jsonb_build_object('outcome', 'ok', 'rows', v_rows);
end;
$$;

-- The company's stored files (bucket, path, size). The file contents stay in storage.
create or replace function public.company_export_files() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.p4_export_owner_tenant();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('bucket', o.bucket_id, 'path', o.name,
                                        'size', (o.metadata ->> 'size')::bigint) order by o.bucket_id, o.name)
    from storage.objects o where o.name like v_tenant::text || '/%'), '[]'::jsonb);
end;
$$;

-- Logged once per download.
create or replace function public.company_export_started() returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.p4_export_owner_tenant();
begin
  perform app.log_activity(v_tenant, 'company.export.downloaded', 'tenants', v_tenant, null, null,
                           jsonb_build_object('status', app.tenant_status(v_tenant)));
end;
$$;

-- ===========================================================================
-- 7. The Super admin's door (DL-1523 onward)
-- ===========================================================================

create or replace function app.p4_set_status(p_tenant uuid, p_status text, p_reason text) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform set_config('app.p4_status_reason', left(coalesce(nullif(btrim(p_reason), ''), 'Not given'), 300), true);
  update public.tenant_subscriptions s set
    status = p_status,
    suspended_at = case when p_status = 'suspended' and s.status <> 'suspended' then now()
                        when p_status in ('active', 'read_only') then null else s.suspended_at end,
    removal_scheduled_at = case when p_status = 'scheduled_for_removal' and s.status <> 'scheduled_for_removal' then now()
                                when p_status <> 'scheduled_for_removal' and p_status <> 'removed' then null
                                else s.removal_scheduled_at end,
    updated_by_user_id = app.session_user_id(),
    updated_at = now()
  where s.tenant_id = p_tenant and s.status is distinct from p_status;
  perform set_config('app.p4_status_reason', '', true);
end;
$$;

-- Deletes every row of the company outside its billing records and its tenants row, its sign-ins,
-- and queues its stored files. Called only by the door after every check.
create or replace function app.p4_remove_tenant_data(p_tenant uuid) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tables  text[];
  v_table   text;
  v_users   uuid[];
  v_pass    integer;
  v_done    bigint;
  v_rows    bigint;
  v_failed  integer;
  v_total   bigint := 0;
  v_stuck   text[];
begin
  select coalesce(array_agg(sp.user_id), '{}') into v_users
  from public.staff_profiles sp where sp.tenant_id = p_tenant and sp.user_id is not null;

  insert into app.p4_storage_removals (tenant_id, bucket, path)
  select p_tenant, o.bucket_id, o.name from storage.objects o where o.name like p_tenant::text || '/%'
  on conflict (bucket, path) do nothing;

  delete from app_auth.ai_tokens t using app_auth.ai_grants g where g.id = t.grant_id and g.tenant_id = p_tenant;
  delete from app_auth.ai_call_counts c using app_auth.ai_grants g where g.id = c.grant_id and g.tenant_id = p_tenant;
  delete from app_auth.ai_auth_codes where tenant_id = p_tenant;
  delete from app_auth.ai_grants where tenant_id = p_tenant;
  delete from app_auth.sign_in_codes c using app_auth.sessions s where s.session_id = c.session_id and s.tenant_id = p_tenant;
  delete from app_auth.sign_in_codes where user_id = any (v_users);
  delete from app_auth.sessions where tenant_id = p_tenant or user_id = any (v_users);
  delete from app_auth.one_time_links where tenant_id = p_tenant;
  delete from app.delay_alerts_sent where tenant_id = p_tenant;
  delete from app.money_reminders_sent where tenant_id = p_tenant;
  delete from field_private.job_map_counts where tenant_id = p_tenant;
  delete from app.cash_handover_codes c using public.cash_handover_attempts a
  where a.id = c.attempt_id and a.tenant_id = p_tenant;

  -- Company tables, in passes: a row another row still points at waits for a later pass. Their
  -- user triggers (append-only rules, guards) are off only inside this transaction.
  select coalesce(array_agg(col.table_name::text order by col.table_name), '{}') into v_tables
    from information_schema.columns col
    join pg_catalog.pg_class c on c.relname = col.table_name and c.relkind = 'r'
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
    where col.table_schema = 'public' and col.column_name = 'tenant_id'
      and col.table_name not in ('tenants', 'tenant_subscriptions', 'subscription_payments',
                                 'tenant_status_history', 'tenant_module_overrides', 'sms_price');
  foreach v_table in array v_tables loop
    execute format('alter table public.%I disable trigger user', v_table);
  end loop;
  for v_pass in 1..30 loop
    v_done := 0;
    v_failed := 0;
    v_stuck := '{}';
    foreach v_table in array v_tables loop
      begin
        execute format('delete from public.%I where tenant_id = $1', v_table) using p_tenant;
        get diagnostics v_rows = row_count;
        v_done := v_done + v_rows;
      exception when foreign_key_violation then
        v_failed := v_failed + 1;
        v_stuck := v_stuck || v_table;
      end;
    end loop;
    v_total := v_total + v_done;
    exit when v_done = 0 and v_failed = 0;
  end loop;
  if v_failed > 0 or v_done > 0 then
    raise exception 'The company''s rows could not all be removed.' using errcode = 'P0001',
      detail = 'Still referenced: ' || array_to_string(v_stuck, ', ');
  end if;

  delete from app_auth.sign_in_state where user_id = any (v_users);
  delete from app_auth.credentials where user_id = any (v_users);
  delete from auth.users u where u.id = any (v_users)
    and not exists (select 1 from public.platform_admins pa where pa.user_id = u.id);
  foreach v_table in array v_tables loop
    execute format('alter table public.%I enable trigger user', v_table);
  end loop;
  return v_total;
end;
$$;

-- The first day of the next billing cycle: the day after "paid until", or (none set) the first day
-- of the next month (monthly) or next year (yearly) in the company's time zone (DL-1525).
create or replace function app.p4_next_cycle_start(p_tenant uuid) returns date
language sql stable security definer
set search_path = ''
as $$
  select coalesce(s.paid_until + 1,
                  case s.billing_cycle
                    when 'yearly' then (date_trunc('year', app.tenant_today(p_tenant)) + interval '1 year')::date
                    else (date_trunc('month', app.tenant_today(p_tenant)) + interval '1 month')::date end)
  from public.tenant_subscriptions s where s.tenant_id = p_tenant
$$;

create or replace function public.platform_tenant_action(
  p_session_id uuid, p_ip inet, p_action text, p_tenant uuid, p_values jsonb default '{}'::jsonb
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me      uuid;
  v_sub     public.tenant_subscriptions%rowtype;
  v_old     public.tenant_subscriptions%rowtype;
  v_plan    public.plans%rowtype;
  v_cur     public.plans%rowtype;
  v_name    text;
  v_key     text;
  v_state   text;
  v_reason  text;
  v_amount  numeric;
  v_from    date;
  v_to      date;
  v_paid_on date;
  v_req     uuid;
  v_id      uuid;
  v_count   integer;
  v_orig    public.subscription_payments%rowtype;
begin
  v_me := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can change a company''s subscription.' using errcode = '42501';
  end if;

  -- Platform-wide actions (no company).
  if p_action = 'set_sms_default' then
    v_amount := (p_values ->> 'price')::numeric;
    if v_amount is null or v_amount < 0 or v_amount > 100 then return jsonb_build_object('outcome', 'invalid'); end if;
    insert into public.sms_price_defaults (price_per_credit, note, set_by_user_id)
    values (round(v_amount, 4), left(nullif(btrim(p_values ->> 'note'), ''), 300), v_me);
    perform app.log_platform_activity('platform.sms_default.set', 'sms_price_defaults', null, null,
                                      jsonb_build_object('price', round(v_amount, 4)));
    return jsonb_build_object('outcome', 'ok');
  end if;
  if p_action = 'set_plan' then
    select * into v_plan from public.plans where plan_key = p_values ->> 'plan_key' for update;
    if not found then return jsonb_build_object('outcome', 'not_found'); end if;
    begin
      update public.plans set
        name = coalesce(nullif(btrim(p_values ->> 'name'), ''), name),
        branches_included = case when p_values ? 'branches_included' then (p_values ->> 'branches_included')::integer else branches_included end,
        monthly_price = case when p_values ? 'monthly_price' then (p_values ->> 'monthly_price')::numeric else monthly_price end,
        yearly_price = case when p_values ? 'yearly_price' then (p_values ->> 'yearly_price')::numeric else yearly_price end,
        extra_branch_monthly_price = case when p_values ? 'extra_branch_monthly_price' then (p_values ->> 'extra_branch_monthly_price')::numeric else extra_branch_monthly_price end,
        extra_branch_yearly_price = case when p_values ? 'extra_branch_yearly_price' then (p_values ->> 'extra_branch_yearly_price')::numeric else extra_branch_yearly_price end,
        is_active = coalesce((p_values ->> 'is_active')::boolean, is_active),
        updated_by_user_id = v_me, updated_at = now()
      where id = v_plan.id;
      if jsonb_typeof(p_values -> 'modules') = 'object' then
        update public.plan_modules pm set is_on = (p_values -> 'modules' ->> pm.module_key)::boolean
        where pm.plan_id = v_plan.id and p_values -> 'modules' ? pm.module_key
          and pm.is_on is distinct from (p_values -> 'modules' ->> pm.module_key)::boolean;
      end if;
    exception when check_violation or invalid_text_representation or numeric_value_out_of_range or not_null_violation then
      return jsonb_build_object('outcome', 'invalid');
    end;
    perform app.log_platform_activity('platform.plan.changed', 'plans', v_plan.id, to_jsonb(v_plan),
                                      p_values - 'request_key');
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_tenant is null then return jsonb_build_object('outcome', 'invalid'); end if;
  select * into v_sub from public.tenant_subscriptions where tenant_id = p_tenant for update;
  if not found then return jsonb_build_object('outcome', 'not_found'); end if;
  v_old := v_sub;
  if v_sub.status = 'removed' then return jsonb_build_object('outcome', 'removed'); end if;
  v_reason := nullif(btrim(p_values ->> 'reason'), '');

  if p_action = 'change_plan' then
    select * into v_plan from public.plans where plan_key = p_values ->> 'plan_key';
    if not found or not v_plan.is_active then return jsonb_build_object('outcome', 'invalid'); end if;
    select * into v_cur from public.plans where id = v_sub.plan_id;
    if p_values ? 'billing_cycle' then
      if p_values ->> 'billing_cycle' not in ('monthly', 'yearly') then return jsonb_build_object('outcome', 'invalid'); end if;
      update public.tenant_subscriptions set billing_cycle = p_values ->> 'billing_cycle' where tenant_id = p_tenant;
    end if;
    if v_plan.id = v_sub.plan_id then
      -- Same plan: a waiting downgrade is cancelled.
      update public.tenant_subscriptions set pending_plan_id = null, pending_plan_from = null,
        updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
      perform app.log_platform_activity('platform.subscription.plan_kept', 'tenant_subscriptions', p_tenant, to_jsonb(v_old), null);
      return jsonb_build_object('outcome', 'ok', 'effect', 'kept');
    end if;
    if v_plan.sort_order > v_cur.sort_order then
      -- Upgrade: now (DL-1525).
      update public.tenant_subscriptions set plan_id = v_plan.id, pending_plan_id = null, pending_plan_from = null,
        updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
      perform app.log_platform_activity('platform.subscription.upgraded', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                        jsonb_build_object('plan_key', v_plan.plan_key));
      return jsonb_build_object('outcome', 'ok', 'effect', 'now');
    end if;
    -- Downgrade: from the start of the next billing cycle (DL-1525).
    v_from := app.p4_next_cycle_start(p_tenant);
    update public.tenant_subscriptions set pending_plan_id = v_plan.id, pending_plan_from = v_from,
      updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
    perform app.log_platform_activity('platform.subscription.downgrade_scheduled', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                      jsonb_build_object('plan_key', v_plan.plan_key, 'from', v_from));
    return jsonb_build_object('outcome', 'ok', 'effect', 'later', 'from', v_from);
  end if;

  if p_action = 'set_override' then
    v_key := p_values ->> 'module_key';
    v_state := p_values ->> 'state';
    if v_key is null or not (v_key = any (app.p4_module_keys())) or v_state not in ('from_plan', 'on', 'off') then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if v_key = any (app.p4_required_module_keys()) and v_state = 'off' then
      return jsonb_build_object('outcome', 'required');
    end if;
    update public.tenant_module_overrides set override_state = v_state, reason = left(v_reason, 300),
      updated_by_user_id = v_me, updated_at = now()
    where tenant_id = p_tenant and module_key = v_key;
    perform app.log_platform_activity('platform.subscription.override', 'tenant_module_overrides', p_tenant, null,
                                      jsonb_build_object('module_key', v_key, 'state', v_state, 'reason', v_reason));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'set_branches' then
    begin
      v_count := (p_values ->> 'allowed_branches')::integer;
    exception when others then return jsonb_build_object('outcome', 'invalid');
    end;
    if v_count is null or v_count < 1 or v_count > 1000 then return jsonb_build_object('outcome', 'invalid'); end if;
    if v_count < (select count(*) from public.branches b where b.tenant_id = p_tenant and b.is_active) then
      return jsonb_build_object('outcome', 'below_active');
    end if;
    update public.tenant_subscriptions set allowed_branches = v_count, updated_by_user_id = v_me, updated_at = now()
    where tenant_id = p_tenant;
    perform app.log_platform_activity('platform.subscription.branches', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                      jsonb_build_object('allowed_branches', v_count));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'set_appointments' then
    update public.tenant_subscriptions set has_appointments_addon = coalesce((p_values ->> 'on')::boolean, false),
      updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
    perform app.log_platform_activity('platform.subscription.appointments', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                      jsonb_build_object('on', coalesce((p_values ->> 'on')::boolean, false)));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'set_paid_until' then
    begin
      v_to := (p_values ->> 'paid_until')::date;
    exception when others then return jsonb_build_object('outcome', 'invalid');
    end;
    if v_reason is null or char_length(v_reason) < 3 then return jsonb_build_object('outcome', 'reason_needed'); end if;
    update public.tenant_subscriptions set paid_until = v_to, updated_by_user_id = v_me, updated_at = now()
    where tenant_id = p_tenant;
    perform app.log_platform_activity('platform.subscription.paid_until', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                      jsonb_build_object('paid_until', v_to, 'reason', v_reason));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'set_state' then
    v_state := p_values ->> 'status';
    if v_state not in ('active', 'read_only', 'suspended', 'scheduled_for_removal') then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if v_reason is null or char_length(v_reason) < 3 then return jsonb_build_object('outcome', 'reason_needed'); end if;
    if v_state = 'scheduled_for_removal' and v_sub.status <> 'suspended' then
      return jsonb_build_object('outcome', 'not_suspended');
    end if;
    -- Back to Active with "paid until" already past would be undone by the next hourly run
    -- (review S2-1): the same call must then give a new "paid until" from today on.
    if v_state = 'active' then
      begin
        v_to := (p_values ->> 'paid_until')::date;
      exception when others then return jsonb_build_object('outcome', 'invalid');
      end;
      if v_to is not null then
        if v_to < app.tenant_today(p_tenant) then return jsonb_build_object('outcome', 'paid_until_past'); end if;
        update public.tenant_subscriptions set paid_until = v_to, updated_by_user_id = v_me, updated_at = now()
        where tenant_id = p_tenant;
      elsif v_sub.paid_until is not null and v_sub.paid_until < app.tenant_today(p_tenant) then
        return jsonb_build_object('outcome', 'paid_until_past');
      end if;
    end if;
    perform app.p4_set_status(p_tenant, v_state, v_reason);
    perform app.log_platform_activity('platform.subscription.state', 'tenant_subscriptions', p_tenant, to_jsonb(v_old),
                                      jsonb_build_object('status', v_state, 'reason', v_reason));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'record_payment' then
    begin
      v_amount := round((p_values ->> 'amount')::numeric, 2);
      v_paid_on := (p_values ->> 'paid_on')::date;
      v_from := (p_values ->> 'period_from')::date;
      v_to := (p_values ->> 'period_to')::date;
      v_req := (p_values ->> 'request_key')::uuid;
    exception when others then return jsonb_build_object('outcome', 'invalid');
    end;
    if v_req is null then return jsonb_build_object('outcome', 'invalid'); end if;
    select id into v_id from public.subscription_payments where request_key = v_req;
    if found then return jsonb_build_object('outcome', 'ok', 'id', v_id, 'repeat', true); end if;
    if v_amount is null or v_amount <= 0 or v_paid_on is null or v_from is null or v_to is null or v_to < v_from
       or nullif(btrim(p_values ->> 'method'), '') is null then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    begin
      insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, reference,
                                                period_from, period_to, note, recorded_by_user_id, request_key)
      values (p_tenant, 'payment', v_paid_on, v_amount, left(btrim(p_values ->> 'method'), 60),
              left(nullif(btrim(p_values ->> 'reference'), ''), 120), v_from, v_to,
              left(nullif(btrim(p_values ->> 'note'), ''), 300), v_me, v_req)
      returning id into v_id;
    exception when check_violation then return jsonb_build_object('outcome', 'invalid');
    end;
    -- Recording a payment extends "paid until" and brings a read-only or suspended company back (DL-1527).
    update public.tenant_subscriptions set paid_until = greatest(coalesce(paid_until, v_to), v_to),
      updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
    -- Only when the payment reaches today: otherwise the hourly run would move it back (review S2-1).
    if v_sub.status in ('read_only', 'suspended')
       and greatest(coalesce(v_sub.paid_until, v_to), v_to) >= app.tenant_today(p_tenant) then
      perform app.p4_set_status(p_tenant, 'active', 'Payment recorded');
    end if;
    perform app.log_platform_activity('platform.subscription.payment', 'subscription_payments', v_id, null,
                                      jsonb_build_object('tenant_id', p_tenant, 'amount', v_amount, 'period_to', v_to));
    return jsonb_build_object('outcome', 'ok', 'id', v_id);
  end if;

  if p_action = 'reverse_payment' then
    begin
      v_id := (p_values ->> 'payment_id')::uuid;
      v_req := (p_values ->> 'request_key')::uuid;
    exception when others then return jsonb_build_object('outcome', 'invalid');
    end;
    if v_req is null or v_id is null then return jsonb_build_object('outcome', 'invalid'); end if;
    if exists (select 1 from public.subscription_payments where request_key = v_req) then
      return jsonb_build_object('outcome', 'ok', 'repeat', true);
    end if;
    if v_reason is null or char_length(v_reason) < 3 then return jsonb_build_object('outcome', 'reason_needed'); end if;
    select * into v_orig from public.subscription_payments where tenant_id = p_tenant and id = v_id and entry_kind = 'payment';
    if not found then return jsonb_build_object('outcome', 'not_found'); end if;
    if exists (select 1 from public.subscription_payments where reverses_payment_id = v_id) then
      return jsonb_build_object('outcome', 'already_reversed');
    end if;
    insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, reference,
                                              period_from, period_to, note, reverses_payment_id, recorded_by_user_id, request_key)
    values (p_tenant, 'reversal', app.tenant_today(p_tenant), v_orig.amount, v_orig.method, v_orig.reference,
            v_orig.period_from, v_orig.period_to, left(v_reason, 300), v_id, v_me, v_req);
    perform app.log_platform_activity('platform.subscription.payment_reversed', 'subscription_payments', v_id, null,
                                      jsonb_build_object('tenant_id', p_tenant, 'reason', v_reason));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'set_sms_price' then
    begin
      v_amount := (p_values ->> 'price')::numeric;
      v_req := (p_values ->> 'request_key')::uuid;
    exception when others then return jsonb_build_object('outcome', 'invalid');
    end;
    if v_req is null or v_amount is null or v_amount < 0 or v_amount > 100 then return jsonb_build_object('outcome', 'invalid'); end if;
    if exists (select 1 from public.sms_price where request_key = v_req) then
      return jsonb_build_object('outcome', 'ok', 'repeat', true);
    end if;
    insert into public.sms_price (tenant_id, price_per_credit, note, set_by_user_id, request_key)
    values (p_tenant, round(v_amount, 4), left(nullif(btrim(p_values ->> 'note'), ''), 300), v_me, v_req);
    perform app.log_platform_activity('platform.sms_price.set', 'sms_price', p_tenant, null,
                                      jsonb_build_object('price', round(v_amount, 4)));
    return jsonb_build_object('outcome', 'ok');
  end if;

  if p_action = 'remove' then
    v_name := (select t.display_name from public.tenants t where t.id = p_tenant);
    if v_sub.status <> 'scheduled_for_removal' then return jsonb_build_object('outcome', 'not_scheduled'); end if;
    if v_sub.removal_scheduled_at is null or v_sub.removal_scheduled_at > now() - interval '7 days' then
      return jsonb_build_object('outcome', 'too_early', 'from', v_sub.removal_scheduled_at + interval '7 days');
    end if;
    if v_name is null or lower(btrim(coalesce(p_values ->> 'confirm_name', ''))) is distinct from lower(btrim(v_name)) then
      return jsonb_build_object('outcome', 'name_mismatch');
    end if;
    if v_reason is null or char_length(v_reason) < 3 then return jsonb_build_object('outcome', 'reason_needed'); end if;
    -- Removal takes a short lock on every company table; if a busy table does not free up within
    -- 5 seconds, nothing is removed and the Super admin tries again (review S3-2).
    perform set_config('lock_timeout', '5s', true);
    begin
      v_count := app.p4_remove_tenant_data(p_tenant);
    exception when lock_not_available or deadlock_detected then
      perform set_config('lock_timeout', '0', true);
      return jsonb_build_object('outcome', 'busy');
    end;
    perform set_config('lock_timeout', '0', true);
    perform set_config('app.p4_status_reason', left(v_reason, 300), true);
    update public.tenant_subscriptions set status = 'removed', removed_at = now(), removal_reason = left(v_reason, 300),
      updated_by_user_id = v_me, updated_at = now() where tenant_id = p_tenant;
    perform set_config('app.p4_status_reason', '', true);
    perform app.log_platform_activity('platform.tenant.removed', 'tenants', p_tenant, null,
                                      jsonb_build_object('name', v_name, 'reason', v_reason, 'rows', v_count));
    return jsonb_build_object('outcome', 'ok', 'rows', v_count);
  end if;

  return jsonb_build_object('outcome', 'invalid');
end;
$$;

-- ===========================================================================
-- 8. Hourly run: due downgrades, then automatic state moves (DL-1525, DL-1526)
-- ===========================================================================

create or replace function app.run_subscription_states() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  r       record;
  v_today date;
  v_count integer := 0;
  v_err   text;
begin
  for r in select s.* from public.tenant_subscriptions s where s.status <> 'removed' order by s.tenant_id loop
    -- One company's problem never stops the others (review S3-6): it is rolled back on its own,
    -- written to the database log and to the company's activity log, and tried again next hour.
    begin
      v_today := app.tenant_today(r.tenant_id);
      if v_today is null then continue; end if;
      -- A downgrade waiting for its date.
      if r.pending_plan_id is not null and r.pending_plan_from <= v_today then
        update public.tenant_subscriptions set plan_id = r.pending_plan_id, pending_plan_id = null, pending_plan_from = null,
          updated_at = now() where tenant_id = r.tenant_id;
        v_count := v_count + 1;
      end if;
      -- Active -> read-only the day after "paid until"; read-only -> suspended 30 days later;
      -- suspended -> scheduled for removal after 90 days. Removal itself always waits for the Super admin.
      if r.status = 'active' and r.paid_until is not null and v_today > r.paid_until then
        perform app.p4_set_status(r.tenant_id, 'read_only', 'Paid until date passed');
        v_count := v_count + 1;
      elsif r.status = 'read_only' and r.paid_until is not null and v_today > r.paid_until + 30 then
        perform app.p4_set_status(r.tenant_id, 'suspended', '30 days after the paid until date');
        v_count := v_count + 1;
      elsif r.status = 'suspended' and r.suspended_at is not null and r.suspended_at <= now() - interval '90 days' then
        perform app.p4_set_status(r.tenant_id, 'scheduled_for_removal', '90 days after suspension');
        v_count := v_count + 1;
      end if;
    exception when others then
      get stacked diagnostics v_err = message_text;
      raise warning 'homedesk-subscription-states: company % failed: %', r.tenant_id, v_err;
      begin
        perform app.log_activity(r.tenant_id, 'subscription.states.failed', 'tenant_subscriptions', null, null, null,
                                 jsonb_build_object('error', left(v_err, 300)));
      exception when others then
        null;
      end;
    end;
  end loop;
  return v_count;
end;
$$;

select cron.schedule('homedesk-subscription-states', '7 * * * *', $$select app.run_subscription_states()$$);

-- Removed companies' stored files: the scheduled file run reads and confirms them (server key only).
create or replace function public.platform_storage_removals_due(p_limit integer default 200)
returns table (id uuid, bucket text, path text)
language sql stable security definer
set search_path = ''
as $$
  select r.id, r.bucket, r.path from app.p4_storage_removals r
  where r.status <> 'removed' and r.attempts < 20
  order by r.created_at limit greatest(1, least(coalesce(p_limit, 200), 500))
$$;

create or replace function public.platform_storage_removal_done(p_ids uuid[], p_error text) returns void
language sql volatile security definer
set search_path = ''
as $$
  update app.p4_storage_removals r set
    status = case when p_error is null then 'removed' else 'failed' end,
    removed_at = case when p_error is null then now() end,
    attempts = r.attempts + 1,
    last_error = left(p_error, 300)
  where r.id = any (p_ids)
$$;

-- ===========================================================================
-- 9. Rights
-- ===========================================================================

revoke execute on function app.tenant_status(uuid), app.module_on(uuid, text), app.tenant_paused(uuid),
  app.p4_table_module(text), app.p4_unguarded_tables(), app.tg_p4_write_guard(), app.p4_attach_write_guards(),
  app.tg_p4_branch_limit(), app.p4_set_status(uuid, text, text), app.p4_remove_tenant_data(uuid),
  app.p4_next_cycle_start(uuid), app.run_subscription_states()
from public, anon;
-- Used inside read rules, triggers and the session check, so signed-in people run them. They take
-- any company id and answer only its state (Active, Read-only and so on) or whether a module is on:
-- never a name, a person or a record (review S3-3).
grant execute on function app.tenant_status(uuid), app.module_on(uuid, text), app.tenant_paused(uuid),
  app.p4_table_module(text), app.p4_unguarded_tables(), app.tg_p4_write_guard(), app.tg_p4_branch_limit()
to authenticated, service_role;
revoke execute on function app.p4_attach_write_guards(), app.p4_set_status(uuid, text, text),
  app.p4_remove_tenant_data(uuid), app.p4_next_cycle_start(uuid), app.run_subscription_states()
from authenticated;
-- Removal, state changes and re-attaching the guard run only inside the Super admin's door, the
-- hourly run and migrations: the server key cannot call them directly (review S3-3).
revoke execute on function app.p4_set_status(uuid, text, text), app.p4_remove_tenant_data(uuid),
  app.p4_attach_write_guards() from service_role;
grant execute on function app.p4_next_cycle_start(uuid), app.run_subscription_states() to service_role;

-- The Owner's full download (DL-1529): the helpers run only inside the doors.
revoke execute on function app.p4_is_company_owner(uuid, uuid), app.p4_export_tables(), app.p4_export_owner_tenant()
from public, anon, authenticated, service_role;
revoke execute on function public.company_export_tables(), public.company_export_page(text, integer, integer),
  public.company_export_files(), public.company_export_started() from public, anon;
grant execute on function public.company_export_tables(), public.company_export_page(text, integer, integer),
  public.company_export_files(), public.company_export_started() to authenticated;

revoke execute on function public.my_company_plan() from public, anon;
grant execute on function public.my_company_plan() to authenticated;
revoke execute on function public.platform_tenant_action(uuid, inet, text, uuid, jsonb),
  public.platform_storage_removals_due(integer), public.platform_storage_removal_done(uuid[], text)
from public, anon, authenticated;
grant execute on function public.platform_tenant_action(uuid, inet, text, uuid, jsonb),
  public.platform_storage_removals_due(integer), public.platform_storage_removal_done(uuid[], text)
to service_role;
