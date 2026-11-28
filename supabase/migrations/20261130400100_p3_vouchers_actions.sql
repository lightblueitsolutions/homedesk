-- P3 step 4, vouchers, coupons, flash sales and VIP 2/3: the actions. Tier C (discounts, budgets).
-- Phase 3 document section 5; cards TC-P3M2-07 to TC-P3M2-11; decisions DL-941 to DL-945, DL-978 to DL-986.
--
-- Same design as the money and points actions: security definer functions called only through a
-- server-only door (vouchers_action) with the person's live session and verified visitor address.
--   save          : makes or changes a voucher ("Create and change vouchers")
--   switch        : switches a voucher on or off
--   make_coupons  : makes N single-use codes for a coupon voucher
--   apply         : applies a voucher to a job (who can apply, when, where, for whom, limits, budget)
--   remove        : takes a voucher off an open job (use and budget come back)
--   set_vip       : switches a customer's VIP on or off ("Set VIP")
--   vip_settings  : the auto-VIP amount ("Manage loyalty settings")

-- ---------------------------------------------------------------------------
-- Making and changing vouchers
-- ---------------------------------------------------------------------------

create or replace function app.voucher_money_or_null(p text) returns numeric
language sql immutable
set search_path = ''
as $$ select case when nullif(btrim(coalesce(p, '')), '') is null then null else app.money_amount(p) end $$;

create or replace function app.voucher_int_or_null(p text) returns integer
language plpgsql immutable
set search_path = ''
as $$
begin
  if nullif(btrim(coalesce(p, '')), '') is null then
    return null;
  end if;
  if btrim(p) !~ '^[0-9]{1,7}$' or btrim(p)::integer < 1 then
    raise exception 'A number is not valid.' using errcode = '22023', hint = 'limit_invalid';
  end if;
  return btrim(p)::integer;
end;
$$;

create or replace function app.voucher_uuids(p jsonb) returns uuid[]
language sql immutable
set search_path = ''
as $$ select coalesce(array(select jsonb_array_elements_text(coalesce(p, '[]'::jsonb))::uuid), '{}'::uuid[]) $$;

create or replace function app.voucher_save(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid := nullif(p_args ->> 'id', '')::uuid;
  v_old    public.vouchers;
  v_kind   text := coalesce(p_args ->> 'kind', 'flat_off');
  v_how    text := coalesce(p_args ->> 'how_applied', 'staff_picks');
  v_coupon boolean := coalesce((p_args ->> 'is_coupon')::boolean, false);
  v_code   text := nullif(upper(btrim(coalesce(p_args ->> 'code', ''))), '');
  v_name   text := app.money_text(p_args ->> 'name', 120);
  v_value  numeric := app.voucher_money_or_null(p_args ->> 'value');
  v_from   timestamptz := (p_args ->> 'valid_from')::timestamptz;
  v_to     timestamptz := (p_args ->> 'valid_to')::timestamptz;
  v_days   smallint[];
  v_out    public.vouchers;
  v_hint   text;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_vouchers'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  if v_name is null then
    perform app.jobs_fail('name_required', 'Give the voucher a name.');
  end if;
  if v_kind not in ('percent_off', 'flat_off', 'free_delivery') or v_how not in ('code', 'staff_picks', 'automatic')
     or coalesce(p_args ->> 'audience', 'everyone') not in ('everyone', 'vip', 'new_customers', 'named') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_kind = 'free_delivery' then
    v_value := null;
  elsif v_value is null or (v_kind = 'percent_off' and v_value > 100) then
    perform app.jobs_fail('voucher_value_invalid', 'Give the discount: a percentage up to 100, or an amount.');
  end if;
  if v_from is null or v_to is null or v_to <= v_from then
    perform app.jobs_fail('voucher_dates_invalid', 'The end must be after the start.');
  end if;
  if v_coupon then
    v_how := 'code';
    v_code := null;
  elsif v_how = 'code' then
    if v_code is null or v_code !~ '^[A-Z0-9-]{3,30}$' then
      perform app.jobs_fail('voucher_code_invalid', 'A code is 3 to 30 letters, digits or dashes.');
    end if;
    if exists (select 1 from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.code = v_code
               and v.id is distinct from v_id)
       or exists (select 1 from public.voucher_codes c where c.tenant_id = v_caller.tenant_id and c.code = v_code) then
      perform app.jobs_fail('voucher_code_taken', 'Another voucher already uses this code.');
    end if;
  else
    v_code := null;
  end if;
  if jsonb_typeof(p_args -> 'weekdays') = 'array' and jsonb_array_length(p_args -> 'weekdays') between 1 and 6 then
    v_days := array(select (jsonb_array_elements_text(p_args -> 'weekdays'))::smallint order by 1);
  end if;
  if (nullif(p_args ->> 'time_from', '') is null) <> (nullif(p_args ->> 'time_to', '') is null)
     or (nullif(p_args ->> 'time_from', '') is not null
         and (p_args ->> 'time_from')::time >= (p_args ->> 'time_to')::time) then
    perform app.jobs_fail('voucher_hours_invalid', 'Give both times, the end after the start.');
  end if;
  if cardinality(app.voucher_uuids(p_args -> 'workspace_ids')) = 0 or cardinality(app.voucher_uuids(p_args -> 'branch_ids')) = 0 then
    perform app.jobs_fail('voucher_where_required', 'Switch on at least one workspace and one branch.');
  end if;
  if coalesce(p_args ->> 'audience', 'everyone') = 'named' and cardinality(app.voucher_uuids(p_args -> 'named_customer_ids')) = 0 then
    perform app.jobs_fail('voucher_named_required', 'Choose at least one customer.');
  end if;

  if v_id is null then
    insert into public.vouchers (tenant_id, name, kind, value_amount, max_discount_amount, min_invoice_amount, workspace_ids,
                                 branch_ids, audience, named_customer_ids, how_applied, code, is_coupon, valid_from, valid_to,
                                 weekdays, time_from, time_to, budget_amount, uses_limit, per_customer_limit, apply_role_ids,
                                 is_active, created_by)
    values (v_caller.tenant_id, v_name, v_kind, v_value,
            case when v_kind = 'percent_off' then app.voucher_money_or_null(p_args ->> 'max_discount') end,
            coalesce(app.voucher_money_or_null(p_args ->> 'min_invoice'), 0),
            app.voucher_uuids(p_args -> 'workspace_ids'), app.voucher_uuids(p_args -> 'branch_ids'),
            coalesce(p_args ->> 'audience', 'everyone'),
            case when p_args ->> 'audience' = 'named' then app.voucher_uuids(p_args -> 'named_customer_ids') else '{}' end,
            v_how, v_code, v_coupon, v_from, v_to, v_days,
            nullif(p_args ->> 'time_from', '')::time, nullif(p_args ->> 'time_to', '')::time,
            app.voucher_money_or_null(p_args ->> 'budget'), app.voucher_int_or_null(p_args ->> 'uses_limit'),
            app.voucher_int_or_null(p_args ->> 'per_customer_limit'),
            app.voucher_uuids(p_args -> 'apply_role_ids'), coalesce((p_args ->> 'is_active')::boolean, true), v_caller.staff_id)
    returning * into v_out;
  else
    select * into v_old from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Voucher not found.', 'P0002');
    end if;
    -- Coupons stay coupons (their codes were handed out), and a used voucher keeps its kind.
    if v_old.is_coupon <> v_coupon
       or (v_old.kind <> v_kind and exists (select 1 from public.voucher_uses u where u.tenant_id = v_old.tenant_id
                                            and u.voucher_id = v_old.id)) then
      perform app.jobs_fail('voucher_kind_fixed', 'A voucher that was used, or a coupon, keeps its kind.');
    end if;
    update public.vouchers set
      name = v_name, kind = v_kind, value_amount = v_value,
      max_discount_amount = case when v_kind = 'percent_off' then app.voucher_money_or_null(p_args ->> 'max_discount') end,
      min_invoice_amount = coalesce(app.voucher_money_or_null(p_args ->> 'min_invoice'), 0),
      workspace_ids = app.voucher_uuids(p_args -> 'workspace_ids'), branch_ids = app.voucher_uuids(p_args -> 'branch_ids'),
      audience = coalesce(p_args ->> 'audience', 'everyone'),
      named_customer_ids = case when p_args ->> 'audience' = 'named' then app.voucher_uuids(p_args -> 'named_customer_ids') else '{}' end,
      how_applied = v_how, code = v_code, valid_from = v_from, valid_to = v_to, weekdays = v_days,
      time_from = nullif(p_args ->> 'time_from', '')::time, time_to = nullif(p_args ->> 'time_to', '')::time,
      budget_amount = app.voucher_money_or_null(p_args ->> 'budget'),
      uses_limit = app.voucher_int_or_null(p_args ->> 'uses_limit'),
      per_customer_limit = app.voucher_int_or_null(p_args ->> 'per_customer_limit'),
      apply_role_ids = app.voucher_uuids(p_args -> 'apply_role_ids'),
      is_active = coalesce((p_args ->> 'is_active')::boolean, v_old.is_active)
    where id = v_old.id
    returning * into v_out;
  end if;
  return jsonb_build_object('id', v_out.id);
exception
  -- A table check or a list naming another company's record: one plain refusal. Our own refusals
  -- (with a rule key) pass through unchanged.
  when check_violation or foreign_key_violation then
    get stacked diagnostics v_hint = pg_exception_hint;
    if coalesce(v_hint, '') <> '' then
      raise;
    end if;
    raise exception 'A voucher value is not valid.' using errcode = '22023', hint = 'voucher_invalid';
end;
$$;

create or replace function app.voucher_switch(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_vouchers'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  update public.vouchers set is_active = (p_args ->> 'is_active')::boolean
  where tenant_id = v_caller.tenant_id and id = nullif(p_args ->> 'id', '')::uuid
  returning id into v_id;
  if v_id is null then
    perform app.jobs_fail('not_found', 'Voucher not found.', 'P0002');
  end if;
  return jsonb_build_object('id', v_id, 'is_active', (p_args ->> 'is_active')::boolean);
end;
$$;

-- Coupons: N single-use codes of 8 letters and digits (no 0, O, 1, I: easy to read out), at most
-- 1,000 per request and 10,000 per voucher.
create or replace function app.voucher_make_coupons(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_v      public.vouchers;
  v_n      integer := app.voucher_int_or_null(p_args ->> 'count');
  v_made   integer := 0;
  v_alpha  constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_code   text;
  v_tries  integer := 0;
  v_bytes  bytea;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_vouchers'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  select * into v_v from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.id = nullif(p_args ->> 'voucher_id', '')::uuid
  for update;
  if v_v.id is null or not v_v.is_coupon then
    perform app.jobs_fail('not_found', 'Coupon voucher not found.', 'P0002');
  end if;
  if v_n is null or v_n > 1000
     or v_n + (select count(*) from public.voucher_codes c where c.tenant_id = v_v.tenant_id and c.voucher_id = v_v.id) > 10000 then
    perform app.jobs_fail('coupon_count_invalid', 'Make 1 to 1,000 codes at a time, at most 10,000 per voucher.');
  end if;
  while v_made < v_n and v_tries < v_n * 5 loop
    v_tries := v_tries + 1;
    v_bytes := extensions.gen_random_bytes(8);
    select string_agg(substr(v_alpha, (get_byte(v_bytes, i) % 32) + 1, 1), '' order by i) into v_code
    from generate_series(0, 7) i;
    insert into public.voucher_codes (tenant_id, voucher_id, code, created_by)
    values (v_v.tenant_id, v_v.id, v_code, v_caller.staff_id)
    on conflict (tenant_id, code) do nothing;
    if found then
      v_made := v_made + 1;
    end if;
  end loop;
  -- Coupon codes have no row log; one line per batch says who made how many (card TC-P3M2-07).
  perform app.log_activity(v_v.tenant_id, 'loyalty.voucher.coupons_made', 'vouchers', v_v.id, null, null,
                           jsonb_build_object('count', v_made));
  return jsonb_build_object('made', v_made);
end;
$$;

-- ---------------------------------------------------------------------------
-- Applying a voucher to a job (sections 5.2, 5.3)
-- ---------------------------------------------------------------------------

-- Is the voucher open now, in the company's time zone: active, between its start and end, and on its
-- days and hours (flash sale)? The end hour is counted to the minute: a 17:00 to 19:00 sale takes
-- 19:00 but refuses 19:01 (acceptance 5.4).
create or replace function app.voucher_open_now(p_v public.vouchers) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tz    text := coalesce((select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_v.tenant_id), 'Asia/Kolkata');
  v_local timestamp := now() at time zone v_tz;
begin
  if not p_v.is_active then
    return 'voucher_off';
  end if;
  if now() < p_v.valid_from then
    return 'voucher_not_started';
  end if;
  if now() >= p_v.valid_to then
    return 'voucher_ended';
  end if;
  if p_v.weekdays is not null and not (extract(isodow from v_local)::smallint = any (p_v.weekdays)) then
    return 'voucher_wrong_day';
  end if;
  if p_v.time_from is not null
     and (v_local::time < p_v.time_from or date_trunc('minute', v_local)::time > p_v.time_to) then
    return 'voucher_wrong_hour';
  end if;
  return null;
end;
$$;

-- Is the voucher for this job and customer (workspace, branch, who can get it)? Null when it is.
create or replace function app.voucher_fits_job(p_v public.vouchers, p_job public.jobs) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_family uuid[] := app.customer_family_ids(p_job.tenant_id, p_job.customer_id);
begin
  if not (p_job.workspace_id = any (p_v.workspace_ids)) or not (p_job.branch_id = any (p_v.branch_ids)) then
    return 'voucher_not_here';
  end if;
  if p_v.audience = 'vip' and not app.customer_is_vip(p_job.tenant_id, p_job.customer_id) then
    return 'voucher_vip_only';
  end if;
  if p_v.audience = 'new_customers' and exists (
       select 1 from public.jobs j where j.tenant_id = p_job.tenant_id and j.customer_id = any (v_family)
         and j.id <> p_job.id and j.completed_at is not null and j.cancelled_at is null) then
    return 'voucher_new_only';
  end if;
  if p_v.audience = 'named' and not (p_v.named_customer_ids && v_family) then
    return 'voucher_not_for_customer';
  end if;
  return null;
end;
$$;

-- May the caller apply this voucher? The Owner always (is_owner already refuses an AI session); otherwise the caller's role must be in its
-- "Who can apply" list (section 16a "Apply vouchers: per voucher").
create or replace function app.voucher_may_apply(p_v public.vouchers) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.is_owner(), false)
      or exists (select 1 from public.staff_profiles sp where sp.tenant_id = p_v.tenant_id and sp.id = app.current_staff_id()
                 and sp.role_id = any (p_v.apply_role_ids))
         -- An AI assistant's session never applies vouchers, whatever the role (DL-1005).
         and not app.session_is_ai_connector()
$$;

-- Is a job of this job's bill (the job, or its trip) Completed?
create or replace function app.voucher_bill_closed(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.jobs j where j.tenant_id = p_job.tenant_id
                 and (j.id = coalesce(p_job.trip_id, p_job.id) or j.trip_id = coalesce(p_job.trip_id, p_job.id))
                 and j.completed_at is not null)
$$;

-- The discount for a bill amount typed before discount: % off (capped by the maximum), flat off (never
-- more than the bill), free delivery (the bill's delivery fee paid by the customer).
create or replace function app.voucher_discount(p_v public.vouchers, p_bill numeric, p_delivery numeric) returns numeric
language sql immutable
set search_path = ''
as $$
  select case p_v.kind
    when 'percent_off' then least(round(p_bill * p_v.value_amount / 100, 2), coalesce(p_v.max_discount_amount, p_bill))
    when 'flat_off' then least(p_v.value_amount, p_bill)
    else greatest(coalesce(p_delivery, 0), 0)
  end
$$;

-- apply: job_id, voucher_id (staff picks, automatic) or code (typed code or coupon), bill_amount (the
-- bill before discount, typed by staff), request_key. Returns the discount to give in the billing software.
create or replace function app.voucher_apply(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_prev     public.voucher_uses;
  v_job      public.jobs;
  v_v        public.vouchers;
  v_code     public.voucher_codes;
  v_typed    text := nullif(upper(btrim(coalesce(p_args ->> 'code', ''))), '');
  v_bill     numeric := app.money_amount(p_args ->> 'bill_amount');
  v_totals   record;
  v_fees     record;
  v_disc     numeric;
  v_why      text;
  v_family   uuid[];
  v_id       uuid;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_prev from public.voucher_uses u where u.tenant_id = v_caller.tenant_id and u.request_key = v_key;
  if v_prev.id is not null then
    return jsonb_build_object('use_id', v_prev.id, 'discount', v_prev.discount_amount, 'repeat', true);
  end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;

  -- Find the voucher: by a typed code (a shared code, or a coupon's single-use code), else by id.
  if v_typed is not null then
    select * into v_v from public.vouchers v where v.tenant_id = v_job.tenant_id and v.code = v_typed and v.how_applied = 'code'
    for update;
    if v_v.id is null then
      select * into v_code from public.voucher_codes c where c.tenant_id = v_job.tenant_id and c.code = v_typed for update;
      if v_code.id is not null then
        select * into v_v from public.vouchers v where v.tenant_id = v_job.tenant_id and v.id = v_code.voucher_id for update;
      end if;
    end if;
    if v_v.id is null then
      perform app.jobs_fail('voucher_code_unknown', 'No voucher has this code.');
    end if;
    if v_code.id is not null and v_code.used_at is not null then
      perform app.jobs_fail('coupon_used', 'This coupon code was already used.');
    end if;
  else
    select * into v_v from public.vouchers v where v.tenant_id = v_job.tenant_id and v.id = nullif(p_args ->> 'voucher_id', '')::uuid
    for update;
    if v_v.id is null then
      perform app.jobs_fail('not_found', 'Voucher not found.', 'P0002');
    end if;
    if v_v.how_applied = 'code' then
      perform app.jobs_fail('voucher_needs_code', 'Type the customer''s code for this voucher.');
    end if;
  end if;

  if not app.voucher_may_apply(v_v) then
    perform app.jobs_fail('voucher_not_allowed', 'Your role cannot apply this voucher.', '42501');
  end if;
  v_why := coalesce(app.voucher_open_now(v_v), app.voucher_fits_job(v_v, v_job));
  if v_why is not null then
    perform app.jobs_fail(v_why, 'This voucher cannot be used on this job now.');
  end if;
  select * into v_fees from app.money_bill_totals(v_job.tenant_id, coalesce(v_job.trip_id, v_job.id));
  -- The bill before discount can never be less than the invoices already typed on it (DL-1722).
  if v_bill < v_fees.invoice_amount then
    perform app.jobs_fail('voucher_bill_below_invoice', 'The bill before discount is less than the invoice already recorded.');
  end if;
  if v_bill < v_v.min_invoice_amount then
    perform app.jobs_fail('voucher_below_minimum', 'The bill is below this voucher''s minimum.');
  end if;
  if not coalesce((select s.is_voucher_with_points from public.loyalty_settings s where s.tenant_id = v_job.tenant_id), false)
     and app.points_paid_on_bill(v_job.tenant_id, coalesce(v_job.trip_id, v_job.id)) > 0 then
    perform app.jobs_fail('voucher_points_together', 'Points were used on this job. A voucher and points cannot be used on the same job.');
  end if;

  if v_v.kind = 'free_delivery' and app.voucher_bill_closed(v_job) then
    perform app.jobs_fail('voucher_bill_closed', 'A job on this bill is Completed. Change the delivery fee with a money correction.');
  end if;
  v_disc := app.voucher_discount(v_v, v_bill, v_fees.delivery_fee_amount);
  if v_disc <= 0 then
    perform app.jobs_fail('voucher_nothing_off', 'This voucher gives nothing off this bill.');
  end if;

  -- Limits, under the voucher's row lock taken above: two applies of one voucher run one after the other.
  v_family := app.customer_family_ids(v_job.tenant_id, v_job.customer_id);
  select * into v_totals from app.voucher_totals(v_v.tenant_id, v_v.id, v_family);
  if v_v.uses_limit is not null and v_totals.uses >= v_v.uses_limit then
    perform app.jobs_fail('voucher_uses_used_up', 'This voucher has been used as many times as allowed.');
  end if;
  if v_v.per_customer_limit is not null and v_totals.customer_uses >= v_v.per_customer_limit then
    perform app.jobs_fail('voucher_customer_used_up', 'This customer has already used this voucher.');
  end if;
  if v_v.budget_amount is not null and v_totals.discount_amount + v_disc > v_v.budget_amount then
    perform app.jobs_fail('voucher_budget_used_up', 'This voucher''s budget is used up.');
  end if;

  perform set_config('app.voucher_writer', 'on', true);
  insert into public.voucher_uses (tenant_id, branch_id, voucher_id, voucher_code_id, job_id, customer_id, entry_kind,
                                   discount_amount, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_v.id, v_code.id, v_job.id, v_job.customer_id, 'use', v_disc, v_key,
          v_caller.staff_id)
  returning id into v_id;
  if v_code.id is not null then
    update public.voucher_codes set used_at = now() where tenant_id = v_code.tenant_id and id = v_code.id;
  end if;
  if v_v.kind = 'free_delivery' then
    perform app.voucher_fee_off(v_job, v_id, v_caller.staff_id);
  end if;
  perform set_config('app.voucher_writer', '', true);
  return jsonb_build_object('use_id', v_id, 'discount', v_disc, 'name', v_v.name, 'kind', v_v.kind, 'repeat', false);
end;
$$;

-- remove: job_id, reason, request_key. Takes the voucher off an open job: who may apply it, or a
-- voucher manager.
create or replace function app.voucher_remove(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_job    public.jobs;
  v_use    public.voucher_uses;
  v_v      public.vouchers;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
begin
  select * into v_caller from app.jobs_caller();
  if exists (select 1 from public.voucher_uses u where u.tenant_id = v_caller.tenant_id and u.request_key = v_key) then
    return jsonb_build_object('repeat', true);
  end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_use := app.voucher_live_use(v_job.tenant_id, v_job.id);
  if v_use.id is null then
    perform app.jobs_fail('not_found', 'This job has no voucher.', 'P0002');
  end if;
  select * into v_v from public.vouchers v where v.tenant_id = v_use.tenant_id and v.id = v_use.voucher_id for update;
  if not (app.voucher_may_apply(v_v) or coalesce(app.has_permission('loyalty.manage_vouchers'), false)) then
    perform app.jobs_fail('voucher_not_allowed', 'Your role cannot remove this voucher.', '42501');
  end if;
  if v_v.kind = 'free_delivery' and app.voucher_bill_closed(v_job) then
    perform app.jobs_fail('voucher_bill_closed', 'A job on this bill is Completed. Change the delivery fee with a money correction.');
  end if;
  return jsonb_build_object('release_id', app.voucher_release_use(v_use, v_reason, v_key));
end;
$$;

-- ---------------------------------------------------------------------------
-- VIP (section 5.3)
-- ---------------------------------------------------------------------------

create or replace function app.vip_set(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_cust   public.customers;
  v_on     boolean := (p_args ->> 'is_vip')::boolean;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('customers.set_vip'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot set VIP.', '42501');
  end if;
  if v_on is null then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid and c.status = 'active'
  for update;
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if v_cust.is_vip <> v_on then
    perform set_config('app.vip_writer', 'on', true);
    update public.customers set is_vip = v_on, vip_since = case when v_on then now() end where id = v_cust.id;
    perform set_config('app.vip_writer', '', true);
  end if;
  return jsonb_build_object('is_vip', v_on);
end;
$$;

create or replace function app.vip_save_settings(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_amount numeric := app.voucher_money_or_null(p_args ->> 'auto_vip_sales_amount');
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change loyalty settings.', '42501');
  end if;
  insert into public.vip_settings (tenant_id, auto_vip_sales_amount, created_by)
  values (v_caller.tenant_id, v_amount, v_caller.staff_id)
  on conflict (tenant_id) do update set auto_vip_sales_amount = excluded.auto_vip_sales_amount;
  return jsonb_build_object('auto_vip_sales_amount', v_amount);
end;
$$;

-- ---------------------------------------------------------------------------
-- The server-only door
-- ---------------------------------------------------------------------------

create or replace function public.vouchers_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'save' then v_out := app.voucher_save(v);
    when 'switch' then v_out := app.voucher_switch(v);
    when 'make_coupons' then v_out := app.voucher_make_coupons(v);
    when 'apply' then v_out := app.voucher_apply(v);
    when 'remove' then v_out := app.voucher_remove(v);
    when 'set_vip' then v_out := app.vip_set(v);
    when 'vip_settings' then v_out := app.vip_save_settings(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown voucher action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.vouchers_action(uuid, inet, text, jsonb) is
  'Server only: voucher, coupon and VIP actions as the caller''s live session. Every rule is checked here.';

revoke execute on function
  app.voucher_money_or_null(text), app.voucher_int_or_null(text), app.voucher_uuids(jsonb), app.voucher_save(jsonb),
  app.voucher_switch(jsonb), app.voucher_make_coupons(jsonb), app.voucher_open_now(public.vouchers),
  app.voucher_fits_job(public.vouchers, public.jobs), app.voucher_may_apply(public.vouchers),
  app.voucher_discount(public.vouchers, numeric, numeric), app.voucher_apply(jsonb), app.voucher_remove(jsonb),
  app.vip_set(jsonb), app.vip_save_settings(jsonb), app.voucher_bill_closed(public.jobs)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.vouchers_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.vouchers_action(uuid, inet, text, jsonb) to service_role;
