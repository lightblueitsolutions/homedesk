-- P2 step 5, Pay Later 3/3: what the screens read. Tier C (money, permissions, compliance:
-- customer balances). Phase 2 document section 7; decisions DL-700 to DL-709.
--
-- Reads are security definer functions that check, once, who may see what, then work the numbers
-- out with the same functions the rules use. They change nothing, so signed-in users may call them.
--   money_job_panel (replaced): leaves Pay Later settlement lines out of the bill (DL-703) and tells
--     the final payment what the customer owes on Pay Later and their limit;
--   pay_later_customer: the Pay Later card on Customer 360;
--   pay_later_list: the Pay-later list (section 7.3);
--   pay_later_settings: the Owner's Pay Later settings screen.

create or replace function public.money_job_panel(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_bill    uuid;
  v_totals  record;
  v_me      uuid := app.current_staff_id();
  v_only    boolean;
  v_manager boolean;
  v_pl      jsonb;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, v_bill);
  select coalesce(ts.is_completion_assigned_only, false) into v_only from public.tenant_settings ts
  where ts.tenant_id = v_job.tenant_id;
  v_only := coalesce(v_only, false);
  v_manager := coalesce(app.is_owner() or app.manages_branch(v_job.branch_id), false);
  -- Pay Later at the final payment (DL-701): what this job's customer owes, their limit and what
  -- is still available, so the screen can warn before the database refuses. Only when the company
  -- has Pay Later on and the job has a customer.
  select case when coalesce(ts.is_pay_later_on, false) and v_job.customer_id is not null then
           jsonb_build_object('balance', coalesce(w.pay_later_balance_amount, 0),
                              'limit', coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount),
                              'available', greatest(coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount)
                                                    - coalesce(w.pay_later_balance_amount, 0), 0),
                              'may_override', coalesce(app.has_permission('money.set_pay_later_limits')
                                                       and app.can_see_branch(v_job.branch_id), false))
         end
    into v_pl
  from public.tenant_settings ts
  left join public.wallets w on w.tenant_id = ts.tenant_id and w.customer_id = v_job.customer_id
  where ts.tenant_id = v_job.tenant_id;
  return jsonb_build_object(
    'job_id', v_job.id,
    'bill_id', v_bill,
    'is_trip', v_job.trip_id is not null,
    'job_status', case when v_job.cancelled_at is not null then 'cancelled'
                       when v_job.completed_at is not null then 'completed'
                       when v_job.is_pending_lead then 'pending_lead' else 'open' end,
    'totals', jsonb_build_object('invoice', v_totals.invoice_amount, 'delivery_fee', v_totals.delivery_fee_amount,
                                 'grand_total', v_totals.grand_total_amount, 'paid', v_totals.paid_amount,
                                 'balance_due', v_totals.balance_due_amount),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'workspace_id', j.workspace_id,
                                                          'workspace_name', w.display_name,
                                                          'is_cancelled', j.cancelled_at is not null,
                                                          'is_completed', j.completed_at is not null)
                                       order by j.job_number)
                      from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
                      where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)), '[]'),
    'invoice_rows', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'job_id', r.job_id, 'kind', r.row_kind,
                                                                  'invoice_number', r.invoice_number, 'amount', r.amount,
                                                                  'corrects_row_id', r.corrects_row_id, 'reason', r.reason,
                                                                  'created_at', r.created_at, 'created_by_name', s.full_name)
                                               order by r.created_at, r.id)
                              from public.invoice_rows r
                              left join public.staff_profiles s on s.tenant_id = r.tenant_id and s.id = r.created_by
                              where r.tenant_id = v_job.tenant_id and r.bill_id = v_bill), '[]'),
    'delivery_fee', (select jsonb_build_object('is_customer_paying', f.is_customer_paying, 'amount', f.amount,
                                               'created_at', f.created_at)
                     from public.delivery_fees f where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill
                     order by f.created_at desc, f.id desc limit 1),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'job_id', p.job_id, 'kind', p.kind,
                                                              'mode_id', p.payment_mode_id, 'mode_name', m.name,
                                                              'is_cash_like', p.is_cash_like, 'amount', p.amount,
                                                              'signed_amount', p.signed_amount, 'reference', p.reference,
                                                              'collected_by_name', coalesce(cs.full_name, d.name),
                                                              'is_driver', p.collected_by_external_driver_id is not null,
                                                              'is_desk', p.is_desk_collection,
                                                              'corrects_payment_id', p.corrects_payment_id,
                                                              'reason', p.reason, 'business_date', p.business_date,
                                                              'created_at', p.created_at, 'created_by_name', cb.full_name)
                                           order by p.created_at, p.id)
                          from public.payments p
                          join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                          left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                          left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                          left join public.staff_profiles cb on cb.tenant_id = p.tenant_id and cb.id = p.created_by
                          where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                            and app.money_is_bill_payment(p)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like,
                                                           'base_key', m.base_key) order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'is_me', s.id = v_me, 'on_job', true) order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'me', jsonb_build_object('staff_id', v_me, 'on_job', v_me = any (app.money_job_team(v_job))),
    -- For the branch manager's "Allow a driver above the cash limit" step (review of PR 15, S4):
    -- the company limit, the branch's external drivers with the cash they hold, and the overrides
    -- already recorded for this bill.
    'driver_limit', case when v_manager then jsonb_build_object(
      'limit', app.money_driver_limit(v_job.tenant_id),
      'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'pending', x.pending,
                                                               'is_over_limit', x.pending > app.money_driver_limit(v_job.tenant_id))
                                            order by d.name)
                           from public.external_drivers d
                           cross join lateral (select app.money_driver_cash(v_job.tenant_id, d.id) as pending) x
                           where d.tenant_id = v_job.tenant_id and d.is_active
                             and exists (select 1 from public.external_driver_branches eb
                                         where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                           and eb.branch_id = v_job.branch_id)), '[]'),
      'overrides', coalesce((select jsonb_agg(jsonb_build_object('driver_name', d.name, 'reason', o.reason,
                                                                 'by', s.full_name, 'at', o.created_at)
                                              order by o.created_at)
                             from public.cash_limit_overrides o
                             join public.jobs oj on oj.tenant_id = o.tenant_id and oj.id = o.job_id
                             join public.external_drivers d on d.tenant_id = o.tenant_id and d.id = o.external_driver_id
                             left join public.staff_profiles s on s.tenant_id = o.tenant_id and s.id = o.created_by
                             where o.tenant_id = v_job.tenant_id and coalesce(oj.trip_id, oj.id) = v_bill), '[]'))
    end,
    'pay_later', v_pl,
    'can', jsonb_build_object(
      'record', app.money_may_record(v_job),
      'correct', app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id),
      'final', app.money_may_record(v_job)
               and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id)),
      -- DL-098: the same rule for an advance.
      'advance', app.money_may_record(v_job)
                 and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id)),
      'override_driver_limit', v_manager and v_job.completed_at is null and v_job.cancelled_at is null,
      'edit_number', case when v_job.completed_at is null then app.money_may_record(v_job) and v_job.cancelled_at is null
                          else app.jobs_can_edit(v_job) end)
  );
end;
$$;

comment on function public.money_job_panel(uuid) is
  'Everything the payment panel of a job sheet shows: the bill, its rows, fee, payments, modes and who may do what.';

-- ---------------------------------------------------------------------------
-- Customer 360: the Pay Later card. For people who read wallets (app.can_read_wallets: the desk who
-- see every customer in full, Level 2 cash users, and those who set limits). Covers the customer
-- and every record merged into it.
-- ---------------------------------------------------------------------------

create or replace function public.pay_later_customer(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_customer uuid;
  v_status   text;
  v_family   uuid[];
  v_wallet   public.wallets;
  v_settings public.tenant_settings;
  v_oldest   record;
  v_limit    numeric;
  v_branches uuid[];
begin
  if v_tenant is null or v_me is null or not coalesce(app.can_read_wallets(), false) then
    return null;
  end if;
  v_customer := app.pay_later_active_customer(v_tenant, p_customer_id);
  select c.status into v_status from public.customers c where c.tenant_id = v_tenant and c.id = v_customer;
  if v_status is null then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, v_customer);
  select * into v_wallet from public.wallets w where w.tenant_id = v_tenant and w.customer_id = v_customer;
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_tenant;
  select * into v_oldest from app.pay_later_oldest_unpaid(v_tenant, v_customer);
  v_limit := coalesce(v_wallet.pay_later_limit_amount, v_settings.pay_later_default_limit_amount, 0);
  -- Branches where this person may take a settlement: "Record payments" in full, branches they see.
  v_branches := case when app.permission_scope('money.record_payment') = 'full'
                     then app.visible_branch_ids() else '{}'::uuid[] end;
  return jsonb_build_object(
    'customer_id', v_customer,
    'is_on', coalesce(v_settings.is_pay_later_on, false),
    'is_active_customer', v_status = 'active',
    'balance', coalesce(v_wallet.pay_later_balance_amount, 0),
    'own_limit', v_wallet.pay_later_limit_amount,
    'default_limit', coalesce(v_settings.pay_later_default_limit_amount, 0),
    'limit', v_limit,
    'available', greatest(v_limit - coalesce(v_wallet.pay_later_balance_amount, 0), 0),
    'oldest_unpaid_at', v_oldest.oldest_at,
    'last_reminder_at', v_wallet.last_reminder_at,
    'last_reminder_by', (select s.full_name from public.staff_profiles s
                         where s.tenant_id = v_tenant and s.id = v_wallet.last_reminder_by),
    'entries', coalesce((
      select jsonb_agg(x.e order by x.created_at desc, x.id desc)
      from (
        select e.created_at, e.id,
               jsonb_build_object('id', e.id, 'kind', e.entry_kind, 'amount', e.amount, 'signed_amount', e.signed_amount,
                                  'job_id', e.job_id, 'job_number', j.job_number, 'mode_name', m.name,
                                  'reason', e.reason, 'override_reason', e.override_reason, 'is_over_limit', e.is_over_limit,
                                  'payment_id', e.payment_id, 'branch_name', b.name, 'business_date', e.business_date,
                                  'created_at', e.created_at, 'created_by_name', s.full_name) as e
        from public.wallet_entries e
        left join public.jobs j on j.tenant_id = e.tenant_id and j.id = e.job_id
        left join public.payments p on p.tenant_id = e.tenant_id and p.id = e.payment_id
        left join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
        left join public.branches b on b.tenant_id = e.tenant_id and b.id = e.branch_id
        left join public.staff_profiles s on s.tenant_id = e.tenant_id and s.id = e.created_by
        where e.tenant_id = v_tenant and e.customer_id = any (v_family)
        order by e.created_at desc, e.id desc
        limit 200
      ) x), '[]'),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b
                          where b.tenant_id = v_tenant and b.is_active and b.id = any (v_branches)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_tenant and m.is_active and not m.is_locked
                         and m.base_key is distinct from 'pay_later'), '[]'),
    -- Colleagues who may have collected it in the field, per branch (their cash in hand).
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'branch_id', sb.branch_id) order by s.full_name)
                            from public.staff_branches sb
                            join public.staff_profiles s on s.tenant_id = sb.tenant_id and s.id = sb.staff_id
                            where sb.tenant_id = v_tenant and sb.is_active and s.status = 'active'
                              and sb.branch_id = any (v_branches) and s.id <> v_me), '[]'),
    'can', jsonb_build_object(
      'set_limit', v_status = 'active' and coalesce(app.has_permission('money.set_pay_later_limits'), false),
      'settle', v_status = 'active' and cardinality(v_branches) > 0
                and coalesce(v_wallet.pay_later_balance_amount, 0) > 0 and v_oldest.job_id is not null,
      'write_off', v_status = 'active' and coalesce(app.is_owner(), false)
                   and coalesce(v_wallet.pay_later_balance_amount, 0) > 0,
      'remind', v_status = 'active' and coalesce(v_wallet.pay_later_balance_amount, 0) > 0
                and (select c.mobile from public.customers c where c.tenant_id = v_tenant and c.id = v_customer) is not null)
  );
end;
$$;

comment on function public.pay_later_customer(uuid) is
  'The Pay Later card of Customer 360: balance, limit, oldest unpaid, entries and who may do what (DL-700 to DL-708).';

-- ---------------------------------------------------------------------------
-- The Pay-later list (section 7.3): customer, mobile, balance, limit, oldest unpaid date, last
-- reminder. Customers who owe something, oldest unpaid first (or every customer with a wallet when
-- p_owing_only is false), optionally narrowed by name or mobile. At most 500 rows; the total owed
-- is over every customer.
-- ---------------------------------------------------------------------------

create or replace function public.pay_later_list(p_search text default null, p_owing_only boolean default true)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_search  text := nullif(btrim(coalesce(p_search, '')), '');
  v_default numeric;
  v_rows    jsonb;
begin
  if v_tenant is null or app.current_staff_id() is null or not coalesce(app.can_read_wallets(), false) then
    return null;
  end if;
  if v_search is not null and char_length(v_search) > 60 then
    v_search := left(v_search, 60);
  end if;
  select ts.pay_later_default_limit_amount into v_default from public.tenant_settings ts where ts.tenant_id = v_tenant;

  -- The oldest unpaid date of every listed customer in one pass (same rule as
  -- app.pay_later_oldest_unpaid: what was paid off, reversed or written off settles the oldest
  -- charges first, over the customer and every record merged into it). Set-based, so 5,000 owing
  -- customers stay well inside the 0.5 s budget (review S2).
  with w as (
    select w.customer_id, w.pay_later_balance_amount as balance, w.pay_later_limit_amount, w.last_reminder_at,
           c.name, c.mobile
    from public.wallets w
    join public.customers c on c.tenant_id = w.tenant_id and c.id = w.customer_id and c.status = 'active'
    where w.tenant_id = v_tenant
      and (not coalesce(p_owing_only, true) or w.pay_later_balance_amount > 0)
      and (v_search is null
           or c.name ilike '%' || replace(replace(replace(v_search, '\', '\\'), '%', '\%'), '_', '\_') || '%'
           or c.mobile like '%' || regexp_replace(v_search, '[^0-9]', '', 'g') || '%' and v_search ~ '[0-9]{3,}')
  ),
  fam as (
    select w.customer_id as root, c.id as member
    from w join public.customers c
      on c.tenant_id = v_tenant and (c.id = w.customer_id or c.merged_into_customer_id = w.customer_id)
  ),
  e as (
    select f.root, x.entry_kind, x.amount, x.created_at, x.id
    from fam f
    join public.wallet_entries x on x.tenant_id = v_tenant and x.customer_id = f.member and x.bucket = 'pay_later'
  ),
  paid as (
    select e.root, sum(e.amount) as paid from e
    where e.entry_kind in ('settlement', 'cancel_reversal', 'write_off', 'correction_minus')
    group by e.root
  ),
  runs as (
    select e.root, e.created_at,
           sum(e.amount) over (partition by e.root order by e.created_at, e.id) as running
    from e where e.entry_kind in ('charge', 'correction_plus')
  ),
  oldest as (
    select r.root, min(r.created_at) as oldest_at
    from runs r left join paid p on p.root = r.root
    where r.running > coalesce(p.paid, 0)
    group by r.root
  )
  select coalesce(jsonb_agg(jsonb_build_object('customer_id', w.customer_id, 'name', w.name, 'mobile', w.mobile,
                                               'balance', w.balance,
                                               'limit', coalesce(w.pay_later_limit_amount, v_default, 0),
                                               'has_own_limit', w.pay_later_limit_amount is not null,
                                               'oldest_unpaid_at', w.oldest_at, 'last_reminder_at', w.last_reminder_at)
                            order by w.oldest_at nulls last, w.balance desc, w.name), '[]')
    into v_rows
  from (select w.*, o.oldest_at from w left join oldest o on o.root = w.customer_id
        order by o.oldest_at nulls last, w.balance desc, w.name
        limit 500) w;

  return jsonb_build_object(
    'rows', v_rows,
    'total_owed', coalesce((select sum(w.pay_later_balance_amount) from public.wallets w where w.tenant_id = v_tenant), 0),
    'customers_owing', (select count(*) from public.wallets w where w.tenant_id = v_tenant and w.pay_later_balance_amount > 0),
    'is_on', coalesce((select ts.is_pay_later_on from public.tenant_settings ts where ts.tenant_id = v_tenant), false),
    'can_remind', true);
end;
$$;

comment on function public.pay_later_list(text, boolean) is
  'The Pay-later list: who owes what, oldest unpaid first, with limit and last reminder (section 7.3).';

-- ---------------------------------------------------------------------------
-- The Owner's Pay Later settings (section 7.1).
-- ---------------------------------------------------------------------------

create or replace function public.pay_later_settings() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_staff_id() is not null and coalesce(app.is_owner(), false) then
    (select jsonb_build_object('is_on', ts.is_pay_later_on, 'default_limit', ts.pay_later_default_limit_amount,
                               'total_owed', coalesce((select sum(w.pay_later_balance_amount) from public.wallets w
                                                       where w.tenant_id = ts.tenant_id), 0))
     from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id())
  end
$$;

revoke execute on function public.pay_later_customer(uuid), public.pay_later_list(text, boolean), public.pay_later_settings()
  from public, anon;
grant execute on function public.pay_later_customer(uuid), public.pay_later_list(text, boolean), public.pay_later_settings()
  to authenticated, service_role;
