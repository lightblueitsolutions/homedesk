-- P3 step 5, membership packages and prepaid balance 2/3: the actions. Tier C (money without a job,
-- a balance customers spend). Phase 3 document section 6; cards TC-P3M2-12 to TC-P3M2-16; decisions
-- DL-987 to DL-989, DL-991 to DL-999.
--
-- Same design as the money, points and voucher actions: security definer functions called only
-- through a server-only door (memberships_action) with the person's live session and verified
-- visitor address.
--   save_package : makes or changes a package ("Manage loyalty settings")
--   sell         : sells a package to a customer, paid now in one or more modes ("Sell membership")
--   use_visit    : uses one visit on a completed job ("Record payments" on the job)
--   return_visit : gives that visit back (the same people)
--   extend       : moves a live package's end date later, with a reason (Owner only)
--   share_wallet : makes a 7-day link to the customer's read-only wallet page

-- ---------------------------------------------------------------------------
-- Packages
-- ---------------------------------------------------------------------------

create or replace function app.membership_save_package(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid := nullif(p_args ->> 'id', '')::uuid;
  v_old    public.membership_packages;
  v_name   text := app.money_text(p_args ->> 'name', 120);
  v_kind   text := coalesce(p_args ->> 'kind', 'visit_bundle');
  v_ws     uuid[] := app.voucher_uuids(p_args -> 'visit_workspace_ids');
  v_visits integer;
  v_pre    numeric := app.voucher_money_or_null(p_args ->> 'prepaid_amount');
  v_price  numeric;
  v_days   integer;
  v_active boolean := coalesce((p_args ->> 'is_active')::boolean, true);
  v_out    public.membership_packages;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change membership packages.', '42501');
  end if;
  if v_name is null then
    perform app.jobs_fail('name_required', 'Give the package a name.');
  end if;
  if v_kind not in ('visit_bundle', 'prepaid_balance', 'both') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_kind in ('visit_bundle', 'both') then
    if coalesce(p_args ->> 'visits', '') !~ '^[0-9]{1,4}$' or (p_args ->> 'visits')::integer not between 1 and 1000 then
      perform app.jobs_fail('membership_visits_invalid', 'Give the number of visits, 1 to 1,000.');
    end if;
    v_visits := (p_args ->> 'visits')::integer;
    if cardinality(v_ws) = 0 then
      perform app.jobs_fail('membership_workspaces_required', 'Switch on at least one workspace for the visits.');
    end if;
    if exists (select 1 from unnest(v_ws) w
               where not exists (select 1 from public.workspaces x where x.tenant_id = v_caller.tenant_id and x.id = w)) then
      perform app.jobs_fail('value_invalid', 'A workspace is not valid.', '22023');
    end if;
  else
    v_ws := '{}';
  end if;
  if v_kind in ('prepaid_balance', 'both') then
    if v_pre is null then
      perform app.jobs_fail('membership_prepaid_invalid', 'Give the prepaid amount.');
    end if;
  else
    v_pre := null;
  end if;
  v_price := app.money_amount_or_zero(btrim(coalesce(p_args ->> 'price', '')));
  if coalesce(p_args ->> 'valid_days', '') !~ '^[0-9]{1,4}$' or (p_args ->> 'valid_days')::integer not between 1 and 3650 then
    perform app.jobs_fail('membership_days_invalid', 'Give the days it is valid for, 1 to 3,650.');
  end if;
  v_days := (p_args ->> 'valid_days')::integer;

  if v_id is null then
    insert into public.membership_packages (tenant_id, name, kind, visit_workspace_ids, visits, prepaid_amount, price_amount,
                                            valid_days, is_active, created_by)
    values (v_caller.tenant_id, v_name, v_kind, v_ws, v_visits, v_pre, v_price, v_days, v_active, v_caller.staff_id)
    returning * into v_out;
  else
    select * into v_old from public.membership_packages p where p.tenant_id = v_caller.tenant_id and p.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Package not found.', 'P0002');
    end if;
    -- A sold package's terms are copied onto each sale, so changing the package never changes a sale.
    update public.membership_packages
    set name = v_name, kind = v_kind, visit_workspace_ids = v_ws, visits = v_visits, prepaid_amount = v_pre,
        price_amount = v_price, valid_days = v_days, is_active = v_active, updated_at = now()
    where id = v_old.id
    returning * into v_out;
  end if;

  -- The Prepaid Balance mode comes on with the company's first prepaid package (DL-987).
  if v_pre is not null and v_active
     and not exists (select 1 from public.membership_packages p where p.tenant_id = v_caller.tenant_id
                     and p.prepaid_amount is not null and p.id <> v_out.id) then
    update public.payment_modes set is_active = true
    where tenant_id = v_caller.tenant_id and base_key = 'prepaid_balance' and not is_active and first_used_at is null;
  end if;
  return jsonb_build_object('id', v_out.id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Selling a package (section 6.2): a job-free sale, paid now
-- ---------------------------------------------------------------------------

create or replace function app.membership_sell(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_prev   public.customer_memberships;
  v_cust   public.customers;
  v_pkg    public.membership_packages;
  v_branch uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_day    date;
  v_m      public.customer_memberships;
  v_line   jsonb;
  v_mode   public.payment_modes;
  v_amount numeric;
  v_total  numeric := 0;
  v_i      integer := 0;
  v_wallet public.wallets;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.sell_membership'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot sell memberships.', '42501');
  end if;
  -- One sale per request key, even when the same request arrives twice at once.
  perform pg_advisory_xact_lock(hashtextextended('membership-sale:' || v_caller.tenant_id::text || ':' || v_key::text, 0));
  select * into v_prev from public.customer_memberships m where m.tenant_id = v_caller.tenant_id and m.request_key = v_key;
  if v_prev.id is not null then
    if v_prev.created_by is distinct from v_caller.staff_id then
      perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
    end if;
    return jsonb_build_object('id', v_prev.id, 'repeated', true);
  end if;

  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid;
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if v_cust.status <> 'active' then
    perform app.jobs_fail('customer_not_active', 'This customer record is not active.');
  end if;
  select * into v_pkg from public.membership_packages p
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'package_id', '')::uuid for share;
  if v_pkg.id is null then
    perform app.jobs_fail('not_found', 'Package not found.', 'P0002');
  end if;
  if not v_pkg.is_active then
    perform app.jobs_fail('membership_package_off', 'This package is switched off.');
  end if;
  if v_branch is null or not app.can_see_branch(v_branch) then
    perform app.jobs_fail('branch_invalid', 'Choose your branch.');
  end if;

  v_day := app.tenant_today(v_caller.tenant_id);
  perform set_config('app.membership_writer', 'on', true);
  insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits,
                                           prepaid_amount, price_amount, starts_on, ends_on, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_cust.id, v_pkg.id, v_pkg.visit_workspace_ids, v_pkg.visits, v_pkg.prepaid_amount,
          v_pkg.price_amount, v_day, v_day + v_pkg.valid_days - 1, v_key, v_caller.staff_id)
  returning * into v_m;

  -- The payment lines: taken at the desk by the seller, in modes that are money now.
  if jsonb_typeof(p_args -> 'lines') is distinct from 'array' then
    perform app.jobs_fail('value_invalid', 'Give the payment lines.', '22023');
  end if;
  perform app.money_lock_branch(v_branch);
  for v_line in select x from jsonb_array_elements(p_args -> 'lines') x loop
    v_i := v_i + 1;
    v_amount := app.money_amount(v_line ->> 'amount');
    select * into v_mode from public.payment_modes m
    where m.tenant_id = v_caller.tenant_id and m.id = nullif(v_line ->> 'payment_mode_id', '')::uuid;
    if v_mode.id is null then
      perform app.jobs_fail('mode_invalid', 'Choose a payment mode.');
    end if;
    if v_mode.is_locked or not v_mode.is_active then
      perform app.jobs_fail('mode_inactive', 'This payment mode is switched off.');
    end if;
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                 reference, collected_by_staff_id, is_desk_collection, customer_membership_id,
                                 business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, null, null, 'membership_sale', v_mode.id, v_mode.is_cash_like, v_amount,
            app.money_text(v_line ->> 'reference', 80), v_caller.staff_id, true, v_m.id,
            app.money_open_date(v_caller.tenant_id, v_branch), md5(v_key::text || ':line:' || v_i)::uuid, v_caller.staff_id);
    v_total := v_total + v_amount;
  end loop;
  perform set_config('app.membership_writer', '', true);
  if v_total <> v_pkg.price_amount then
    perform app.jobs_fail('membership_lines_total', 'The payment lines must add up to the package price.');
  end if;

  if v_pkg.prepaid_amount is not null then
    v_wallet := app.pay_later_wallet(v_caller.tenant_id, v_cust.id, v_caller.staff_id);
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount,
                                       customer_membership_id, business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, v_wallet.id, v_cust.id, 'prepaid', 'prepaid_credit', v_pkg.prepaid_amount, v_m.id,
            app.money_open_date(v_caller.tenant_id, v_branch), md5(v_key::text || ':credit')::uuid, v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_m.id, 'ends_on', v_m.ends_on);
end;
$$;

-- ---------------------------------------------------------------------------
-- Visits (section 6.2): "Use membership visit" on a completed job
-- ---------------------------------------------------------------------------

create or replace function app.membership_visit(p_args jsonb, p_kind text) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_job    public.jobs;
  v_mid    uuid := nullif(p_args ->> 'membership_id', '')::uuid;
  v_m      public.customer_memberships;
  v_prev   public.membership_entries;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot change this job''s payment.', '42501');
  end if;
  -- One change per job at a time; the repeat check after the lock (as for points, DL-1030).
  perform pg_advisory_xact_lock(hashtextextended('membership-visit:' || v_job.id::text, 0));
  select * into v_prev from public.membership_entries e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key;
  if v_prev.id is not null then
    return jsonb_build_object('id', v_prev.id, 'repeated', true);
  end if;

  if p_kind = 'visit_returned' then
    v_mid := app.membership_visit_on_job(v_caller.tenant_id, v_job.id);
    if v_mid is null then
      perform app.jobs_fail('visit_not_used', 'No membership visit is used on this job.');
    end if;
  elsif v_mid is null then
    -- The covered package ending first that still has a visit.
    select cm.id into v_mid from public.customer_memberships cm
    where cm.tenant_id = v_caller.tenant_id
      and cm.customer_id = any (app.customer_family_ids(v_caller.tenant_id, v_job.customer_id))
      and v_job.workspace_id = any (cm.visit_workspace_ids) and app.membership_is_live(cm)
      and app.membership_visits_left(cm.tenant_id, cm.id) > 0
    order by cm.ends_on, cm.created_at, cm.id limit 1;
    if v_mid is null then
      perform app.jobs_fail('visit_not_covered', 'No membership of this customer covers this job.');
    end if;
  end if;
  select * into v_m from public.customer_memberships cm where cm.tenant_id = v_caller.tenant_id and cm.id = v_mid;
  if v_m.id is null then
    perform app.jobs_fail('not_found', 'Membership not found.', 'P0002');
  end if;
  perform set_config('app.membership_writer', 'on', true);
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, job_id, reason,
                                         request_key, created_by)
  values (v_caller.tenant_id, v_job.branch_id, v_m.id, p_kind, 1, v_job.id, app.money_text(p_args ->> 'reason', 300), v_key,
          v_caller.staff_id)
  returning * into v_prev;
  perform set_config('app.membership_writer', '', true);
  return jsonb_build_object('id', v_prev.id, 'membership_id', v_m.id,
                            'visits_left', app.membership_visits_left(v_caller.tenant_id, v_m.id));
end;
$$;

-- ---------------------------------------------------------------------------
-- Extension (section 6.2, assumption: the Owner extends, with a reason, logged)
-- ---------------------------------------------------------------------------

create or replace function app.membership_extend(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_m      public.customer_memberships;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_to     date := (p_args ->> 'new_ends_on')::date;
  v_prev   public.membership_entries;
begin
  select * into v_caller from app.jobs_caller();
  if not app.is_owner() then
    perform app.jobs_fail('not_allowed', 'Only the Owner extends a membership.', '42501');
  end if;
  select * into v_m from public.customer_memberships cm
  where cm.tenant_id = v_caller.tenant_id and cm.id = nullif(p_args ->> 'membership_id', '')::uuid for update;
  if v_m.id is null then
    perform app.jobs_fail('not_found', 'Membership not found.', 'P0002');
  end if;
  select * into v_prev from public.membership_entries e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key;
  if v_prev.id is not null then
    return jsonb_build_object('id', v_prev.id, 'repeated', true);
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  if v_to is null or v_to <= v_m.ends_on or v_to > v_m.starts_on + 3650 then
    perform app.jobs_fail('extend_date_invalid', 'Choose a later end date, within 10 years of the start.');
  end if;
  perform set_config('app.membership_writer', 'on', true);
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, new_ends_on, reason, request_key,
                                         created_by)
  values (v_caller.tenant_id, v_m.branch_id, v_m.id, 'extended', v_to, v_reason, v_key, v_caller.staff_id)
  returning * into v_prev;
  perform set_config('app.membership_writer', '', true);
  return jsonb_build_object('id', v_prev.id, 'ends_on', v_to);
end;
$$;

-- ---------------------------------------------------------------------------
-- Share wallet (section 6.3): a read-only page for 7 days
-- ---------------------------------------------------------------------------

-- Returns the code once; only its fingerprint is kept. The server builds the link and the WhatsApp
-- message from it.
create or replace function app.membership_share_wallet(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_cust   public.customers;
  v_token  text;
  v_until  timestamptz := now() + interval '7 days';
begin
  select * into v_caller from app.jobs_caller();
  -- An AI assistant's session never makes a share link (defence in depth, as for vouchers DL-1721).
  if not app.can_read_loyalty() or app.session_is_ai_connector() then
    perform app.jobs_fail('not_allowed', 'You cannot share a customer''s wallet.', '42501');
  end if;
  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid and c.status = 'active';
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if exists (select 1 from public.wallet_share_links l where l.tenant_id = v_caller.tenant_id and l.request_key = v_key) then
    perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
  end if;
  v_token := app.auth_new_token();
  insert into public.wallet_share_links (tenant_id, customer_id, token_hash, expires_at, request_key, created_by)
  values (v_caller.tenant_id, v_cust.id, app.auth_hash_token(v_token), v_until, v_key, v_caller.staff_id);
  return jsonb_build_object('token', v_token, 'expires_at', v_until, 'mobile', v_cust.mobile,
                            'phone_code', (select ts.phone_country_code from public.tenant_settings ts
                                           where ts.tenant_id = v_caller.tenant_id),
                            'company', (select coalesce(t.display_name, t.legal_name) from public.tenants t
                                        where t.id = v_caller.tenant_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- The server-only door
-- ---------------------------------------------------------------------------

create or replace function public.memberships_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_package' then v_out := app.membership_save_package(v);
    when 'sell' then v_out := app.membership_sell(v);
    when 'use_visit' then v_out := app.membership_visit(v, 'visit_used');
    when 'return_visit' then v_out := app.membership_visit(v, 'visit_returned');
    when 'extend' then v_out := app.membership_extend(v);
    when 'share_wallet' then v_out := app.membership_share_wallet(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown membership action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.memberships_action(uuid, inet, text, jsonb) is
  'Server only: membership package, sale, visit, extension and wallet-share actions as the caller''s live session.';

revoke execute on function
  app.membership_save_package(jsonb), app.membership_sell(jsonb), app.membership_visit(jsonb, text),
  app.membership_extend(jsonb), app.membership_share_wallet(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.memberships_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.memberships_action(uuid, inet, text, jsonb) to service_role;
