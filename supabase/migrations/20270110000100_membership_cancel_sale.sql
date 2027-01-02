-- A package sold by mistake can be cancelled (DL-6040, card TC-P22M13-06).
--
-- The Owner cancels it, with a reason, while it runs and while nothing of it is used. Every line that was
-- paid gets a minus correction of the same amount in the same mode, today; the prepaid balance goes out
-- with one entry; the package stops. Nothing that was written before is changed.

alter table public.customer_memberships add column cancelled_at timestamptz;
comment on column public.customer_memberships.cancelled_at is
  'When the sale was cancelled (DL-6040). Set only by the "cancelled" entry in membership_entries, never taken back.';

alter table public.membership_entries drop constraint membership_entries_entry_kind_check;
alter table public.membership_entries add constraint membership_entries_entry_kind_check
  check (entry_kind in ('visit_used', 'visit_returned', 'expired', 'extended', 'cancelled'));
alter table public.membership_entries add constraint membership_entries_cancelled_check
  check (entry_kind <> 'cancelled' or reason is not null);
create unique index membership_entries_one_cancel on public.membership_entries (tenant_id, membership_id)
  where entry_kind = 'cancelled';

alter table public.wallet_entries drop constraint wallet_entries_entry_kind_check;
alter table public.wallet_entries add constraint wallet_entries_entry_kind_check
  check (entry_kind in ('charge', 'settlement', 'cancel_reversal', 'write_off', 'correction_plus', 'correction_minus',
                        'transfer_in', 'transfer_out', 'prepaid_credit', 'prepaid_spend', 'prepaid_return',
                        'prepaid_expire', 'prepaid_cancel'));

-- A line without an order names the package it belongs to: the sale, and now its correction.
alter table public.payments drop constraint payments_membership_sale_check;
alter table public.payments add constraint payments_membership_sale_check
  check ((customer_membership_id is not null) = (job_id is null)
         and (job_id is null) = (bill_id is null)
         and (kind <> 'membership_sale' or customer_membership_id is not null)
         and (customer_membership_id is null or kind in ('membership_sale', 'correction_minus')));

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'Not found once in %: %', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- A cancelled package is over at once, for visits, for the balance and on every page.
select pg_temp.swap('app.membership_is_live(public.customer_memberships)',
  'select app.tenant_today(p_m.tenant_id) between p_m.starts_on and p_m.ends_on',
  'select p_m.cancelled_at is null and app.tenant_today(p_m.tenant_id) between p_m.starts_on and p_m.ends_on');
select pg_temp.swap('app.membership_visits_left(uuid,uuid)',
  $x$when 'expired' then coalesce(e.visits, 0)$x$, $x$when 'expired' then coalesce(e.visits, 0)
                                                            when 'cancelled' then coalesce(e.visits, 0)$x$);
select pg_temp.swap('app.run_membership_expiry()',
  'where cm.ends_on < app.tenant_today(cm.tenant_id)', 'where cm.ends_on < app.tenant_today(cm.tenant_id) and cm.cancelled_at is null');

-- Nothing of the package is used: every visit and the whole balance are there. A visit or an amount that
-- was given back counts as not used.
create or replace function app.membership_is_unused(p_m public.customer_memberships)
returns boolean
language plpgsql
stable security definer
set search_path to ''
as $function$
begin
  return (p_m.visits is null or app.membership_visits_left(p_m.tenant_id, p_m.id) = p_m.visits)
     and (p_m.prepaid_amount is null or app.prepaid_left(p_m.tenant_id, p_m.id) = p_m.prepaid_amount);
end;
$function$;
revoke all on function app.membership_is_unused(public.customer_memberships) from public, anon, authenticated;

select pg_temp.swap('app.tg_membership_entries_rules()',
  $x$  elsif new.entry_kind = 'expired' then$x$,
  $x$  elsif new.entry_kind = 'cancelled' then
    if not app.membership_is_live(v_m) then
      raise exception 'This package has ended.' using errcode = '23514', hint = 'membership_expired';
    end if;
    if not app.membership_is_unused(v_m) then
      raise exception 'Something of this package is already used.' using errcode = '23514', hint = 'membership_used';
    end if;
    if new.visits is distinct from v_m.visits then
      raise exception 'A cancelled sale takes out every visit.' using errcode = '23514';
    end if;
  elsif new.entry_kind = 'expired' then$x$);

select pg_temp.swap('app.tg_membership_entries_rules()',
  $x$    if app.tenant_today(v_m.tenant_id) > v_m.ends_on
$x$, $x$    if v_m.cancelled_at is not null or app.tenant_today(v_m.tenant_id) > v_m.ends_on
$x$);

create or replace function app.tg_membership_entries_cancel()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  perform set_config('app.membership_extend_writer', 'on', true);
  update public.customer_memberships set cancelled_at = new.created_at, updated_at = now()
  where tenant_id = new.tenant_id and id = new.membership_id;
  perform set_config('app.membership_extend_writer', '', true);
  return null;
end;
$function$;
revoke all on function app.tg_membership_entries_cancel() from public, anon, authenticated;
create trigger membership_entries_cancel after insert on public.membership_entries
  for each row when (new.entry_kind = 'cancelled') execute function app.tg_membership_entries_cancel();

select pg_temp.swap('app.tg_customer_memberships_writer()', '  return new;
end;', $x$  if (case when tg_op = 'UPDATE' then new.cancelled_at is distinct from old.cancelled_at else new.cancelled_at is not null end)
     and (tg_op = 'INSERT' or old.cancelled_at is not null
          or current_setting('app.membership_extend_writer', true) is distinct from 'on') then
    raise exception 'A package is cancelled only with an entry that says why.' using errcode = '42501';
  end if;
  return new;
end;$x$);

-- The cancelling is whole or not at all: every payment of the sale has its correction, and nothing of the
-- balance is left (checked when the change is saved, as the sale's own sum is).
create or replace function app.tg_customer_memberships_cancelled()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if coalesce((select sum(p.signed_amount) from public.payments p
               where p.tenant_id = new.tenant_id and p.customer_membership_id = new.id), 0) <> 0
     or (new.prepaid_amount is not null and app.prepaid_left(new.tenant_id, new.id) <> 0) then
    raise exception 'A cancelled sale gives back everything that was paid.' using errcode = '23514', hint = 'membership_lines_total';
  end if;
  return null;
end;
$function$;
revoke all on function app.tg_customer_memberships_cancelled() from public, anon, authenticated;
create constraint trigger customer_memberships_cancelled after update on public.customer_memberships
  deferrable initially deferred
  for each row when (new.cancelled_at is not null and old.cancelled_at is null)
  execute function app.tg_customer_memberships_cancelled();

-- The correction of a sale line: only from the cancelled sale, only the whole line, once, in its own mode.
-- And a line that names a package corrects that package's sale, never another payment.
select pg_temp.swap('app.tg_payments_membership_sale()', $x$                 and o.kind = 'membership_sale') then
    raise exception$x$, $x$                 and o.kind = 'membership_sale')
     and not (current_setting('app.membership_writer', true) is not distinct from 'on' and new.kind = 'correction_minus'
              and exists (select 1 from public.payments o
                          join public.customer_memberships m on m.tenant_id = o.tenant_id and m.id = o.customer_membership_id
                          where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id and m.cancelled_at is not null
                            and m.id = new.customer_membership_id and o.amount = new.amount
                            and o.branch_id = new.branch_id and o.payment_mode_id = new.payment_mode_id
                            and o.is_cash_like = new.is_cash_like)
              and not exists (select 1 from public.payments c
                              where c.tenant_id = new.tenant_id and c.corrects_payment_id = new.corrects_payment_id)) then
    raise exception$x$);

select pg_temp.swap('app.tg_payments_membership_sale()', $x$  if new.corrects_payment_id is not null
$x$, $x$  if new.customer_membership_id is not null
     and not exists (select 1 from public.payments o where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id
                     and o.kind = 'membership_sale' and o.customer_membership_id = new.customer_membership_id) then
    raise exception 'Only a payment of this package''s own sale is corrected here.' using errcode = '23514', hint = 'membership_sale_fixed';
  end if;
  if new.corrects_payment_id is not null
$x$);

select pg_temp.swap('app.prepaid_entry_apply(public.wallet_entries,public.wallets)',
  $x$  if p_new.payment_id is not null then
    select * into v_pay$x$, $x$  if p_new.entry_kind = 'prepaid_cancel' and (v_m.cancelled_at is null or p_new.amount <> v_m.prepaid_amount) then
    raise exception 'Only a cancelled sale takes its whole prepaid amount out.' using errcode = '23514';
  end if;
  if p_new.payment_id is not null then
    select * into v_pay$x$);

create or replace function app.membership_cancel(p_args jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_m      public.customer_memberships;
  v_prev   public.membership_entries;
  v_pay    public.payments;
  v_wallet uuid;
  v_back   numeric := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner cancels a sold package.', '42501');
  end if;
  select * into v_m from public.customer_memberships cm
  where cm.tenant_id = v_caller.tenant_id and cm.id = nullif(p_args ->> 'membership_id', '')::uuid;
  if v_m.id is null then
    perform app.jobs_fail('not_found', 'Membership not found.', 'P0002');
  end if;
  -- The order of every money change: the location, the customer's wallets, then the package itself. A visit
  -- or a payment from the balance at the same moment waits, or this one waits for it.
  perform app.money_lock_branch(v_m.branch_id);
  perform app.prepaid_lock(v_m.tenant_id, v_m.customer_id);
  select * into v_m from public.customer_memberships cm where cm.tenant_id = v_m.tenant_id and cm.id = v_m.id for update;
  select * into v_prev from public.membership_entries e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key;
  if v_prev.id is not null then
    if v_prev.membership_id <> v_m.id or v_prev.entry_kind <> 'cancelled' then
      perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
    end if;
    return jsonb_build_object('id', v_prev.id, 'repeated', true);
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  if v_m.cancelled_at is not null then
    perform app.jobs_fail('membership_cancelled', 'This sale is already cancelled.');
  end if;
  if exists (select 1 from public.payments p join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
             where p.tenant_id = v_m.tenant_id and p.customer_membership_id = v_m.id and (not m.is_active or m.is_locked)) then
    perform app.jobs_fail('membership_mode_off', 'A payment mode of this sale is switched off.');
  end if;

  perform set_config('app.membership_writer', 'on', true);
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, reason, request_key, created_by)
  values (v_m.tenant_id, v_m.branch_id, v_m.id, 'cancelled', v_m.visits, v_reason, v_key, v_caller.staff_id)
  returning * into v_prev;
  for v_pay in
    select p.* from public.payments p
    where p.tenant_id = v_m.tenant_id and p.customer_membership_id = v_m.id and p.kind = 'membership_sale'
    order by p.created_at, p.id
  loop
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                 collected_by_staff_id, is_desk_collection, corrects_payment_id, customer_membership_id,
                                 reason, business_date, request_key, created_by)
    values (v_pay.tenant_id, v_pay.branch_id, null, null, 'correction_minus', v_pay.payment_mode_id, v_pay.is_cash_like,
            v_pay.amount, v_pay.collected_by_staff_id, v_pay.is_desk_collection, v_pay.id, v_m.id, v_reason,
            app.money_open_date(v_pay.tenant_id, v_pay.branch_id), md5(v_key::text || ':' || v_pay.id::text)::uuid,
            v_caller.staff_id);
    v_back := v_back + v_pay.amount;
  end loop;
  perform set_config('app.membership_writer', '', true);

  if v_m.prepaid_amount is not null then
    select w.id into v_wallet from public.wallets w where w.tenant_id = v_m.tenant_id and w.customer_id = v_m.customer_id;
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount,
                                       customer_membership_id, reason, business_date, request_key, created_by)
    values (v_m.tenant_id, v_m.branch_id, v_wallet, v_m.customer_id, 'prepaid', 'prepaid_cancel', v_m.prepaid_amount, v_m.id,
            v_reason, app.money_open_date(v_m.tenant_id, v_m.branch_id), md5(v_key::text || ':balance')::uuid, v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_prev.id, 'given_back', v_back);
end;
$function$;
revoke all on function app.membership_cancel(jsonb) from public, anon, authenticated;

select pg_temp.swap('public.memberships_action(uuid,inet,text,jsonb)', $x$    when 'extend' then$x$,
  $x$    when 'cancel_sale' then v_out := app.membership_cancel(v);
    when 'extend' then$x$);

-- What the customer's page needs: that it was cancelled and why, whether it can be, and what goes back.
select pg_temp.swap('app.membership_json(public.customer_memberships)', $x$    'price', p_m.price_amount,$x$,
  $x$    'price', p_m.price_amount,
    'cancelled_at', p_m.cancelled_at,
    'cancel_reason', (select e.reason from public.membership_entries e where e.tenant_id = p_m.tenant_id
                      and e.membership_id = p_m.id and e.entry_kind = 'cancelled'),
    'is_unused', app.membership_is_unused(p_m),$x$);
-- The Owner gives the money back by hand, so the page also says how it was paid and where.
select pg_temp.swap('public.customer_memberships_read(uuid)', $x$      select jsonb_agg(app.membership_json(cm) order by$x$,
  $x$      select jsonb_agg(app.membership_json(cm) || case when app.is_owner() then jsonb_build_object(
          'branch', (select b.name from public.branches b where b.tenant_id = cm.tenant_id and b.id = cm.branch_id),
          'paid', coalesce((select jsonb_agg(jsonb_build_object('mode', m.name, 'amount', p.amount) order by p.created_at, p.id)
                            from public.payments p join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                            where p.tenant_id = cm.tenant_id and p.customer_membership_id = cm.id and p.kind = 'membership_sale'), '[]'::jsonb))
          else '{}'::jsonb end order by$x$);
select pg_temp.swap('public.customer_memberships_read(uuid)', $x$    'may_extend', coalesce(app.is_owner(), false),$x$,
  $x$    'may_extend', coalesce(app.is_owner(), false),
    'may_cancel', coalesce(app.is_owner(), false),$x$);

-- Who is a member now, and how many of a package were sold, without the cancelled ones.
select pg_temp.swap('public.customer_list_extras(uuid[])', $x$and cm.starts_on <= v_today and cm.ends_on >= v_today)$x$,
  $x$and cm.starts_on <= v_today and cm.ends_on >= v_today and cm.cancelled_at is null)$x$);
select pg_temp.swap('public.membership_packages_list()', $x$                        and cm.package_id = p.id))$x$,
  $x$                        and cm.package_id = p.id and cm.cancelled_at is null))$x$);

-- A cancelled sale counts less in what was sold, and stands among the day's corrections though it has no order.
select pg_temp.swap('public.report_month_statement(date,date,uuid,text)', $x$and p.kind = 'membership_sale'$x$, $x$and p.counts_as = 'membership_sale'$x$);
select pg_temp.swap('app.money_day_checklist(uuid,uuid,date)',
  $x$from public.payments p join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
          and p.kind in ('correction_plus', 'correction_minus', 'refund')$x$,
  $x$from public.payments p left join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
          and p.kind in ('correction_plus', 'correction_minus', 'refund')$x$);

select pg_temp.swap('app.money_day_checklist(uuid,uuid,date)',
  $x$jsonb_build_object('type', 'payment', 'kind', p.kind, 'amount', p.amount, 'job_number', j.job_number,$x$,
  $x$jsonb_build_object('type', 'payment', 'kind', p.kind, 'amount', p.amount, 'job_number', j.job_number,
                                  'package', (select k.name from public.customer_memberships cm
                                              join public.membership_packages k on k.tenant_id = cm.tenant_id and k.id = cm.package_id
                                              where cm.tenant_id = p.tenant_id and cm.id = p.customer_membership_id),$x$);

drop function pg_temp.swap(regprocedure, text, text);
