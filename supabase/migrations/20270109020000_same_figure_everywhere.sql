-- The same figure everywhere (DL-6044, card TC-P22M13-12). Only what is read changes.

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void
language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception 'The text to replace in % is not there exactly once.', p_function;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- An order that is owed for stands at its own location only. Pay Later that was paid off somewhere else, and the
-- correction of that, belong to the customer's account and not to the order's bill (DL-703). The same for a tip.
select pg_temp.swap(p_function => 'app.money_open_balances(uuid, uuid)',
  p_from => $x$(p.corrects_payment_id is not null or p.kind = 'refund')$x$,
  -- The first condition is the index's own, so that the payments need not all be read.
  p_to => $x$(p.corrects_payment_id is not null or p.kind = 'refund') and (p.kind = 'refund' or exists (
        select 1 from public.payments o
        where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id and o.kind not in ('pay_later_settlement', 'tip')))$x$);

-- A customer's Pay Later page shows Pay Later. The prepaid balance has a page of its own, and pays no debt.
select pg_temp.swap(p_function => 'public.pay_later_customer(uuid)',
  p_from => $x$where e.tenant_id = v_tenant and e.customer_id = any (v_family)$x$,
  p_to => $x$where e.tenant_id = v_tenant and e.customer_id = any (v_family) and e.bucket = 'pay_later'$x$);
select pg_temp.swap(p_function => 'public.pay_later_customer(uuid)',
  p_from => $x$and m.base_key is distinct from 'loyalty_points'$x$,
  p_to => $x$and m.base_key is distinct from 'loyalty_points'
                         and m.base_key is distinct from 'prepaid_balance'$x$);

-- Points are earned on what was not paid with points. An advance that was turned into points was given back, not paid.
select pg_temp.swap(p_function => 'app.points_earn_base(public.jobs, numeric)',
  p_from => $x$  select coalesce(sum(p.signed_amount), 0) into v_pts_paid
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and m.base_key = 'loyalty_points';$x$,
  p_to => $x$  v_pts_paid := app.points_paid_on_bill(p_job.tenant_id, v_bill);$x$);

-- The dashboard and the Pay Later report name the oldest unpaid day as the Pay Later list does (DL-5709): a correction
-- or a cancellation lowers its own order, then what was paid off or written off settles the oldest orders first.
-- Customers with merged records, or with a received payment corrected later, are followed one by one.
create or replace function app.fig_pay_later(p_tenant_id uuid)
returns table (customer_id uuid, balance numeric, oldest_unpaid timestamptz, limit_amount numeric, last_reminder_at timestamptz)
language sql
stable security definer
set search_path to ''
as $function$
  with w as (
    select w.customer_id, w.pay_later_balance_amount, w.pay_later_limit_amount, w.last_reminder_at
    from public.wallets w
    join public.customers c on c.tenant_id = w.tenant_id and c.id = w.customer_id and c.status = 'active'
    where w.tenant_id = p_tenant_id and w.pay_later_balance_amount > 0
  ),
  alone as (
    select w.customer_id as root from w join public.customers c on c.tenant_id = p_tenant_id and c.merged_into_customer_id = w.customer_id
    union
    select w.customer_id from w join public.wallet_entries x on x.tenant_id = p_tenant_id and x.customer_id = w.customer_id
      and x.bucket = 'pay_later' and x.entry_kind = 'correction_plus'
    union
    select w.customer_id from w join public.wallet_entries x on x.tenant_id = p_tenant_id and x.customer_id = w.customer_id
      and x.bucket = 'pay_later' and x.entry_kind = 'correction_minus'
    join public.payments k on k.tenant_id = p_tenant_id and k.id = x.payment_id
    join public.payments s on s.tenant_id = p_tenant_id and s.id = k.corrects_payment_id and s.kind = 'pay_later_settlement'
  ),
  e as (
    select x.customer_id as root, x.entry_kind, x.amount, x.created_at, x.id, x.payment_id
    from w join public.wallet_entries x on x.tenant_id = p_tenant_id and x.customer_id = w.customer_id and x.bucket = 'pay_later'
    where w.customer_id not in (select a.root from alone a)
  ),
  corrected as (
    select c.corrects_payment_id as payment_id, sum(e.amount) as amount
    from e join public.payments c on c.tenant_id = p_tenant_id and c.id = e.payment_id
    where e.entry_kind in ('cancel_reversal', 'correction_minus')
    group by c.corrects_payment_id
  ),
  paid as (
    select e.root, sum(e.amount) as paid from e where e.entry_kind in ('settlement', 'write_off') group by e.root
  ),
  runs as (
    select e.root, e.created_at, sum(e.amount - coalesce(k.amount, 0)) over (partition by e.root order by e.created_at, e.id) as running
    from e left join corrected k on k.payment_id = e.payment_id
    where e.entry_kind = 'charge'
  ),
  oldest as (
    select r.root, min(r.created_at) as at from runs r left join paid p on p.root = r.root
    where r.running > coalesce(p.paid, 0) group by r.root
    union all
    select a.root, o.oldest_at from alone a cross join lateral app.pay_later_oldest_unpaid(p_tenant_id, a.root) o
  )
  select w.customer_id, w.pay_later_balance_amount, o.at,
         coalesce(w.pay_later_limit_amount, (select ts.pay_later_default_limit_amount from public.tenant_settings ts where ts.tenant_id = p_tenant_id), 0),
         w.last_reminder_at
  from w left join oldest o on o.root = w.customer_id
$function$;

drop function pg_temp.swap(regprocedure, text, text);
