-- P3 step 4, vouchers, coupons, flash sales and VIP 1/3: database rules. Tier C (discounts, budgets).
-- Phase 3 document section 5; cards TC-P3M2-07 to TC-P3M2-11; decisions DL-941 to DL-945, DL-978 to DL-986.
--
-- Step 1 (PR 57) made vouchers, voucher_codes, the append-only voucher_uses and vip_settings. HomeDesk
-- checks and records a voucher; the discount itself is given in the company's billing software and the
-- invoice typed into HomeDesk is the amount after discount (section 5.1). This migration adds:
--   * VIP on the customer record (two columns step 1 did not foresee, DL-941);
--   * default "who can apply" (Owner and Branch Manager) on a new voucher;
--   * one live use per job, one release per use, coupon codes back in play when a use is released;
--   * a voucher and points never on the same bill unless the company allows it (both directions);
--   * a cancelled job releases its voucher (use and budget come back);
--   * the nightly auto-VIP run.
-- Nobody signed in writes any of this: the actions are in migration 2/3, behind a server-only door.

-- ===========================================================================
-- 1. VIP on the customer (section 5.3: "Fields on Customer 360: VIP, VIP since")
-- ===========================================================================

alter table public.customers add column is_vip boolean not null default false;
alter table public.customers add column vip_since timestamptz;
alter table public.customers add constraint customers_vip_since_check check (is_vip = (vip_since is not null));

-- Only "Set VIP" (through the voucher door) and the nightly auto-VIP run change VIP: both set the
-- writer flag. A direct change by someone signed in is refused, like the other guarded fields.
create or replace function app.tg_customers_vip_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (new.is_vip is distinct from old.is_vip or new.vip_since is distinct from old.vip_since)
     and current_setting('app.vip_writer', true) is distinct from 'on' and app.is_untrusted() then
    raise exception 'Use "Set VIP" to change VIP.' using errcode = '42501', hint = 'vip_use_action';
  end if;
  return new;
end;
$$;

create trigger customers_vip_guard before update on public.customers
  for each row execute function app.tg_customers_vip_guard();

create or replace function app.tg_customers_vip_insert() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (new.is_vip or new.vip_since is not null) and current_setting('app.vip_writer', true) is distinct from 'on'
     and app.is_untrusted() then
    raise exception 'Use "Set VIP" to change VIP.' using errcode = '42501', hint = 'vip_use_action';
  end if;
  return new;
end;
$$;

create trigger customers_vip_insert before insert on public.customers
  for each row execute function app.tg_customers_vip_insert();

-- Is this customer (or any record merged with it) a VIP?
create or replace function app.customer_is_vip(p_tenant_id uuid, p_customer_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(bool_or(c.is_vip), false) from public.customers c
  where c.tenant_id = p_tenant_id and c.id = any (app.customer_family_ids(p_tenant_id, p_customer_id))
$$;

-- ===========================================================================
-- 2. Vouchers: defaults and shapes
-- ===========================================================================

-- A shared typed code is unique within the company while active (index from the schema step).

-- "Who can apply" defaults to the company's built-in Owner and Branch Manager roles (section 5.2).
create or replace function app.tg_vouchers_defaults() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.apply_role_ids = '{}'::uuid[] then
    new.apply_role_ids := coalesce((select array_agg(r.id order by r.base_key) from public.roles r
                                    where r.tenant_id = new.tenant_id and r.is_built_in
                                      and r.base_key in ('owner', 'branch_manager')), '{}'::uuid[]);
  end if;
  if new.code is not null then
    new.code := upper(new.code);
  end if;
  return new;
end;
$$;

create trigger vouchers_defaults before insert or update on public.vouchers
  for each row execute function app.tg_vouchers_defaults();

-- ===========================================================================
-- 3. Uses and releases
-- ===========================================================================

-- A use is released at most once (index from the schema step); a release matches its use.

create or replace function app.tg_voucher_uses_check() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_use public.voucher_uses;
begin
  if current_setting('app.voucher_writer', true) is distinct from 'on' then
    raise exception 'Vouchers are applied with "Apply voucher".' using errcode = '42501', hint = 'voucher_use_action';
  end if;
  if new.entry_kind = 'release' then
    select * into v_use from public.voucher_uses u where u.tenant_id = new.tenant_id and u.id = new.releases_use_id;
    if v_use.entry_kind is distinct from 'use' or v_use.voucher_id <> new.voucher_id or v_use.job_id <> new.job_id
       or v_use.customer_id <> new.customer_id or v_use.discount_amount <> new.discount_amount
       or v_use.voucher_code_id is distinct from new.voucher_code_id then
      raise exception 'A release must match the use it releases.' using errcode = '23514', hint = 'voucher_release_mismatch';
    end if;
  else
    -- One live voucher per job (DL-943).
    if exists (select 1 from public.voucher_uses u
               where u.tenant_id = new.tenant_id and u.job_id = new.job_id and u.entry_kind = 'use'
                 and not exists (select 1 from public.voucher_uses r where r.tenant_id = u.tenant_id
                                 and r.releases_use_id = u.id)) then
      raise exception 'This job already has a voucher. Remove it first.' using errcode = '23514', hint = 'voucher_one_per_job';
    end if;
  end if;
  return new;
end;
$$;

create trigger voucher_uses_check before insert on public.voucher_uses
  for each row execute function app.tg_voucher_uses_check();

-- A used coupon code stays used, except that a released use puts its code back (section 5.3: "use and
-- budget returned"), only through the voucher door.
create or replace function app.tg_voucher_codes_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.code is distinct from old.code or new.voucher_id is distinct from old.voucher_id then
    raise exception 'A coupon code cannot change.' using errcode = '42501';
  end if;
  if old.used_at is not null and new.used_at is distinct from old.used_at
     and not (new.used_at is null and current_setting('app.voucher_writer', true) = 'on') then
    raise exception 'A used coupon code stays used.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- What a voucher has given so far (uses less releases): discount total, uses, and for one customer family.
create or replace function app.voucher_totals(p_tenant_id uuid, p_voucher_id uuid, p_customer_ids uuid[] default null,
  out discount_amount numeric, out uses integer, out customer_uses integer)
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(case when u.entry_kind = 'use' then u.discount_amount else -u.discount_amount end), 0),
         coalesce(sum(case when u.entry_kind = 'use' then 1 else -1 end), 0)::integer,
         coalesce(sum(case when u.customer_id = any (coalesce(p_customer_ids, '{}'::uuid[]))
                           then case when u.entry_kind = 'use' then 1 else -1 end else 0 end), 0)::integer
  from public.voucher_uses u where u.tenant_id = p_tenant_id and u.voucher_id = p_voucher_id
$$;

-- The live (not released) use of a job's bill, if any.
create or replace function app.voucher_live_use(p_tenant_id uuid, p_job_id uuid) returns public.voucher_uses
language sql stable security definer
set search_path = ''
as $$
  select u.* from public.voucher_uses u
  where u.tenant_id = p_tenant_id and u.job_id = p_job_id and u.entry_kind = 'use'
    and not exists (select 1 from public.voucher_uses r where r.tenant_id = u.tenant_id and r.releases_use_id = u.id)
  order by u.created_at desc limit 1
$$;

-- Free delivery (DL-1720): the delivery fee is a HomeDesk record (Phase 1 section 9.2), not a line in
-- the billing software, so a free-delivery voucher turns the bill's fee off here. It appends a new fee
-- row (amount 0); the latest row is in force and no row is ever changed. Releasing the voucher appends
-- the fee back. Its time is the clock time, never before the row it follows, so it is the latest row
-- even inside one transaction.
create or replace function app.voucher_fee_off(p_job public.jobs, p_use_id uuid, p_staff_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bill uuid := coalesce(p_job.trip_id, p_job.id);
  v_cur  public.delivery_fees;
begin
  perform app.money_lock_branch(p_job.branch_id);
  select * into v_cur from public.delivery_fees f
  where f.tenant_id = p_job.tenant_id and f.bill_id = v_bill order by f.created_at desc, f.id desc limit 1;
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_at, created_by)
  values (p_job.tenant_id, p_job.branch_id, p_job.id, v_bill, false, 0, 'Free delivery voucher',
          app.money_open_date(p_job.tenant_id, p_job.branch_id), md5(p_use_id::text || ':fee-off')::uuid,
          greatest(clock_timestamp(), coalesce(v_cur.created_at + interval '1 microsecond', clock_timestamp())), p_staff_id);
end;
$$;

-- Puts the fee back when a free-delivery voucher is released: the fee the voucher took off. Not when a
-- job of the bill is already Completed (the bill is closed; a money correction changes it), and not
-- when someone has set a fee again since.
create or replace function app.voucher_fee_back(p_use public.voucher_uses) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job  public.jobs;
  v_bill uuid;
  v_cur  public.delivery_fees;
begin
  select * into v_job from public.jobs j where j.tenant_id = p_use.tenant_id and j.id = p_use.job_id;
  v_bill := coalesce(v_job.trip_id, v_job.id);
  if exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                          and j.completed_at is not null) then
    return;
  end if;
  perform app.money_lock_branch(v_job.branch_id);
  select * into v_cur from public.delivery_fees f
  where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill order by f.created_at desc, f.id desc limit 1;
  if v_cur.id is null or v_cur.is_customer_paying then
    return;
  end if;
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_bill, true, p_use.discount_amount, 'Free delivery voucher removed',
          app.money_open_date(v_job.tenant_id, v_job.branch_id), md5(p_use.id::text || ':fee-back')::uuid,
          greatest(clock_timestamp(), v_cur.created_at + interval '1 microsecond'),
          coalesce(case when app.current_tenant_id() = p_use.tenant_id then app.current_staff_id() end, p_use.created_by));
end;
$$;

-- While a free-delivery voucher is on a bill, its delivery fee stays off (as section 8.1 does for a
-- free-delivery entitlement): remove the voucher first to charge delivery.
create or replace function app.tg_delivery_fees_voucher() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if current_setting('app.voucher_writer', true) is distinct from 'on' and exists (
       select 1 from public.jobs j
       join public.voucher_uses u on u.tenant_id = j.tenant_id and u.job_id = j.id and u.entry_kind = 'use'
       join public.vouchers v on v.tenant_id = u.tenant_id and v.id = u.voucher_id and v.kind = 'free_delivery'
       where j.tenant_id = new.tenant_id and coalesce(j.trip_id, j.id) = new.bill_id
         and not exists (select 1 from public.voucher_uses r where r.tenant_id = u.tenant_id and r.releases_use_id = u.id)) then
    raise exception 'A free delivery voucher is on this job. Remove the voucher first to charge delivery.'
      using errcode = '23514', hint = 'voucher_free_delivery';
  end if;
  return new;
end;
$$;

create trigger delivery_fees_voucher before insert on public.delivery_fees
  for each row when (new.is_customer_paying) execute function app.tg_delivery_fees_voucher();

-- Releases a live use (with the writer flag on): the use, its budget and its coupon code come back.
create or replace function app.voucher_release_use(p_use public.voucher_uses, p_reason text, p_key uuid) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform set_config('app.voucher_writer', 'on', true);
  insert into public.voucher_uses (tenant_id, branch_id, voucher_id, voucher_code_id, job_id, customer_id, entry_kind,
                                   discount_amount, releases_use_id, reason, request_key, created_by)
  values (p_use.tenant_id, p_use.branch_id, p_use.voucher_id, p_use.voucher_code_id, p_use.job_id, p_use.customer_id,
          'release', p_use.discount_amount, p_use.id, p_reason, p_key,
          case when app.current_tenant_id() = p_use.tenant_id then app.current_staff_id() end)
  returning id into v_id;
  if p_use.voucher_code_id is not null then
    update public.voucher_codes set used_at = null
    where tenant_id = p_use.tenant_id and id = p_use.voucher_code_id;
  end if;
  if exists (select 1 from public.vouchers v where v.tenant_id = p_use.tenant_id and v.id = p_use.voucher_id
                                              and v.kind = 'free_delivery') then
    perform app.voucher_fee_back(p_use);
  end if;
  perform set_config('app.voucher_writer', '', true);
  return v_id;
end;
$$;

-- ===========================================================================
-- 4. A cancelled job releases its voucher (section 5.3)
-- ===========================================================================

create or replace function app.tg_jobs_voucher_cancel() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_use public.voucher_uses;
begin
  v_use := app.voucher_live_use(new.tenant_id, new.id);
  if v_use.id is not null then
    perform app.voucher_release_use(v_use, 'Job cancelled', md5(v_use.id::text || ':cancel')::uuid);
  end if;
  return null;
end;
$$;

create trigger jobs_voucher_cancel after update of cancelled_at on public.jobs
  for each row when (old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_jobs_voucher_cancel();

-- ===========================================================================
-- 5. Voucher and points on the same bill (section 4.1 "Allow voucher and points on the same job")
-- ===========================================================================

-- Points used on a bill (points payment lines less what was given back).
create or replace function app.points_paid_on_bill(p_tenant_id uuid, p_bill_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(case when p.kind = 'final' then p.amount when p.kind = 'correction_minus' then -p.amount else 0 end), 0)
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id and m.base_key = 'loyalty_points'
$$;

-- A live voucher on any job of a bill.
create or replace function app.voucher_on_bill(p_tenant_id uuid, p_bill_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.jobs j where j.tenant_id = p_tenant_id and coalesce(j.trip_id, j.id) = p_bill_id
                 and (app.voucher_live_use(p_tenant_id, j.id)).id is not null)
$$;

-- Points paid on a bill that already has a voucher are refused when the company does not allow both.
create or replace function app.tg_payments_points_voucher() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.kind <> 'final' then
    return new;
  end if;
  if not exists (select 1 from public.payment_modes m where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
                 and m.base_key = 'loyalty_points') then
    return new;
  end if;
  if not coalesce((select s.is_voucher_with_points from public.loyalty_settings s where s.tenant_id = new.tenant_id), false)
     and app.voucher_on_bill(new.tenant_id, new.bill_id) then
    raise exception 'This job has a voucher. A voucher and points cannot be used on the same job.'
      using errcode = '23514', hint = 'voucher_points_together';
  end if;
  return new;
end;
$$;

create trigger payments_points_voucher before insert on public.payments
  for each row execute function app.tg_payments_points_voucher();

-- ===========================================================================
-- 6. Nightly auto-VIP (section 5.3): recorded sales in the last 12 months above the company's amount.
--    Auto-VIP only ever switches VIP on; switching it off is a person's decision.
-- ===========================================================================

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
    returning c.id
  )
  select count(*) into v_n from up;
  perform set_config('app.vip_writer', '', true);
  return v_n;
end;
$$;

comment on function app.run_auto_vip() is 'Nightly: customers whose recorded sales in 12 months exceed the company''s amount become VIP.';

select cron.schedule('homedesk-auto-vip', '50 19 * * *', $$select app.run_auto_vip()$$);

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.customer_is_vip(uuid, uuid), app.voucher_totals(uuid, uuid, uuid[]), app.voucher_live_use(uuid, uuid),
  app.voucher_release_use(public.voucher_uses, text, uuid), app.points_paid_on_bill(uuid, uuid),
  app.voucher_on_bill(uuid, uuid), app.run_auto_vip(), app.voucher_fee_off(public.jobs, uuid, uuid),
  app.voucher_fee_back(public.voucher_uses)
from public, anon, authenticated;
revoke execute on function
  app.tg_customers_vip_guard(), app.tg_customers_vip_insert(), app.tg_vouchers_defaults(), app.tg_voucher_uses_check(),
  app.tg_jobs_voucher_cancel(), app.tg_payments_points_voucher(), app.tg_delivery_fees_voucher()
from public, anon;
grant execute on function
  app.tg_customers_vip_guard(), app.tg_customers_vip_insert(), app.tg_vouchers_defaults(), app.tg_voucher_uses_check(),
  app.tg_jobs_voucher_cancel(), app.tg_payments_points_voucher(), app.tg_delivery_fees_voucher()
to authenticated, service_role;
grant execute on all functions in schema app to service_role;
