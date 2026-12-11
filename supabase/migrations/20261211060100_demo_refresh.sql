-- Daily demo data for sandbox companies (Ibrahim, 10 Dec 2026; DL-2530 to DL-2534, DL-2539 to DL-2541).
-- Tier C (writes orders, money rows and a scheduled job). Cards TC-P5M1-03 to TC-P5M1-05.
--
-- What it does, in plain words:
--   * A platform-only list of sandbox companies (public.demo_sandboxes). Only a super admin sees the
--     list (a company's Owner sees only their own row); no company can put itself on it or switch it
--     (no write rights for anyone signed in). A company that is
--     not on the list is never touched (DL-2530).
--   * For each company on the list, a scheduled run fills realistic demo records: customers with
--     addresses and family members, VIP customers, flags and notes, leads with calls, follow-up
--     calls, announcements, and orders in every workspace the company has, in every stage
--     (pending leads, new, ready, dispatched, started or out for delivery, on hold where the
--     workspace has it, completed, cancelled with each reason, put off to a call-back date, and
--     orders for a later day). Completed orders carry an invoice and payments in every active mode
--     (cash at the door or the desk, UPI, card, Pay Later with settlements, advance payments),
--     cash handovers by the field staff (one left un-handed on purpose), ratings, complaints with
--     their history, and loyalty points and referrals when the company has Loyalty on.
--   * It uses only what the company itself has set up (its branches, workspaces, stages, staff,
--     transport, vehicles, drivers, payment modes, complaint categories). Words such as names,
--     places and what is ordered come from the company's own demo pack (a JSON list kept on the
--     sandbox row), so no industry and no company is written into the product (DL-2531).
--   * Safe to run again: every record has a fixed id worked out from the company and a natural key
--     (the day and the slot), and a day is loaded once (public.demo_refresh_days). A second run the
--     same day adds nothing. One company at a time, under a lock (DL-2532).
--   * Days before today are written in their final state with their own dates. Today's orders are
--     created open, at the time of the run, so the evening auto-close (when on) closes those it
--     may; the next day's run (after 12:05 AM company time) adds that day's orders (DL-2533).
--   * The day does not drift: each run first finishes the demo orders of earlier days that are still
--     open (the evening auto-close leaves unpaid ones open): it adds the invoice and the payment at
--     the desk and completes them. It also hands over the field staff's cash of every earlier day,
--     except one person's cash of yesterday, left in hand on purpose (DL-2539).
--   * One order that the database refuses is left out and the run goes on; the last error is kept
--     on the sandbox row, and the money rules are checked before the run ends (DL-2540).
--   * Nothing is deleted or edited: money rows are only added, each with its own business date.

-- ---------------------------------------------------------------------------
-- 1. Tables (platform only)
-- ---------------------------------------------------------------------------

create table public.demo_sandboxes (
  tenant_id        uuid primary key references public.tenants (id) on delete restrict,
  is_on            boolean not null default true,
  pack             jsonb not null default '{}'::jsonb check (jsonb_typeof(pack) = 'object'),
  days_back        smallint not null default 14 check (days_back between 0 and 60),
  orders_per_day   smallint not null default 18 check (orders_per_day between 4 and 60),
  last_run_at      timestamptz,
  last_error       text,
  created_at       timestamptz not null default now(),
  created_by       uuid,
  updated_at       timestamptz
);

comment on table public.demo_sandboxes is
  'Sandbox companies that get daily demo data (DL-2530). Platform only: set by Light Blue IT Solutions, never by a company.';

create table public.demo_refresh_days (
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  business_date  date not null,
  counts         jsonb not null default '{}'::jsonb,
  created_at     timestamptz not null default now(),
  created_by     uuid,
  primary key (tenant_id, business_date)
);

comment on table public.demo_refresh_days is 'One row per sandbox company and day loaded with demo data (DL-2532).';

alter table public.demo_sandboxes enable row level security;
alter table public.demo_refresh_days enable row level security;
revoke all on public.demo_sandboxes, public.demo_refresh_days from anon, authenticated;
grant select on public.demo_sandboxes, public.demo_refresh_days to authenticated;
grant all on public.demo_sandboxes, public.demo_refresh_days to service_role;

create policy demo_sandboxes_super_admin_read on public.demo_sandboxes for select to authenticated
  using ((select app.is_super_admin()));
create policy demo_refresh_days_super_admin_read on public.demo_refresh_days for select to authenticated
  using ((select app.is_super_admin()));
-- A company's Owner may see that their own company is a demo sandbox (and which days were loaded);
-- nobody signed in to a company can change either list.
create policy demo_sandboxes_owner_read on public.demo_sandboxes for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) and (select app.is_owner()));
create policy demo_refresh_days_owner_read on public.demo_refresh_days for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) and (select app.is_owner()));

create trigger demo_sandboxes_row_defaults before insert or update on public.demo_sandboxes
  for each row execute function app.tg_row_defaults();
create trigger demo_refresh_days_row_defaults before insert on public.demo_refresh_days
  for each row execute function app.tg_row_defaults('no_updated_at');

-- ---------------------------------------------------------------------------
-- 2. Small helpers
-- ---------------------------------------------------------------------------

-- A fixed id for a company's demo record (the same key always gives the same id).
create or replace function app.demo_id(p_tenant_id uuid, p_key text) returns uuid
language sql immutable
set search_path = ''
as $$ select md5(p_tenant_id::text || '|demo|' || p_key)::uuid $$;

-- A fixed number from 0 to 1 for a key (the same key always gives the same number).
create or replace function app.demo_rand(p_tenant_id uuid, p_key text) returns double precision
language sql immutable
set search_path = ''
as $$ select ('x' || substr(md5(p_tenant_id::text || '|rand|' || p_key), 1, 8))::bit(32)::bigint / 4294967296.0 $$;

-- Picks one text from a JSON list by a fixed number; the fallback when the list is empty.
create or replace function app.demo_pick(p_list jsonb, p_r double precision, p_fallback text) returns text
language sql immutable
set search_path = ''
as $$
  select coalesce(
    case when jsonb_typeof(p_list) = 'array' and jsonb_array_length(p_list) > 0
         then p_list ->> least(floor(p_r * jsonb_array_length(p_list))::int, jsonb_array_length(p_list) - 1) end,
    p_fallback)
$$;

-- Picks one id from an array by a fixed number (null for an empty array).
create or replace function app.demo_pick_id(p_ids uuid[], p_r double precision) returns uuid
language sql immutable
set search_path = ''
as $$
  select case when coalesce(cardinality(p_ids), 0) = 0 then null
              else p_ids[1 + least(floor(p_r * cardinality(p_ids))::int, cardinality(p_ids) - 1)] end
$$;

-- One payment line, with the Pay Later movement it needs (same rows as public.money_action's
-- record_payment and the settlement door write). Returns the payment id.
create or replace function app.demo_payment(p_tenant_id uuid, p_branch_id uuid, p_job public.jobs, p_kind text,
                                            p_mode public.payment_modes, p_amount numeric, p_collector_staff uuid,
                                            p_collector_driver uuid, p_is_desk boolean, p_date date, p_at timestamptz,
                                            p_by uuid, p_key text, p_customer_id uuid default null)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id     uuid := app.demo_id(p_tenant_id, 'pay|' || p_key);
  v_wallet public.wallets;
begin
  if exists (select 1 from public.payments p where p.tenant_id = p_tenant_id and p.id = v_id) then
    return v_id;
  end if;
  insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               reference, collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                               business_date, request_key, created_at, created_by)
  values (v_id, p_tenant_id, p_branch_id, p_job.id, case when p_job.id is not null then app.money_bill_id(p_job) end,
          p_kind, p_mode.id, p_mode.is_cash_like, p_amount,
          case when p_mode.base_key in ('upi', 'card') then upper(substr(md5(p_key), 1, 12)) end,
          p_collector_staff, p_collector_driver, p_is_desk, p_date, app.demo_id(p_tenant_id, 'paykey|' || p_key),
          p_at, p_by);
  if p_mode.base_key = 'pay_later' and p_kind = 'final' then
    v_wallet := app.pay_later_wallet(p_tenant_id, p_job.customer_id, p_by);
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       business_date, request_key, created_at, created_by)
    values (p_tenant_id, p_branch_id, v_wallet.id, p_job.customer_id, 'charge', p_amount, p_job.id, v_id, p_date,
            app.demo_id(p_tenant_id, 'wekey|' || p_key), p_at, p_by);
  elsif p_kind = 'pay_later_settlement' then
    v_wallet := app.pay_later_wallet(p_tenant_id, p_customer_id, p_by);
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       business_date, request_key, created_at, created_by)
    values (p_tenant_id, p_branch_id, v_wallet.id, p_customer_id, 'settlement', p_amount, p_job.id, v_id, p_date,
            app.demo_id(p_tenant_id, 'wekey|' || p_key), p_at, p_by);
  end if;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The refresh for one company
-- ---------------------------------------------------------------------------

create or replace function app.demo_refresh(p_tenant_id uuid, p_now timestamptz default now()) returns jsonb
language plpgsql
security definer
set search_path = ''
set lock_timeout = '5s'
as $$
declare
  v_box       public.demo_sandboxes;
  v_ts        public.tenant_settings;
  v_tz        text;
  v_today     date;
  v_pack      jsonb;
  v_loyalty   public.loyalty_settings;
  v_loy_on    boolean;
  -- The company's own set-up.
  v_branches  uuid[];
  v_owner     uuid;
  v_desk      uuid[];
  v_cashier   uuid[];
  v_manager   uuid[];
  v_field     uuid[];
  v_drivers   uuid[];
  v_office    uuid[];
  v_ext       uuid[];
  v_vehicles  uuid[];
  v_t_own     uuid;
  v_t_vehicle uuid;
  v_t_ext     uuid;
  v_m_cash    public.payment_modes;
  v_m_upi     public.payment_modes;
  v_m_card    public.payment_modes;
  v_m_pl      public.payment_modes;
  v_customers uuid[];
  v_cats      uuid[];
  v_cancelcat uuid[];
  -- Loop state.
  v_n         integer;
  v_i         integer;
  v_d         date;
  v_day       integer;
  v_slot      integer;
  v_key       text;
  v_r         double precision;
  v_r2        double precision;
  v_id        uuid;
  v_job       public.jobs;
  v_ws        record;
  v_branch    uuid;
  v_cust      uuid;
  v_addr      uuid;
  v_stage     record;
  v_plan      text;
  v_staff     uuid;
  v_by        uuid;
  v_at        timestamptz;
  v_amount    numeric;
  v_mode      public.payment_modes;
  v_pay_id    uuid;
  v_is_desk   boolean;
  v_bill_no   text;
  v_count     jsonb := '{}'::jsonb;
  v_jobs_made integer := 0;
  v_days_made integer := 0;
  v_handover  record;
  v_attempt   uuid;
  v_ho        uuid;
  v_link      uuid;
  v_rating    uuid;
  v_cmp       uuid;
  v_names_f   jsonb;
  v_wallet    public.wallets;
  v_names_l   jsonb;
  v_areas     jsonb;
  v_err       text;
  v_bal       numeric;
  v_settled   integer := 0;
  v_field_pay boolean;
  v_sc        double precision := 1;
  v_hodate    date;
  v_counted   boolean;
begin
  select * into v_box from public.demo_sandboxes b where b.tenant_id = p_tenant_id;
  if v_box.tenant_id is null or not v_box.is_on then
    raise exception 'This company is not a demo sandbox.' using errcode = '42501', hint = 'not_a_sandbox';
  end if;
  if app.tenant_status(p_tenant_id) <> 'active' then
    return jsonb_build_object('skipped', 'not_active');
  end if;
  -- One refresh per company at a time.
  perform pg_advisory_xact_lock(hashtextextended('homedesk-demo-refresh|' || p_tenant_id::text, 0));

  select * into v_ts from public.tenant_settings s where s.tenant_id = p_tenant_id;
  v_tz := v_ts.time_zone;
  v_today := (p_now at time zone v_tz)::date;
  v_pack := v_box.pack;
  v_names_f := v_pack -> 'first_names';
  v_names_l := v_pack -> 'last_names';
  v_areas := v_pack -> 'areas';
  select * into v_loyalty from public.loyalty_settings l where l.tenant_id = p_tenant_id;
  v_loy_on := coalesce(v_loyalty.is_loyalty_on, false) and app.module_on(p_tenant_id, 'loyalty');

  -- The company's own branches, people and set-up. Nothing here is fixed to one company.
  select array_agg(b.id order by b.created_at, b.id) into v_branches
  from public.branches b where b.tenant_id = p_tenant_id and b.is_active;
  if coalesce(cardinality(v_branches), 0) = 0 then
    return jsonb_build_object('skipped', 'no_branches');
  end if;
  select sp.id into v_owner from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
  order by sp.created_at, sp.id limit 1;
  select array_agg(sp.id order by sp.id) filter (where r.base_key = 'receptionist'),
         array_agg(sp.id order by sp.id) filter (where r.base_key = 'cashier'),
         array_agg(sp.id order by sp.id) filter (where r.base_key = 'branch_manager'),
         array_agg(sp.id order by sp.id) filter (where r.is_driver),
         array_agg(sp.id order by sp.id) filter (where not r.is_driver and (r.base_key = 'field_staff'
                                                  or exists (select 1 from public.roles r0 where r0.id = r.copied_from_role_id and r0.base_key = 'field_staff'))),
         array_agg(sp.id order by sp.id) filter (where r.base_key in ('owner', 'branch_manager', 'receptionist', 'cashier'))
  into v_desk, v_cashier, v_manager, v_drivers, v_field, v_office
  from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active';
  if v_owner is null then
    return jsonb_build_object('skipped', 'no_owner');
  end if;
  v_desk := coalesce(v_desk, array[v_owner]);
  v_cashier := coalesce(v_cashier, v_manager, array[v_owner]);
  v_manager := coalesce(v_manager, array[v_owner]);
  v_office := coalesce(v_office, array[v_owner]);
  v_field := coalesce(v_field, '{}');
  v_drivers := coalesce(v_drivers, '{}');
  select array_agg(e.id order by e.id) into v_ext from public.external_drivers e where e.tenant_id = p_tenant_id and e.is_active;
  select array_agg(v.id order by v.id) into v_vehicles from public.vehicles v where v.tenant_id = p_tenant_id and v.is_active;
  select t.id into v_t_own from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and not t.needs_driver and not t.is_external order by t.sort_order limit 1;
  select t.id into v_t_vehicle from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and t.needs_driver order by t.sort_order limit 1;
  select t.id into v_t_ext from public.transport_options t
  where t.tenant_id = p_tenant_id and t.is_active and t.is_external order by t.sort_order limit 1;
  select * into v_m_cash from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'cash' and m.is_active and not m.is_locked;
  select * into v_m_upi from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'upi' and m.is_active and not m.is_locked;
  select * into v_m_card from public.payment_modes m where m.tenant_id = p_tenant_id and m.base_key = 'card' and m.is_active and not m.is_locked;
  select * into v_m_pl from public.payment_modes m
  where m.tenant_id = p_tenant_id and m.base_key = 'pay_later' and m.is_active and not m.is_locked and v_ts.is_pay_later_on;
  if v_m_cash.id is null then
    return jsonb_build_object('skipped', 'no_cash_mode');
  end if;
  select array_agg(c.id order by c.sort_order, c.id) into v_cats from public.choice_lists c
  where c.tenant_id = p_tenant_id and c.list_key = 'complaint_category' and c.is_active;
  select array_agg(c.id order by c.id) into v_cancelcat from public.job_cancel_categories c
  where c.tenant_id = p_tenant_id and c.is_active;

  -- -------------------------------------------------------------------------
  -- 3a. Customers (once): 60, some with a second address or family members.
  -- -------------------------------------------------------------------------
  for v_i in 1..60 loop
    v_id := app.demo_id(p_tenant_id, 'customer|' || v_i);
    v_r := app.demo_rand(p_tenant_id, 'customer|' || v_i);
    v_branch := app.demo_pick_id(v_branches, app.demo_rand(p_tenant_id, 'customer-branch|' || v_i));
    if not exists (select 1 from public.customers c where c.tenant_id = p_tenant_id and c.id = v_id)
       and not exists (select 1 from public.customers c where c.tenant_id = p_tenant_id
                       and c.mobile = '70000' || lpad(v_i::text, 5, '0')) then
      insert into public.customers (id, tenant_id, mobile, name, gender, preferred_branch_id, source, created_at, created_by)
      values (v_id, p_tenant_id, '70000' || lpad(v_i::text, 5, '0'),
              app.demo_pick(v_names_f, v_r, 'Customer') || ' ' ||
                app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'surname|' || v_i), lpad(v_i::text, 3, '0')),
              (array['male', 'female', 'not_given'])[1 + (v_i % 3)], v_branch,
              (array['phone', 'walk_in', 'whatsapp', 'referral', 'phone'])[1 + (v_i % 5)],
              p_now - make_interval(days => 120 - v_i), app.demo_pick_id(v_desk, v_r));
      insert into public.customer_addresses (id, tenant_id, customer_id, label, address_text, landmark, pin_code, is_default,
                                             created_at, created_by)
      values (app.demo_id(p_tenant_id, 'address|' || v_i), p_tenant_id, v_id, 'home',
              (10 + v_i) || ', ' || app.demo_pick(v_areas, app.demo_rand(p_tenant_id, 'area|' || v_i), 'Main Road'),
              case when v_i % 4 = 0 then 'Near the bus stop' end,
              coalesce((select b.pin_code from public.branches b where b.tenant_id = p_tenant_id and b.id = v_branch
                        and b.pin_code ~ '^[1-9][0-9]{5}$'), '560001'),
              true, p_now - make_interval(days => 120 - v_i), app.demo_pick_id(v_desk, v_r));
      if v_i % 7 = 0 then
        insert into public.customer_addresses (id, tenant_id, customer_id, label, label_text, address_text, pin_code, is_default,
                                               created_at, created_by)
        values (app.demo_id(p_tenant_id, 'address2|' || v_i), p_tenant_id, v_id, 'work', 'Office',
                'Floor ' || (v_i % 5 + 1) || ', ' || app.demo_pick(v_areas, app.demo_rand(p_tenant_id, 'area2|' || v_i), 'Main Road'),
                coalesce((select b.pin_code from public.branches b where b.tenant_id = p_tenant_id and b.id = v_branch
                          and b.pin_code ~ '^[1-9][0-9]{5}$'), '560001'),
                false, p_now - make_interval(days => 100 - v_i), app.demo_pick_id(v_desk, v_r));
      end if;
      if v_i % 4 = 1 then
        insert into public.customer_people (id, tenant_id, customer_id, name, relation, created_at, created_by)
        values (app.demo_id(p_tenant_id, 'person|' || v_i), p_tenant_id, v_id,
                app.demo_pick(v_names_f, app.demo_rand(p_tenant_id, 'person|' || v_i), 'Family member') || ' ' ||
                  app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'surname|' || v_i), ''),
                (array['Mother', 'Father', 'Spouse', 'Child'])[1 + (v_i % 4)],
                p_now - make_interval(days => 110 - v_i), app.demo_pick_id(v_desk, v_r));
      end if;
      if v_i % 10 = 3 then
        update public.customers set is_vip = true, vip_since = p_now - make_interval(days => 30)
        where tenant_id = p_tenant_id and id = v_id;
      end if;
      if v_i % 12 = 5 then
        insert into public.customer_notes (tenant_id, customer_id, body, created_at, created_by)
        values (p_tenant_id, v_id, app.demo_pick(v_pack -> 'customer_notes', v_r, 'Prefers a call before the visit.'),
                p_now - make_interval(days => 20), app.demo_pick_id(v_office, v_r));
      end if;
      if v_i % 15 = 4 then
        insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_at, created_by)
        select p_tenant_id, v_id, f.id, p_now - make_interval(days => 10), v_owner
        from public.flag_types f where f.tenant_id = p_tenant_id and f.is_active
        order by f.sort_order, f.id limit 1;
      end if;
    end if;
  end loop;
  select array_agg(c.id order by c.id) into v_customers from public.customers c
  where c.tenant_id = p_tenant_id and c.status = 'active'
    and c.id in (select app.demo_id(p_tenant_id, 'customer|' || g) from generate_series(1, 60) g);
  if coalesce(cardinality(v_customers), 0) = 0 then
    return jsonb_build_object('skipped', 'no_customers');
  end if;

  -- -------------------------------------------------------------------------
  -- 3b. Leads, calls and announcements (once).
  -- -------------------------------------------------------------------------
  if not exists (select 1 from public.leads l where l.tenant_id = p_tenant_id and l.id = app.demo_id(p_tenant_id, 'lead|1')) then
    for v_i in 1..12 loop
      v_r := app.demo_rand(p_tenant_id, 'lead|' || v_i);
      v_plan := (array['new', 'new', 'follow_up', 'follow_up', 'follow_up', 'closed_not_interested', 'closed_invalid',
                       'closed_existing_customer', 'new', 'follow_up', 'closed_unreachable', 'new'])[v_i];
      v_branch := app.demo_pick_id(v_branches, v_r);
      insert into public.leads (id, tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                                interested_workspace_id, source, campaign_name, status, unanswered_attempts, next_call_at,
                                notes, closed_reason, created_at, created_by)
      values (app.demo_id(p_tenant_id, 'lead|' || v_i), p_tenant_id, v_branch, app.demo_pick_id(v_office, v_r),
              '71000' || lpad(v_i::text, 5, '0'),
              app.demo_pick(v_names_f, app.demo_rand(p_tenant_id, 'leadname|' || v_i), 'Lead') || ' ' ||
                app.demo_pick(v_names_l, app.demo_rand(p_tenant_id, 'leadsurname|' || v_i), lpad(v_i::text, 2, '0')),
              app.demo_pick(v_areas, v_r, null), null,
              (select bw.workspace_id from public.branch_workspaces bw where bw.tenant_id = p_tenant_id and bw.branch_id = v_branch
               order by bw.workspace_id limit 1),
              (array['campaign', 'walk_in_enquiry', 'referral', 'other', 'import'])[1 + (v_i % 5)],
              case when v_i % 5 = 1 then app.demo_pick(v_pack -> 'campaigns', v_r, 'Season offer') end,
              v_plan, case when v_plan = 'closed_unreachable' then 5 when v_plan = 'follow_up' then 1 else 0 end,
              case when v_plan = 'follow_up' then p_now + make_interval(hours => v_i) end,
              null, case when v_plan = 'closed_not_interested' then 'Not needed now' end,
              p_now - make_interval(days => 15 - v_i), app.demo_pick_id(v_office, v_r));
      if v_plan in ('follow_up', 'closed_not_interested', 'closed_unreachable') then
        insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, next_call_at, reason, request_key, created_at, created_by)
        values (p_tenant_id, v_branch, app.demo_id(p_tenant_id, 'lead|' || v_i),
                case v_plan when 'follow_up' then 'interested_later' when 'closed_not_interested' then 'not_interested' else 'no_answer' end,
                case when v_plan = 'follow_up' then p_now + make_interval(hours => v_i) end,
                case when v_plan = 'closed_not_interested' then 'Not needed now' end,
                app.demo_id(p_tenant_id, 'leadcall|' || v_i), p_now - make_interval(days => 14 - v_i, hours => 2),
                app.demo_pick_id(v_office, v_r));
      end if;
    end loop;

    insert into public.announcements (id, tenant_id, title, message, branch_ids, role_ids, must_acknowledge, show_from, show_until,
                                      created_at, created_by)
    values
      (app.demo_id(p_tenant_id, 'announcement|1'), p_tenant_id,
       app.demo_pick(v_pack -> 'announcements', 0, 'Welcome to the demo company'),
       'This company is filled with demo records every night. Try any screen: nothing here is real.',
       '{}', '{}', false, p_now - interval '1 day', p_now + interval '60 days', p_now - interval '1 day', v_owner),
      (app.demo_id(p_tenant_id, 'announcement|2'), p_tenant_id,
       app.demo_pick(v_pack -> 'announcements', 0.5, 'Cash handover by 8 PM'),
       'Please hand over the cash you collected to the desk before you leave each day.',
       '{}', '{}', true, p_now - interval '2 days', p_now + interval '30 days', p_now - interval '2 days', v_owner)
    on conflict do nothing;
  end if;

  -- -------------------------------------------------------------------------
  -- 3b2. Earlier days' demo orders still open are finished (DL-2539): the invoice, the payment at the
  -- desk, any missing extra field, then Completed. Demo orders left on hold are finished too, so they
  -- do not pile up. Orders the rules still hold (a proof photo, a verification) stay open. Pending
  -- leads have their own nightly auto-cancel. Call-backs whose date has passed are cancelled
  -- ("not reachable"), so the overdue call-back list does not grow by one a day.
  -- -------------------------------------------------------------------------
  for v_job in
    select j.* from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null
      and j.is_deferred and j.call_back_on < v_today
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || r.business_date::text || '|' || g)
                   from public.demo_refresh_days r, generate_series(1, 80) g
                   where r.tenant_id = p_tenant_id and r.business_date < v_today and r.business_date >= v_today - 60)
  loop
    begin
      select j.* into v_job from public.jobs j
      where j.tenant_id = p_tenant_id and j.id = v_job.id and j.completed_at is null and j.cancelled_at is null
        and j.is_deferred and j.call_back_on < v_today
      for no key update skip locked;
      continue when not found;
      v_by := app.demo_pick_id(v_desk, app.demo_rand(p_tenant_id, 'settleby|' || v_job.id));
      update public.jobs
      set stage_id = app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'cancelled'),
          stage_changed_at = p_now, cancelled_at = p_now, cancelled_by = v_by, cancel_reason = 'not_reachable'
      where tenant_id = p_tenant_id and id = v_job.id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
      values (p_tenant_id, v_job.id, v_job.branch_id, 'cancelled', v_job.stage_id,
              app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'cancelled'), 'not_reachable', v_by, p_now);
    exception when others then
      get stacked diagnostics v_err = message_text;
      v_err := left('call-back ' || v_job.job_number || ': ' || v_err, 300);
    end;
  end loop;

  for v_job in
    select j.* from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null
      and not j.is_pending_lead and not j.is_deferred and j.cancel_requested_at is null
      and j.requested_on < v_today
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || r.business_date::text || '|' || g)
                   from public.demo_refresh_days r, generate_series(1, 80) g
                   where r.tenant_id = p_tenant_id and r.business_date < v_today and r.business_date >= v_today - 60)
    order by j.created_at
  loop
    begin
      -- The same filter again under the lock: a person may have changed the order since it was read.
      select j.* into v_job from public.jobs j
      where j.tenant_id = p_tenant_id and j.id = v_job.id and j.completed_at is null and j.cancelled_at is null
        and not j.is_pending_lead and not j.is_deferred and j.cancel_requested_at is null and j.requested_on < v_today
      for no key update skip locked;
      continue when not found;
      v_by := app.demo_pick_id(v_desk, app.demo_rand(p_tenant_id, 'settleby|' || v_job.id));
      v_d := (v_job.created_at at time zone v_tz)::date;
      if not (app.money_job_invoice_amount(p_tenant_id, v_job.id) > 0
              or exists (select 1 from public.invoice_rows r
                         where r.tenant_id = p_tenant_id and r.job_id = v_job.id and r.row_kind = 'no_invoice')) then
        insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                         request_key, created_at, created_by)
        values (p_tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), 'invoice', 'INV-' || v_job.job_number,
                -- Never less than what is already paid (an advance), so the bill is not overpaid.
                greatest((round((150 + app.demo_rand(p_tenant_id, 'amount|settle|' || v_job.id) * 2850) / 10) * 10)::numeric(14, 2),
                         coalesce((select -t.balance_due_amount from app.money_bill_totals(p_tenant_id, app.money_bill_id(v_job)) t), 0)),
                app.money_open_date(p_tenant_id, v_job.branch_id), app.demo_id(p_tenant_id, 'invkey|settle|' || v_job.id), p_now, v_by);
      end if;
      insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool,
                                            created_at, created_by)
      select p_tenant_id, v_job.id, f.id,
             case when f.field_type = 'dropdown' then f.options[1 + abs(hashtext(v_job.id::text || f.id::text)) % cardinality(f.options)]
                  when f.field_type in ('text', 'long_text') then 'Noted' end,
             case when f.field_type in ('number', 'money') then 1 end,
             case when f.field_type = 'date' then v_d end,
             case when f.field_type = 'toggle' then true end,
             p_now, v_by
      from public.workspace_custom_fields f
      where f.tenant_id = p_tenant_id and f.workspace_id = v_job.workspace_id and f.is_active and f.field_type <> 'photo'
        and (f.field_type <> 'dropdown' or cardinality(f.options) > 0)
      on conflict (tenant_id, job_id, field_id) do nothing;
      select t.balance_due_amount into v_bal from app.money_bill_totals(p_tenant_id, app.money_bill_id(v_job)) t;
      if v_bal > 0 then
        perform app.demo_payment(p_tenant_id, v_job.branch_id, v_job, 'final', coalesce(v_m_upi, v_m_cash), v_bal,
                                 v_by, null, true, app.money_open_date(p_tenant_id, v_job.branch_id), p_now, v_by,
                                 'final|settle|' || v_job.id);
      end if;
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_job.id;
      continue when app.auto_close_blocker(v_job) <> '';
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'completed';
      -- Finished late by the demo, not by a slow delivery: no lateness compensation (DL-2536).
      perform set_config('app.auto_close_run', 'on', true);
      update public.jobs set stage_id = v_stage.id, stage_changed_at = p_now, completed_at = p_now, completed_by = v_by
      where tenant_id = p_tenant_id and id = v_job.id;
      perform set_config('app.auto_close_run', 'off', true);
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_job.id, v_job.branch_id, 'moved', v_job.stage_id, v_stage.id, v_by, p_now);
      v_settled := v_settled + 1;
    exception when others then
      perform set_config('app.auto_close_run', 'off', true);
      get stacked diagnostics v_err = message_text;
      v_err := left('settle ' || v_job.job_number || ': ' || v_err, 300);
    end;
  end loop;

  -- -------------------------------------------------------------------------
  -- 3c. Orders, day by day: earlier days in their final state, today open.
  -- -------------------------------------------------------------------------
  for v_day in reverse v_box.days_back..0 loop
    v_d := v_today - v_day;
    continue when exists (select 1 from public.demo_refresh_days r where r.tenant_id = p_tenant_id and r.business_date = v_d);
    v_n := v_box.orders_per_day + (floor(app.demo_rand(p_tenant_id, 'daysize|' || v_d) * 5))::int;
    for v_slot in 1..v_n loop
      v_key := v_d::text || '|' || v_slot;
      v_id := app.demo_id(p_tenant_id, 'job|' || v_key);
      continue when exists (select 1 from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id);
      v_r := app.demo_rand(p_tenant_id, 'job|' || v_key);
      v_r2 := app.demo_rand(p_tenant_id, 'job2|' || v_key);
      -- Each order in its own step: one the database refuses is left out and the run goes on (DL-2540).
      v_counted := false;
      begin

      -- Which branch and workspace (only pairs the company offers).
      select bw.branch_id, w.id, w.workspace_type, w.job_number_prefix, w.is_pending_leads_on, w.is_advance_payment_default,
             w.is_field_payment_allowed
      into v_ws
      from public.branch_workspaces bw
      join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
      join public.branches b on b.tenant_id = bw.tenant_id and b.id = bw.branch_id and b.is_active
      where bw.tenant_id = p_tenant_id
      order by md5(v_key || bw.branch_id::text || w.id::text) limit 1;
      continue when v_ws.id is null;
      v_branch := v_ws.branch_id;
      v_cust := app.demo_pick_id(v_customers, app.demo_rand(p_tenant_id, 'cust|' || v_key));
      select a.id into v_addr from public.customer_addresses a
      where a.tenant_id = p_tenant_id and a.customer_id = v_cust and a.is_default and a.deleted_at is null limit 1;
      v_by := app.demo_pick_id(v_desk, v_r2);

      -- What happens to this order (the plan), by day and slot.
      if v_day > 0 then
        v_plan := case when v_slot <= 2 and v_ws.is_pending_leads_on then 'lead_expired'
                       when v_r < 0.07 then 'cancelled'
                       when v_r < 0.10 and v_day = 1 then 'open_unpaid'
                       else 'completed' end;
      else
        v_plan := case v_slot
                    when 1 then 'pending_lead' when 2 then 'pending_lead'
                    when 3 then 'new' when 4 then 'new' when 5 then 'ready' when 6 then 'ready'
                    when 7 then 'dispatched' when 8 then 'dispatched_paid' when 9 then 'in_progress'
                    when 10 then 'in_progress_paid' when 11 then 'on_hold' when 12 then 'completed_today'
                    when 13 then 'completed_today' when 14 then 'cancelled' when 15 then 'deferred'
                    when 16 then 'tomorrow' when 17 then 'ready_paid' else 'new' end;
        if v_plan in ('pending_lead') and not v_ws.is_pending_leads_on then
          v_plan := 'new';
        end if;
      end if;

      -- Times: earlier days spread over the working day; today from the run backwards.
      if v_day > 0 then
        v_at := ((v_d + time '08:30') at time zone v_tz) + make_interval(mins => v_slot * 25 + (v_r2 * 15)::int);
      else
        -- Today: every step of the order falls between 12:01 AM and the run, squeezed to fit (DL-2533).
        v_sc := least(1.0, greatest(extract(epoch from p_now - ((v_today + time '00:01') at time zone v_tz)) / 60.0, 1.0)
                           / (125.0 + 3.0 * v_n));
        v_at := p_now - make_interval(secs => (120 + (v_n - v_slot + 1) * 3) * 60 * v_sc);
      end if;

      insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                               order_source, requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                               stage_changed_at, first_entry_by, created_at, created_by)
      values (v_id, p_tenant_id, v_branch, v_ws.id, app.jobs_next_number(p_tenant_id, v_ws.id), v_cust, v_addr, true,
              (array['phone', 'phone', 'whatsapp', 'walk_in', 'phone', 'whatsapp'])[1 + (v_slot % 6)],
              case when v_plan = 'tomorrow' then v_d + 1 else v_d end,
              (array['Morning', 'Afternoon', 'Evening', null])[1 + (v_slot % 4)],
              app.demo_pick(coalesce(v_pack -> 'needs' -> v_ws.job_number_prefix, v_pack -> 'needs' -> v_ws.workspace_type),
                            app.demo_rand(p_tenant_id, 'needs|' || v_key), 'Order from the demo data'),
              v_plan in ('pending_lead', 'lead_expired'),
              case when v_plan in ('pending_lead', 'lead_expired') then null
                   else app.jobs_tag_stage(p_tenant_id, v_ws.id, 'new') end,
              v_at, v_by, v_at, v_by)
      returning * into v_job;
      v_jobs_made := v_jobs_made + 1;
      v_counted := true;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_id, v_branch, case when v_job.is_pending_lead then 'pending_entered' else 'entered' end,
              v_job.stage_id, v_by, v_at);

      -- Pending leads of an earlier day were not confirmed: cancelled automatically that night.
      if v_plan = 'lead_expired' then
        update public.jobs
        set is_pending_lead = false, stage_id = app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
            stage_changed_at = v_at + interval '18 hours', cancelled_at = v_at + interval '18 hours',
            cancel_reason = 'pending_not_confirmed'
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, to_stage_id, reason, created_at)
        values (p_tenant_id, v_id, v_branch, 'auto_cancelled', app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
                'pending_not_confirmed', v_at + interval '18 hours');
        continue;
      end if;
      -- The workspace's own extra fields, filled in the way staff fill them (photos are left out).
      insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool,
                                            created_at, created_by)
      select p_tenant_id, v_id, f.id,
             case when f.field_type = 'dropdown' then f.options[1 + abs(hashtext(v_key || f.id::text)) % cardinality(f.options)]
                  when f.field_type in ('text', 'long_text') then 'Noted' end,
             case when f.field_type in ('number', 'money') then 1 end,
             case when f.field_type = 'date' then v_d end,
             case when f.field_type = 'toggle' then true end,
             v_at + v_sc * interval '5 minutes', v_by
      from public.workspace_custom_fields f
      where f.tenant_id = p_tenant_id and f.workspace_id = v_ws.id and f.is_active and f.field_type <> 'photo'
        and not v_job.is_pending_lead and v_plan not in ('new', 'tomorrow')
        and (f.field_type <> 'dropdown' or cardinality(f.options) > 0);
      continue when v_plan in ('pending_lead', 'new', 'tomorrow');

      if v_plan = 'deferred' then
        update public.jobs set is_deferred = true, defer_reason = 'will_call_back', call_back_on = v_d + 2
        where tenant_id = p_tenant_id and id = v_id;
        continue;
      end if;

      if v_plan = 'cancelled' then
        update public.jobs
        set stage_id = app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'), stage_changed_at = v_at + v_sc * interval '40 minutes',
            cancelled_at = v_at + v_sc * interval '40 minutes', cancelled_by = v_by,
            cancel_reason = (array['customer_cancelled', 'not_reachable', 'duplicate', 'out_of_service_area', 'other'])[1 + (v_slot % 5)],
            cancel_reason_text = case when v_slot % 5 = 4 then 'Customer will order next week.' end
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
        values (p_tenant_id, v_id, v_branch, 'cancelled', v_job.stage_id, app.jobs_tag_stage(p_tenant_id, v_ws.id, 'cancelled'),
                (array['customer_cancelled', 'not_reachable', 'duplicate', 'out_of_service_area', 'other'])[1 + (v_slot % 5)],
                v_by, v_at + v_sc * interval '40 minutes');
        continue;
      end if;

      -- Who goes: own staff (bike), a driver with the company vehicle, or an outside driver.
      v_staff := null;
      if v_r2 < 0.15 and v_t_ext is not null and cardinality(coalesce(v_ext, '{}')) > 0 and v_ws.workspace_type = 'product_delivery' then
        update public.jobs set transport_option_id = v_t_ext, external_driver_id = app.demo_pick_id(v_ext, v_r)
        where tenant_id = p_tenant_id and id = v_id;
      elsif v_r2 < 0.35 and v_t_vehicle is not null and cardinality(v_drivers) > 0 and cardinality(coalesce(v_vehicles, '{}')) > 0
            and v_ws.workspace_type = 'product_delivery' then
        v_staff := app.demo_pick_id(v_drivers, v_r);
        update public.jobs set transport_option_id = v_t_vehicle, driver_staff_id = v_staff,
                               vehicle_id = app.demo_pick_id(v_vehicles, v_r)
        where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_at, created_by)
        values (p_tenant_id, v_id, v_staff, 'assigned', true, v_at + v_sc * interval '20 minutes', v_by);
      elsif cardinality(v_field) + cardinality(v_drivers) > 0 and v_t_own is not null then
        v_staff := app.demo_pick_id(v_field || v_drivers, v_r);
        update public.jobs set transport_option_id = v_t_own where tenant_id = p_tenant_id and id = v_id;
        insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_at, created_by)
        values (p_tenant_id, v_id, v_staff, 'assigned', true, v_at + v_sc * interval '20 minutes', v_by);
      end if;
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id;

      -- The bill: an invoice from the company's billing software, and what was paid.
      v_amount := (round((150 + app.demo_rand(p_tenant_id, 'amount|' || v_key) * 2850) / 10) * 10)::numeric(14, 2);
      v_bill_no := 'INV-' || to_char(v_d, 'YYMMDD') || '-' || lpad(v_slot::text, 3, '0');
      if v_plan in ('completed', 'completed_today', 'dispatched_paid', 'in_progress_paid', 'ready_paid', 'open_unpaid', 'dispatched',
                    'in_progress') then
        insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                         request_key, created_at, created_by)
        values (p_tenant_id, v_branch, v_id, app.money_bill_id(v_job), 'invoice', v_bill_no, v_amount, v_d,
                app.demo_id(p_tenant_id, 'invkey|' || v_key), v_at + v_sc * interval '10 minutes', app.demo_pick_id(v_cashier || v_desk, v_r));
      end if;

      -- Advance paid at the desk before the visit (and for workspaces paid in advance).
      if v_plan in ('dispatched_paid', 'in_progress_paid', 'ready_paid')
         or (v_plan = 'completed' and v_ws.is_advance_payment_default) then
        v_mode := case when v_r < 0.5 and v_m_upi.id is not null then v_m_upi else v_m_cash end;
        perform app.demo_payment(p_tenant_id, v_branch, v_job, 'advance', v_mode, v_amount, app.demo_pick_id(v_desk, v_r), null,
                                 true, v_d, v_at + v_sc * interval '12 minutes', app.demo_pick_id(v_desk, v_r), 'adv|' || v_key);
        insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance, created_at, created_by)
        select p_tenant_id, v_branch, v_id, true, v_at + v_sc * interval '11 minutes', v_by
        where not v_ws.is_advance_payment_default;
      end if;

      if v_plan in ('ready', 'ready_paid', 'on_hold') then
        select * into v_stage from public.workspace_stages s
        where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden
          and s.tag = case when v_plan = 'on_hold' then 'on_hold' else 'ready' end
        order by s.sort_order limit 1;
        if v_stage.id is null and v_plan = 'on_hold' then
          select * into v_stage from public.workspace_stages s
          where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'ready'
          order by s.sort_order limit 1;
        end if;
        if v_stage.id is not null then
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '30 minutes'
          where tenant_id = p_tenant_id and id = v_id;
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason_text, created_by, created_at)
          values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id,
                  case when v_stage.tag = 'on_hold' then 'Customer asked to wait.' end, v_by, v_at + v_sc * interval '30 minutes');
        end if;
        continue;
      end if;

      -- Dispatched (and, for later plans, started).
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'dispatched'
      order by s.sort_order limit 1;
      if v_stage.id is not null and (v_job.external_driver_id is not null or v_staff is not null) then
        if v_day = 0 then
          -- Today: a real stage change, so the run of driver pay and the board see a dispatch.
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '40 minutes',
                                 dispatched_at = v_at + v_sc * interval '40 minutes', dispatched_by = v_by
          where tenant_id = p_tenant_id and id = v_id;
        else
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '40 minutes',
                                 dispatched_at = v_at + v_sc * interval '40 minutes', dispatched_by = v_by
          where tenant_id = p_tenant_id and id = v_id;
        end if;
        insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
        values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, v_by, v_at + v_sc * interval '40 minutes');
        v_job.stage_id := v_stage.id;
      end if;
      if v_plan in ('in_progress', 'in_progress_paid', 'completed', 'completed_today', 'open_unpaid') and v_staff is not null then
        select * into v_stage from public.workspace_stages s
        where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and not s.is_hidden and s.tag = 'in_progress'
        order by s.sort_order limit 1;
        if v_stage.id is not null then
          update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '70 minutes',
                                 started_at = v_at + v_sc * interval '70 minutes'
          where tenant_id = p_tenant_id and id = v_id;
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
          values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, v_staff, v_at + v_sc * interval '70 minutes');
          v_job.stage_id := v_stage.id;
        end if;
      end if;
      continue when v_plan not in ('completed', 'completed_today');

      -- Final payment at the door or the desk, in the company's modes.
      select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = v_id;
      if not (v_plan = 'completed' and v_ws.is_advance_payment_default) then
        v_r := app.demo_rand(p_tenant_id, 'mode|' || v_key);
        v_mode := case when v_r < 0.10 and v_m_pl.id is not null then v_m_pl
                       when v_r < 0.40 and v_m_upi.id is not null then v_m_upi
                       when v_r < 0.50 and v_m_card.id is not null then v_m_card
                       else v_m_cash end;
        -- Pay Later only within the customer's limit (the database refuses more without a manager).
        if v_mode.base_key = 'pay_later' then
          select * into v_wallet from app.pay_later_wallet(p_tenant_id, v_cust, v_by);
          if v_job.is_number_pending or v_wallet.pay_later_balance_amount + v_amount > app.pay_later_limit(v_wallet) then
            v_mode := coalesce(v_m_upi, v_m_cash);
          end if;
        end if;
        -- At the desk when nobody went, for card and Pay Later, and where the workspace takes payment
        -- only at the desk (DL-1903).
        v_is_desk := v_staff is null and v_job.external_driver_id is null or v_mode.base_key in ('card', 'pay_later')
                     or not v_ws.is_field_payment_allowed;
        perform app.demo_payment(p_tenant_id, v_branch, v_job, 'final', v_mode, v_amount,
                                 case when v_is_desk then app.demo_pick_id(v_desk, v_r)
                                      when v_job.external_driver_id is null then v_staff end,
                                 case when not v_is_desk then v_job.external_driver_id end,
                                 v_is_desk, v_d, v_at + v_sc * interval '110 minutes',
                                 case when v_is_desk then app.demo_pick_id(v_desk, v_r) else coalesce(v_staff, v_by) end,
                                 'final|' || v_key);
      end if;
      -- Completed: earlier days written as they ended; today through the same change a person makes,
      -- so points, driver pay, incentives and the rest follow from the database's own rules.
      select * into v_stage from public.workspace_stages s
      where s.tenant_id = p_tenant_id and s.workspace_id = v_ws.id and s.tag = 'completed';
      update public.jobs set stage_id = v_stage.id, stage_changed_at = v_at + v_sc * interval '115 minutes',
                             completed_at = v_at + v_sc * interval '115 minutes', completed_by = coalesce(v_staff, v_by)
      where tenant_id = p_tenant_id and id = v_id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
      values (p_tenant_id, v_id, v_branch, 'moved', v_job.stage_id, v_stage.id, coalesce(v_staff, v_by), v_at + v_sc * interval '115 minutes');

      -- Ratings for about four in ten completed orders of earlier days.
      if v_day > 0 and app.demo_rand(p_tenant_id, 'rate|' || v_key) < 0.4 then
        v_link := app.demo_id(p_tenant_id, 'ratelink|' || v_key);
        insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at, used_at, created_at)
        values (v_link, p_tenant_id, v_id, v_branch, extensions.digest(extensions.gen_random_bytes(32), 'sha256'),
                v_at + interval '7 days', v_at + interval '5 hours', v_at + interval '2 hours');
        v_r := app.demo_rand(p_tenant_id, 'stars|' || v_key);
        insert into public.ratings (id, tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars,
                                    service_stars, comment, created_at)
        values (app.demo_id(p_tenant_id, 'rating|' || v_key), p_tenant_id, v_id, v_branch, v_link, v_ws.workspace_type,
                case when v_ws.workspace_type = 'product_delivery' then (case when v_r < 0.1 then 2 when v_r < 0.3 then 4 else 5 end) end,
                case when v_ws.workspace_type = 'product_delivery' then (case when v_r < 0.15 then 3 else 5 end) end,
                case when v_ws.workspace_type = 'service' then (case when v_r < 0.1 then 2 when v_r < 0.3 then 4 else 5 end) end,
                case when v_r < 0.1 then app.demo_pick(v_pack -> 'low_rating_comments', v_r * 10, 'Came later than promised.')
                     when v_r > 0.8 then app.demo_pick(v_pack -> 'high_rating_comments', v_r, 'Very polite and quick.') end,
                v_at + interval '5 hours');
      end if;

      exception when others then
        get stacked diagnostics v_err = message_text;
        v_err := left(v_key || ': ' || v_err, 300);
        v_jobs_made := v_jobs_made - case when v_counted then 1 else 0 end;
      end;
    end loop;

    insert into public.demo_refresh_days (tenant_id, business_date, counts)
    values (p_tenant_id, v_d, jsonb_build_object('orders', v_n));
    v_days_made := v_days_made + 1;
  end loop;

  -- -------------------------------------------------------------------------
  -- 3d. Cash handovers of every earlier day, each run (DL-2539): each field person hands their cash
  -- to the desk in the evening. Yesterday's cash of one person is left in hand on purpose (cash
  -- overdue); the next run hands it over.
  -- -------------------------------------------------------------------------
  v_sc := 1;
  for v_day in reverse v_box.days_back..1 loop
    v_d := v_today - v_day;
    if v_day > 0 then
      for v_handover in
        select p.branch_id, p.collected_by_staff_id as staff_id, sum(p.amount) as amount
        from public.payments p
        where p.tenant_id = p_tenant_id and p.business_date = v_d and p.is_cash_like and not p.is_desk_collection
          and p.collected_by_staff_id is not null and p.kind in ('advance', 'final')
          and p.id in (select app.demo_id(p_tenant_id, 'pay|final|' || v_d || '|' || g) from generate_series(1, 80) g)
        group by p.branch_id, p.collected_by_staff_id
        order by p.collected_by_staff_id
      loop
        continue when v_day = 1 and v_handover.staff_id = v_field[1];
        v_staff := app.demo_pick_id(v_cashier, app.demo_rand(p_tenant_id, 'cashier|' || v_d));
        continue when v_staff = v_handover.staff_id;
        v_attempt := app.demo_id(p_tenant_id, 'attempt|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id);
        continue when exists (select 1 from public.cash_handover_attempts a where a.tenant_id = p_tenant_id and a.id = v_attempt);
        -- A waiting attempt past its time is marked expired, as the handover door does when a new one starts.
        update public.cash_handover_attempts set status = 'expired', ended_at = p_now
        where tenant_id = p_tenant_id and from_staff_id = v_handover.staff_id and status = 'waiting' and expires_at <= p_now;
        -- A person with a handover still waiting for its code keeps that one (one at a time).
        continue when exists (select 1 from public.cash_handover_attempts a where a.tenant_id = p_tenant_id
                              and a.from_staff_id = v_handover.staff_id and a.status = 'waiting');
        -- That evening, or now (dated the branch's open day) when the desk has already closed that day.
        v_at := (v_d + time '19:30') at time zone v_tz;
        v_hodate := v_d;
        if exists (select 1 from public.day_closes dc where dc.tenant_id = p_tenant_id and dc.branch_id = v_handover.branch_id
                   and dc.business_date = v_d) then
          v_at := p_now;
          v_hodate := app.money_open_date(p_tenant_id, v_handover.branch_id);
        end if;
        -- Never more than the person held that evening (even when the row is dated later): the cash they
        -- collected up to then less every
        -- handover they have made (at the desk or by an earlier run), so cash is never handed over twice.
        perform app.money_lock_holder(v_handover.staff_id);
        perform app.money_lock_branch(v_handover.branch_id);
        v_amount := least(v_handover.amount,
          coalesce((select sum(p.signed_amount) from public.payments p
                    where p.tenant_id = p_tenant_id and p.collected_by_staff_id = v_handover.staff_id and p.is_cash_like
                      and not p.is_desk_collection and p.created_at <= (v_d + time '19:30') at time zone v_tz), 0)
          - coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                      where h.tenant_id = p_tenant_id and h.from_staff_id = v_handover.staff_id), 0));
        continue when coalesce(v_amount, 0) <= 0;
        v_ho := app.demo_id(p_tenant_id, 'handover|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id);
        insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                                   counted_amount, status, expires_at, request_key, created_at, created_by)
        values (v_attempt, p_tenant_id, v_handover.branch_id, v_handover.staff_id, v_staff, v_amount, v_amount,
                'waiting', v_at + interval '10 minutes', app.demo_id(p_tenant_id, 'attemptkey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id),
                v_at, v_handover.staff_id);
        insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount,
                                           expected_amount, attempt_id, business_date, request_key, created_at, created_by)
        values (v_ho, p_tenant_id, v_handover.branch_id, 'staff', v_handover.staff_id, v_staff, v_amount,
                v_amount, v_attempt, v_hodate, app.demo_id(p_tenant_id, 'hokey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.staff_id),
                v_at + interval '2 minutes', v_staff);
        update public.cash_handover_attempts set status = 'confirmed', ended_at = v_at + interval '2 minutes', handover_id = v_ho
        where tenant_id = p_tenant_id and id = v_attempt;
      end loop;
      -- Outside drivers hand their cash to the desk too, by the same rules.
      for v_handover in
        select p.branch_id, p.collected_by_external_driver_id as driver_id, sum(p.amount) as amount
        from public.payments p
        where p.tenant_id = p_tenant_id and p.business_date = v_d and p.is_cash_like
          and p.collected_by_external_driver_id is not null
          and p.id in (select app.demo_id(p_tenant_id, 'pay|final|' || v_d || '|' || g) from generate_series(1, 80) g)
        group by p.branch_id, p.collected_by_external_driver_id
      loop
        v_ho := app.demo_id(p_tenant_id, 'exthandover|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.driver_id);
        continue when exists (select 1 from public.cash_handovers h where h.tenant_id = p_tenant_id and h.id = v_ho);
        v_staff := app.demo_pick_id(v_cashier, app.demo_rand(p_tenant_id, 'cashier|' || v_d));
        v_at := (v_d + time '20:00') at time zone v_tz;
        v_hodate := v_d;
        if exists (select 1 from public.day_closes dc where dc.tenant_id = p_tenant_id and dc.branch_id = v_handover.branch_id
                   and dc.business_date = v_d) then
          v_at := p_now;
          v_hodate := app.money_open_date(p_tenant_id, v_handover.branch_id);
        end if;
        perform app.money_lock_holder(v_handover.driver_id);
        perform app.money_lock_branch(v_handover.branch_id);
        v_amount := least(v_handover.amount,
          coalesce((select sum(p.signed_amount) from public.payments p
                    where p.tenant_id = p_tenant_id and p.collected_by_external_driver_id = v_handover.driver_id
                      and p.is_cash_like and p.created_at <= (v_d + time '20:00') at time zone v_tz), 0)
          - coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                      where h.tenant_id = p_tenant_id and h.from_external_driver_id = v_handover.driver_id), 0));
        continue when coalesce(v_amount, 0) <= 0;
        insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount,
                                           expected_amount, business_date, request_key, created_at, created_by)
        values (v_ho, p_tenant_id, v_handover.branch_id, 'external_driver', v_handover.driver_id, v_staff, v_amount, v_amount, v_hodate,
                app.demo_id(p_tenant_id, 'exthokey|' || v_d || '|' || v_handover.branch_id || '|' || v_handover.driver_id),
                v_at, v_staff)
        on conflict do nothing;
      end loop;
    end if;
  end loop;

  -- Bell notices the stage changes of finished orders raised in this run are shown as read:
  -- nobody needs to act on an order that was delivered days ago.
  update public.notifications n set read_at = p_now
  where n.tenant_id = p_tenant_id and n.read_at is null and n.created_at = now() and n.record_type = 'jobs'
    and n.record_id in (select j.id from public.jobs j where j.tenant_id = p_tenant_id
                        and (j.completed_at is not null or j.cancelled_at is not null));

  -- -------------------------------------------------------------------------
  -- 3f. After the orders (once): Pay Later settlements, complaints, a redo visit, referrals.
  -- -------------------------------------------------------------------------
  -- Two customers settle what they owe on Pay Later, at the desk.
  for v_handover in
    select w.customer_id, w.pay_later_balance_amount as amount, row_number() over (order by w.customer_id) as n
    from public.wallets w
    where w.tenant_id = p_tenant_id and w.pay_later_balance_amount > 0 and w.customer_id = any (v_customers)
      and not exists (select 1 from public.payments p where p.tenant_id = p_tenant_id
                      and p.id = app.demo_id(p_tenant_id, 'pay|settle|' || w.customer_id))
    order by w.customer_id limit 2
  loop
    continue when v_handover.n > 2 or v_m_upi.id is null;
    v_job := app.pay_later_anchor_job(p_tenant_id, v_handover.customer_id);
    continue when v_job.id is null;
    perform app.demo_payment(p_tenant_id, v_job.branch_id, v_job, 'pay_later_settlement', v_m_upi,
                             v_handover.amount, app.demo_pick_id(v_desk, 0.3), null, true, v_today,
                             p_now - interval '1 hour', app.demo_pick_id(v_desk, 0.3), 'settle|' || v_handover.customer_id,
                             v_handover.customer_id);
  end loop;

  -- Complaints in each status, on completed orders of earlier days.
  if coalesce(cardinality(v_cats), 0) > 0
     and not exists (select 1 from public.complaints c where c.tenant_id = p_tenant_id and c.id = app.demo_id(p_tenant_id, 'complaint|1')) then
    v_i := 0;
    for v_job in
      select j.* from public.jobs j
      where j.tenant_id = p_tenant_id and j.completed_at is not null and j.created_at < p_now - interval '1 day'
        and j.id in (select app.demo_id(p_tenant_id, 'job|' || (v_today - g)::text || '|' || s) from generate_series(1, 6) g, generate_series(1, 30) s)
      order by j.completed_at desc limit 5
    loop
      v_i := v_i + 1;
      v_cmp := app.demo_id(p_tenant_id, 'complaint|' || v_i);
      v_plan := (array['open', 'in_progress', 'resolved', 'closed', 'reopened'])[v_i];
      v_staff := app.demo_pick_id(v_manager, app.demo_rand(p_tenant_id, 'cmp|' || v_i));
      insert into public.complaints (id, tenant_id, branch_id, complaint_number, customer_id, job_id, category_id, priority,
                                     description, assigned_staff_id, status, resolution_note, resolved_at, closed_at,
                                     created_at, created_by)
      values (v_cmp, p_tenant_id, v_job.branch_id, app.complaints_next_number(p_tenant_id), v_job.customer_id, v_job.id,
              app.demo_pick_id(v_cats, app.demo_rand(p_tenant_id, 'cmpcat|' || v_i)),
              (array['normal', 'high', 'normal', 'low', 'high'])[v_i],
              app.demo_pick(v_pack -> 'complaints', app.demo_rand(p_tenant_id, 'cmptext|' || v_i), 'The visit was later than promised.'),
              v_staff, v_plan,
              case when v_plan in ('resolved', 'closed') then 'Called the customer and sorted it out.' end,
              case when v_plan in ('resolved', 'closed') then v_job.completed_at + interval '1 day' end,
              case when v_plan = 'closed' then v_job.completed_at + interval '2 days' end,
              v_job.completed_at + interval '3 hours', app.demo_pick_id(v_desk, 0.2));
      insert into public.complaint_updates (tenant_id, complaint_id, update_kind, from_status, to_status, note, request_key, created_at, created_by)
      select p_tenant_id, v_cmp, 'note', null, null, 'Spoke to the customer.', app.demo_id(p_tenant_id, 'cmpu1|' || v_i),
             v_job.completed_at + interval '4 hours', v_staff
      union all
      select p_tenant_id, v_cmp, 'status', 'open', v_plan, null, app.demo_id(p_tenant_id, 'cmpu2|' || v_i),
             v_job.completed_at + interval '1 day', v_staff
      where v_plan <> 'open';
      -- One complaint gets a free repeat visit (redo), still open.
      if v_i = 2 then
        insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                                 order_source, requested_on, needs_text, is_pending_lead, stage_id, stage_changed_at,
                                 first_entry_by, created_at, created_by, redo_of_job_id, redo_reason)
        values (app.demo_id(p_tenant_id, 'redo|' || v_i), p_tenant_id, v_job.branch_id, v_job.workspace_id,
                app.jobs_next_number(p_tenant_id, v_job.workspace_id), v_job.customer_id, v_job.address_id, true, 'redo',
                v_today, v_job.needs_text, false, app.jobs_tag_stage(p_tenant_id, v_job.workspace_id, 'new'),
                p_now - interval '20 minutes', v_staff, p_now - interval '20 minutes', v_staff, v_job.id,
                'Repeat visit for complaint')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  -- Referrals (when the company has Loyalty and referrals on): one waiting, one rewarded.
  if v_loy_on and coalesce(v_loyalty.is_referrals_on, false)
     and not exists (select 1 from public.referrals r where r.tenant_id = p_tenant_id and r.id = app.demo_id(p_tenant_id, 'referral|1')) then
    insert into public.referrals (id, tenant_id, branch_id, new_customer_id, referrer_customer_id, first_job_id, status, created_at)
    select app.demo_id(p_tenant_id, 'referral|1'), p_tenant_id, j.branch_id, j.customer_id, v_customers[1], j.id, 'waiting', j.created_at
    from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
      and j.customer_id <> v_customers[1]
      and j.id in (select app.demo_id(p_tenant_id, 'job|' || v_today::text || '|' || s) from generate_series(1, 30) s)
      and not exists (select 1 from public.referrals r where r.tenant_id = p_tenant_id and r.new_customer_id = j.customer_id)
    order by j.created_at limit 1
    on conflict do nothing;
  end if;

  -- Every deferred money rule is checked now, so a broken run fails here, as a whole, and not at the
  -- end of someone else's step (DL-2540).
  -- Every deferrable constraint in the schema is initially deferred (checked by 99_auto_close_demo),
  -- so "all deferred" puts them back as they were.
  set constraints all immediate;
  set constraints all deferred;
  update public.demo_sandboxes set last_run_at = p_now, last_error = v_err where tenant_id = p_tenant_id;
  v_count := jsonb_build_object('days', v_days_made, 'orders', v_jobs_made, 'settled', v_settled, 'today', v_today,
                                'error', v_err);
  return v_count;
end;
$$;

comment on function app.demo_refresh(uuid, timestamptz) is
  'Fills a demo sandbox company with demo records, day by day (DL-2530). Only for companies on public.demo_sandboxes; safe to repeat.';

-- ---------------------------------------------------------------------------
-- 4. The scheduled run: every 15 minutes, each sandbox company once its day has begun (00:05).
-- ---------------------------------------------------------------------------

create or replace function app.run_demo_refresh(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t     record;
  v_count integer := 0;
begin
  for v_t in
    select b.tenant_id, ts.time_zone from public.demo_sandboxes b
    join public.tenant_settings ts on ts.tenant_id = b.tenant_id
    where b.is_on and app.tenant_status(b.tenant_id) = 'active'
      and (p_now at time zone ts.time_zone)::time >= time '00:05'
      and not exists (select 1 from public.demo_refresh_days r
                      where r.tenant_id = b.tenant_id and r.business_date = (p_now at time zone ts.time_zone)::date)
  loop
    begin
      perform app.demo_refresh(v_t.tenant_id, p_now);
      v_count := v_count + 1;
    exception when others then
      -- One company's failure never stops another's; the next run tries again.
      raise warning 'Demo refresh failed for %: %', v_t.tenant_id, sqlerrm;
      update public.demo_sandboxes set last_run_at = p_now, last_error = left(sqlerrm, 300) where tenant_id = v_t.tenant_id;
    end;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_demo_refresh(timestamptz) is
  'Daily demo data for sandbox companies (DL-2533). Run every 15 minutes by pg_cron; loads each company''s day once after 00:05 company time.';

revoke execute on function app.demo_id(uuid, text), app.demo_rand(uuid, text), app.demo_pick(jsonb, double precision, text),
  app.demo_pick_id(uuid[], double precision),
  app.demo_payment(uuid, uuid, public.jobs, text, public.payment_modes, numeric, uuid, uuid, boolean, date, timestamptz, uuid, text, uuid),
  app.demo_refresh(uuid, timestamptz), app.run_demo_refresh(timestamptz)
from public, anon, authenticated;
grant execute on function app.demo_refresh(uuid, timestamptz), app.run_demo_refresh(timestamptz) to service_role;

-- At 5, 20, 35 and 50 minutes past each hour: the first run of a day is at 12:05 AM.
select cron.schedule('homedesk-demo-refresh', '5-59/15 * * * *', $$select app.run_demo_refresh()$$);

-- Support reads what the Super admin reads (Phase 4 rule: every new Super admin read rule gets its twin).
select app.p4_mirror_support_reads();
