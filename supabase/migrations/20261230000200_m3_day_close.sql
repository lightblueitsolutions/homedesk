-- Day-end close (M3, DL-5721 to DL-5726; docs/bills-and-day-close.md; card TC-P22M3-04).
--
-- 1. The page shows every group of the day's figures: orders finished and not finished, billed, received per
--    way of paying, tips, handed over, still with each person, and what customers owe.
-- 2. Whoever closes confirms each group, or types what differs. The answers are kept with the close.
-- 3. Everyone still holding cash is told how much and where to hand it over. It stays on their Cash in hand
--    page until received. Branch managers and the owner get one line about every close.
-- 4. A day not closed by the company's set time (07:00 the next morning to begin with) is reported to branch
--    managers, to those who may close it, and to the owner.
--
-- Two columns are added, both with a safe default; no existing row changes its meaning.

alter table public.day_closes add column groups jsonb not null default '{}'::jsonb
  check (jsonb_typeof(groups) = 'object');
comment on column public.day_closes.groups is
  'DL-5721: per group of figures {ok, reason}: confirmed as shown, or what differed. Empty for days closed before this existed.';

alter table public.tenant_settings add column day_close_alert_at time not null default '07:00';
comment on column public.tenant_settings.day_close_alert_at is
  'DL-5726: local time the next morning after which a day that is not closed is reported.';

create or replace function app.money_day_groups() returns text[]
language sql immutable
set search_path = ''
as $$ select array['orders', 'billed', 'received', 'tips', 'handed_over', 'held', 'receivables'] $$;

-- A tip, or the correction of one: never part of what was received for bills (DL-768).
create or replace function app.money_is_tip(p_pay public.payments) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_pay.kind = 'tip'
      or (p_pay.corrects_payment_id is not null
          and exists (select 1 from public.payments o
                      where o.tenant_id = p_pay.tenant_id and o.id = p_pay.corrects_payment_id and o.kind = 'tip'))
$$;

-- Whether some of the cash a person (or outside driver) now holds was collected at this branch. The cash held
-- is their newest collections, as on every cash page. The amount shown is always the whole amount they hold.
create or replace function app.money_holds_from_branch(p_tenant_id uuid, p_staff_id uuid, p_driver_id uuid, p_branch_id uuid, p_in_hand numeric)
returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_running numeric := 0;
  v_row     record;
begin
  for v_row in
    select p.branch_id, p.signed_amount from public.payments p
    where p.tenant_id = p_tenant_id and p.is_cash_like and not p.is_desk_collection
      and ((p_staff_id is not null and p.collected_by_staff_id = p_staff_id)
           or (p_driver_id is not null and p.collected_by_external_driver_id = p_driver_id))
    order by p.created_at desc, p.id desc
  loop
    if v_row.branch_id = p_branch_id then
      return true;
    end if;
    v_running := v_running + v_row.signed_amount;
    exit when v_running >= p_in_hand;
  end loop;
  return false;
end;
$$;

-- A mark of the money on the page, so a close confirms what was really seen, for this branch and day. The lists
-- of orders and the overdue amounts move by themselves all day: they are taken as they are when the day closes.
create or replace function app.money_day_stamp(p_checklist jsonb) returns text
language sql immutable
set search_path = ''
as $$
  select md5(jsonb_build_object(
    'billed', p_checklist -> 'billed', 'received', p_checklist -> 'received', 'tips', p_checklist -> 'tips',
    'handed_over', p_checklist -> 'handed_over', 'receivables', p_checklist -> 'receivables',
    'give_back', p_checklist -> 'give_back', 'of', p_checklist -> 'of',
    'desk', p_checklist -> 'expected_desk_cash',
    'staff', (select jsonb_object_agg(x ->> 'staff_id', x -> 'amount') from jsonb_array_elements(p_checklist -> 'field_cash') x),
    'drivers', (select jsonb_object_agg(x ->> 'driver_id', x -> 'amount') from jsonb_array_elements(p_checklist -> 'driver_cash') x))::text)
$$;

-- What is kept with the close: everything shown, without the outside drivers' phone numbers.
create or replace function app.money_day_kept(p_checklist jsonb) returns jsonb
language sql immutable
set search_path = ''
as $$
  select p_checklist - 'window_from' - 'window_to' - 'of'
         || jsonb_build_object('driver_cash', coalesce((select jsonb_agg(x - 'mobile') from jsonb_array_elements(p_checklist -> 'driver_cash') x), '[]'))
$$;

-- Money received, from the list per way of paying: what a customer put on Pay Later, or paid with points or
-- prepaid credit, brings in no money that day.
create or replace function app.money_real_received(p_received jsonb) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum((x ->> 'amount')::numeric), 0)
  from jsonb_array_elements(p_received) x
  join public.payment_modes m on m.id = (x ->> 'mode_id')::uuid
  where m.base_key is null or m.base_key not in ('pay_later', 'loyalty_points', 'prepaid_balance')
$$;

-- What was still with a person at the last close of each branch and has not been received since. Never more
-- than they hold now.
create or replace function app.money_left_after_close(p_tenant_id uuid, p_staff_id uuid, p_in_hand numeric) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('branch', x.name, 'day', x.business_date, 'amount', x.amount) order by x.business_date, x.name), '[]')
  from (
    select b.name, d.business_date,
           least(p_in_hand, (h ->> 'amount')::numeric - coalesce((
             select sum(case when c.kind = 'reverse' then -c.amount else c.amount end) from public.cash_handovers c
             where c.tenant_id = p_tenant_id and c.from_staff_id = p_staff_id and c.created_at > d.created_at), 0)) as amount
    from public.branches b
    cross join lateral (select d.* from public.day_closes d where d.tenant_id = b.tenant_id and d.branch_id = b.id
                        order by d.business_date desc limit 1) d
    cross join lateral jsonb_array_elements(d.checklist -> 'field_cash') h
    where b.tenant_id = p_tenant_id and p_in_hand > 0 and h ->> 'staff_id' = p_staff_id::text) x
  where x.amount > 0
$$;

-- After a close: each person who still holds cash, then one line to the branch managers and the owner.
create or replace function app.money_day_closed_notices(p_close_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_close   public.day_closes;
  v_branch  text;
  v_reasons text;
  v_row     record;
  v_to      uuid;
begin
  select * into v_close from public.day_closes d where d.id = p_close_id;
  select b.name into v_branch from public.branches b where b.tenant_id = v_close.tenant_id and b.id = v_close.branch_id;
  for v_row in select (x ->> 'staff_id')::uuid as staff_id, x -> 'amount' as amount
               from jsonb_array_elements(v_close.checklist -> 'field_cash') x loop
    perform app.notify(v_close.tenant_id, v_row.staff_id, 'money.day_closed_cash_left',
                       jsonb_build_object('amount', v_row.amount, 'branch', v_branch, 'day', v_close.business_date),
                       'day_closes', v_close.id, '/field/cash');
  end loop;
  select string_agg(r, '; ') into v_reasons
  from (select v_close.difference_reason as r, 0 as n
        union all
        select v_close.groups -> g.name ->> 'reason', g.n from unnest(app.money_day_groups()) with ordinality g(name, n)
        order by n) s
  where r is not null;
  for v_to in
    select m from app.money_branch_managers(v_close.tenant_id, v_close.branch_id, 'money') m
    union
    select o from app.money_owner_ids(v_close.tenant_id) o
  loop
    perform app.notify(v_close.tenant_id, v_to, 'money.day_closed',
                       jsonb_build_object('branch', v_branch, 'day', v_close.business_date,
                                          'received', app.money_real_received(v_close.checklist -> 'received'),
                                          'held', (select coalesce(sum((x ->> 'amount')::numeric), 0)
                                                   from jsonb_array_elements((v_close.checklist -> 'field_cash') || (v_close.checklist -> 'driver_cash')) x),
                                          'difference', v_close.difference_amount, 'reason', coalesce(v_reasons, '')),
                       'day_closes', v_close.id, '/money/close');
  end loop;
end;
$$;

-- When the "day not closed" alert goes out (DL-5726). The Owner sets it, like the other rules of the day.
create or replace function app.money_set_day_close_alert(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_at time;
begin
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change this.', '42501');
  end if;
  begin
    v_at := date_trunc('minute', (p ->> 'at')::time)::time;
  exception when others then
    v_at := null;
  end;
  if v_at is null then
    perform app.jobs_fail('value_invalid', 'Give a time of day.', '22023');
  end if;
  update public.tenant_settings set day_close_alert_at = v_at where tenant_id = app.current_tenant_id();
  return jsonb_build_object('at', to_char(v_at, 'HH24:MI'));
end;
$$;
revoke execute on function app.money_set_day_close_alert(jsonb) from public, anon, authenticated;
grant execute on function app.money_set_day_close_alert(jsonb) to service_role;
create or replace function public.money_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'add_invoice_row' then v_out := app.money_add_invoice_row(v);
    when 'correct_invoice_row' then v_out := app.money_correct_invoice_row(v);
    when 'set_invoice_number' then v_out := app.money_set_invoice_number(v);
    when 'mark_no_invoice' then v_out := app.money_mark_no_invoice(v);
    when 'set_delivery_fee' then v_out := app.money_set_delivery_fee(v);
    when 'record_payment' then v_out := app.money_record_payment(v);
    when 'correct_payment' then v_out := app.money_correct_payment(v);
    when 'start_handover' then v_out := app.money_start_handover(v);
    when 'confirm_handover' then v_out := app.money_confirm_handover(v);
    when 'cancel_handover' then v_out := app.money_cancel_handover(v);
    when 'record_driver_handover' then v_out := app.money_record_driver_handover(v);
    when 'reverse_handover' then v_out := app.money_reverse_handover(v);
    when 'close_day' then v_out := app.money_close_day(v);
    when 'override_driver_limit' then v_out := app.money_override_driver_limit(v);
    when 'set_payment_choice' then v_out := app.money_set_payment_choice(v);
    when 'complete_and_collect' then v_out := app.money_complete_and_collect(v);
    when 'set_day_close_alert' then v_out := app.money_set_day_close_alert(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown money action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id or number from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$function$;

revoke execute on function app.money_day_groups(), app.money_is_tip(public.payments), app.money_day_stamp(jsonb), app.money_day_kept(jsonb)
  from public, anon, authenticated;
grant execute on function app.money_day_groups(), app.money_is_tip(public.payments), app.money_day_stamp(jsonb), app.money_day_kept(jsonb)
  to service_role;
revoke execute on function app.money_holds_from_branch(uuid, uuid, uuid, uuid, numeric), app.money_real_received(jsonb),
  app.money_left_after_close(uuid, uuid, numeric), app.money_day_closed_notices(uuid) from public, anon, authenticated;
grant execute on function app.money_holds_from_branch(uuid, uuid, uuid, uuid, numeric), app.money_real_received(jsonb),
  app.money_left_after_close(uuid, uuid, numeric), app.money_day_closed_notices(uuid) to service_role;

create or replace function app.money_day_checklist(p_tenant_id uuid, p_branch_id uuid, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tz      text;
  v_from    timestamptz;
  v_to      timestamptz;
  v_out     jsonb;
  v_since   timestamptz;
  v_uneven  jsonb;
  v_before  jsonb;
begin
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  v_from := (p_day::timestamp) at time zone v_tz;
  v_to := ((p_day + 1)::timestamp) at time zone v_tz;
  -- Orders finished late in the evening, after the day before was closed, belong to this day.
  -- One that was being finished in the moment of that close may be on neither list: the ten minutes before it
  -- are looked at again, without the orders that close already has.
  select least(v_from, d.created_at - case when d.checklist ? 'finished' then interval '10 minutes' else interval '0' end),
         d.checklist -> 'finished'
    into v_since, v_before
  from public.day_closes d
  where d.tenant_id = p_tenant_id and d.branch_id = p_branch_id and d.business_date = p_day - 1;
  v_since := coalesce(v_since, v_from);
  select jsonb_build_object(
    'due_count', count(*) filter (where b.balance > 0),
    'due_amount', coalesce(sum(b.balance) filter (where b.balance > 0), 0),
    'give_back', coalesce(jsonb_agg(jsonb_build_object('id', b.job_id, 'job_number', b.job_number, 'amount', b.money_back,
                                                       'other', b.other_back)
                                    order by b.job_number) filter (where b.balance < 0), '[]'))
    into v_uneven
  from app.money_open_balances(p_tenant_id, p_branch_id) b;
  select jsonb_build_object(
    -- What was done and what was not (DL-5721). "Not finished" is every confirmed order that is out, or was
    -- asked for by this day and not put off to a later one.
    'finished', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at >= v_since and j.completed_at < v_to
        and j.cancelled_at is null
        and not coalesce(v_before @> jsonb_build_array(jsonb_build_object('id', j.id)), false)), '[]'),
    'unfinished', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'stage', s.name) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and not j.is_pending_lead
        and (s.tag in ('dispatched', 'in_progress')
             or (j.requested_on <= p_day and not j.is_deferred))), '[]'),
    -- What was written on bills this day, with corrections. A later cancellation never rewrites a day; how much
    -- of it is cancelled by now is shown beside it.
    'billed', jsonb_build_object(
      'invoices', coalesce((
        select sum(r.amount) from public.invoice_rows r
        where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.business_date = p_day), 0),
      'cancelled', coalesce((
        select sum(r.amount) from public.invoice_rows r
        join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id and j.cancelled_at is not null
        where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.business_date = p_day), 0),
      -- The delivery fee and the urgent surcharge are replaced, not added to: the day counts by how much they moved.
      'delivery_fees', coalesce((
        select sum(f.amount - coalesce((select e.amount from public.delivery_fees e
                                        where e.tenant_id = f.tenant_id and e.bill_id = f.bill_id
                                          and (e.created_at, e.id) < (f.created_at, f.id)
                                        order by e.created_at desc, e.id desc limit 1), 0))
        from public.delivery_fees f
        where f.tenant_id = p_tenant_id and f.branch_id = p_branch_id and f.business_date = p_day), 0),
      'surcharges', coalesce((
        select sum(u.amount - coalesce((select e.amount from public.urgent_surcharges e
                                        where e.tenant_id = u.tenant_id and e.job_id = u.job_id
                                          and (e.created_at, e.id) < (u.created_at, u.id)
                                        order by e.created_at desc, e.id desc limit 1), 0))
        from public.urgent_surcharges u
        where u.tenant_id = p_tenant_id and u.branch_id = p_branch_id and u.business_date = p_day), 0)),
    'received', coalesce((
      select jsonb_agg(jsonb_build_object('mode_id', x.id, 'name', x.name, 'amount', x.amount) order by x.sort_order, x.name)
      from (select m.id, m.name, m.sort_order, sum(p.signed_amount) as amount
            from public.payments p join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
              and not app.money_is_tip(p)
            group by m.id, m.name, m.sort_order) x), '[]'),
    'tips', coalesce((
      select sum(p.signed_amount) from public.payments p
      where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day and app.money_is_tip(p)), 0),
    'handed_over', coalesce((
      select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
      where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.business_date = p_day), 0),
    'receivables', jsonb_build_object('count', v_uneven -> 'due_count', 'amount', v_uneven -> 'due_amount'),
    'give_back', v_uneven -> 'give_back',
    'in_progress', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and s.tag = 'in_progress'), '[]'),
    -- Every order that has left with someone and is not finished: sent out, or being done now.
    'out_with_staff', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'person_name', coalesce(
                         (select sp.full_name from public.staff_profiles sp
                          where sp.tenant_id = j.tenant_id and sp.id = j.driver_staff_id),
                         (select d.name from public.external_drivers d
                          where d.tenant_id = j.tenant_id and d.id = j.external_driver_id),
                         (select sp.full_name from public.job_assignments a
                          join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
                          where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
                            and a.assignment_role = 'assigned' order by a.id limit 1))) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and not j.is_pending_lead and s.tag in ('dispatched', 'in_progress')), '[]'),
    'number_pending', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and j.is_number_pending), '[]'),
    'field_cash', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'amount', c.cash_in_hand_amount,
                                          'overdue_amount', c.overdue_amount) order by sp.full_name)
      from (select distinct p.collected_by_staff_id as staff_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null) x
      join public.staff_profiles sp on sp.tenant_id = p_tenant_id and sp.id = x.staff_id
      cross join lateral app.money_staff_cash(p_tenant_id, x.staff_id) c
      where c.cash_in_hand_amount > 0
        and app.money_holds_from_branch(p_tenant_id, x.staff_id, null, p_branch_id, c.cash_in_hand_amount)), '[]'),
    'driver_cash', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', x.driver_id, 'name', d.name, 'mobile', d.phone,
                                          'amount', app.money_driver_cash(p_tenant_id, x.driver_id)) order by d.name)
      from (select distinct p.collected_by_external_driver_id as driver_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.collected_by_external_driver_id is not null) x
      join public.external_drivers d on d.tenant_id = p_tenant_id and d.id = x.driver_id
      where app.money_driver_cash(p_tenant_id, x.driver_id) > 0
        and app.money_holds_from_branch(p_tenant_id, null, x.driver_id, p_branch_id, app.money_driver_cash(p_tenant_id, x.driver_id))), '[]'),
    'corrections', coalesce((
      select jsonb_agg(c order by c ->> 'at')
      from (
        select jsonb_build_object('type', 'payment', 'kind', p.kind, 'amount', p.amount, 'job_number', j.job_number,
                                  'at', p.created_at) as c
        from public.payments p join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
          and p.kind in ('correction_plus', 'correction_minus', 'refund')
        union all
        select jsonb_build_object('type', 'invoice_row', 'kind', 'correction', 'amount', r.amount, 'job_number', j.job_number,
                                  'at', r.created_at)
        from public.invoice_rows r join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
        where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.business_date = p_day and r.row_kind = 'correction'
        union all
        select jsonb_build_object('type', 'handover', 'kind', 'reverse', 'amount', h.amount, 'job_number', null, 'at', h.created_at)
        from public.cash_handovers h
        where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.business_date = p_day and h.kind = 'reverse'
      ) s), '[]'),
    'expected_desk_cash', app.money_expected_desk_cash(p_tenant_id, p_branch_id, p_day),
    'window_from', v_from, 'window_to', v_to
  ) into v_out;
  v_out := v_out || jsonb_build_object('of', jsonb_build_array(p_branch_id, p_day));
  return v_out || jsonb_build_object('figures', app.money_day_stamp(v_out));
end;
$function$;

create or replace function app.money_close_day(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_branch    uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_day       date;
  v_counted   numeric;
  v_expected  numeric;
  v_reason    text := app.money_text(p_args ->> 'difference_reason', 300);
  v_checklist jsonb;
  v_prev      jsonb;
  v_id        uuid;
  v_groups    jsonb := '{}';
  v_group     jsonb;
  v_name      text;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('day_closes', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch)
     or not app.money_can_close(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot close the day at this branch.', '42501');
  end if;
  if coalesce(p_args ->> 'business_date', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    perform app.jobs_fail('date_invalid', 'Choose the day to close.');
  end if;
  v_day := (p_args ->> 'business_date')::date;
  -- Everything new of this branch waits while the day closes, so nothing slips into a closed day.
  perform app.money_lock_branch(v_branch, true);
  if exists (select 1 from public.day_closes d where d.tenant_id = v_caller.tenant_id and d.branch_id = v_branch
                                                 and d.business_date = v_day) then
    perform app.jobs_fail('day_closed', 'This day is already closed.');
  end if;
  -- Never a day still to come: after today is closed the open day is tomorrow, but tomorrow can
  -- only be closed once it has started (review of PR 15, B1). Closes are for ever.
  if v_day > app.money_open_date(v_caller.tenant_id, v_branch) or v_day > app.tenant_today(v_caller.tenant_id) then
    perform app.jobs_fail('day_not_started', 'This day has not started yet.');
  end if;
  -- Not a day long before the branch had money: up to 31 days back (missed closes), or any day on
  -- or after the branch's first money row (re-review of PR 15, N8). Keeps "recent closes" clean.
  if v_day < least(coalesce(app.money_first_day(v_caller.tenant_id, v_branch), app.tenant_today(v_caller.tenant_id)),
                   app.tenant_today(v_caller.tenant_id) - 31) then
    perform app.jobs_fail('day_too_early', 'This day is before the branch had any money.');
  end if;
  if p_args ->> 'counted_amount' = '0' or p_args ->> 'counted_amount' ~ '^0(\.0{1,2})?$' then
    v_counted := 0;
  else
    v_counted := app.money_amount(p_args ->> 'counted_amount');
  end if;
  v_checklist := app.money_day_checklist(v_caller.tenant_id, v_branch, v_day);
  -- DL-5721: every group of figures is confirmed, or a reason says what differs.
  foreach v_name in array app.money_day_groups() loop
    v_group := p_args -> 'groups' -> v_name;
    if v_group is null or jsonb_typeof(v_group -> 'ok') is distinct from 'boolean' then
      perform app.jobs_fail('confirm_groups', 'Confirm every group of figures, or say what differs.');
    end if;
    if (v_group ->> 'ok')::boolean then
      v_groups := v_groups || jsonb_build_object(v_name, jsonb_build_object('ok', true));
    else
      if app.money_text(v_group ->> 'reason', 300) is null then
        perform app.jobs_fail('difference_reason_required', 'Type the reason for each group that differs.');
      end if;
      v_groups := v_groups || jsonb_build_object(v_name, jsonb_build_object('ok', false, 'reason', app.money_text(v_group ->> 'reason', 300)));
    end if;
  end loop;
  v_expected := (v_checklist ->> 'expected_desk_cash')::numeric;
  if v_counted <> v_expected and v_reason is null then
    perform app.jobs_fail('difference_reason_required', 'The cash counted differs from what is expected: give the reason.');
  end if;
  -- What was confirmed must still be what is there. Last, so a missing reason is asked for first.
  if p_args ->> 'figures' is distinct from v_checklist ->> 'figures' then
    perform app.jobs_fail('figures_changed', 'The figures have changed since you opened the page. Look at them again.');
  end if;
  insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount,
                                 difference_reason, checklist, groups, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_day, v_expected, v_counted, case when v_counted <> v_expected then v_reason end,
          app.money_day_kept(v_checklist), v_groups, v_key, v_caller.staff_id)
  returning id into v_id;
  perform app.money_day_closed_notices(v_id);
  return jsonb_build_object('id', v_id, 'difference_amount', v_counted - v_expected);
end;
$function$;

create or replace function public.money_day_close_preview(p_branch_id uuid, p_day date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_day    date;
  v_close  public.day_closes;
begin
  if v_tenant is null or p_branch_id is null or not app.money_can_close(p_branch_id) then
    return null;
  end if;
  v_day := coalesce(p_day, app.money_open_date(v_tenant, p_branch_id));
  select * into v_close from public.day_closes d where d.tenant_id = v_tenant and d.branch_id = p_branch_id
                                                  and d.business_date = v_day;
  return jsonb_build_object(
    'branch_id', p_branch_id, 'day', v_day, 'open_day', app.money_open_date(v_tenant, p_branch_id),
    'today', app.tenant_today(v_tenant),
    'closed', case when v_close.id is null then null else jsonb_build_object(
      'at', v_close.created_at, 'by', (select s.full_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_close.created_by),
      'expected', v_close.expected_desk_cash_amount, 'counted', v_close.counted_desk_cash_amount,
      'difference', v_close.difference_amount, 'reason', v_close.difference_reason,
      'groups', v_close.groups) end,
    'checklist', case when v_close.id is null then app.money_day_checklist(v_tenant, p_branch_id, v_day) else v_close.checklist end,
    'recent_closes', coalesce((select jsonb_agg(jsonb_build_object('day', d.business_date, 'difference', d.difference_amount)
                                                order by d.business_date desc)
                               from (select * from public.day_closes d where d.tenant_id = v_tenant and d.branch_id = p_branch_id
                                     order by d.business_date desc limit 7) d), '[]')
  );
end;
$function$;

create or replace function public.money_my_cash()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_cash    record;
  v_hours   integer;
begin
  if v_me is null then
    return null;
  end if;
  select * into v_cash from app.money_staff_cash(v_tenant, v_me);
  select ts.cash_overdue_after_hours into v_hours from public.tenant_settings ts where ts.tenant_id = v_tenant;
  return jsonb_build_object(
    'cash_in_hand', v_cash.cash_in_hand_amount,
    'overdue', v_cash.overdue_amount,
    'oldest_collected_at', v_cash.oldest_collected_at,
    'overdue_after_hours', v_hours,
    'held', app.money_held_payments(v_tenant, v_me, null, v_cash.cash_in_hand_amount),
    'waiting', (select jsonb_build_object('attempt_id', a.id, 'counted_amount', a.counted_amount,
                                          'expected_amount', a.expected_amount, 'expires_at', a.expires_at,
                                          'wrong_tries', a.wrong_tries, 'desk_name', s.full_name, 'branch_name', b.name)
                from public.cash_handover_attempts a
                join public.staff_profiles s on s.tenant_id = a.tenant_id and s.id = a.received_by_staff_id
                join public.branches b on b.tenant_id = a.tenant_id and b.id = a.branch_id
                where a.tenant_id = v_tenant and a.from_staff_id = v_me and a.status = 'waiting' and a.expires_at > now()),
    'recent', coalesce((select jsonb_agg(x order by x ->> 'at' desc) from (
                          select jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount, 'at', h.created_at,
                                                    'to_name', s.full_name) as x
                          from public.cash_handovers h
                          join public.staff_profiles s on s.tenant_id = h.tenant_id and s.id = h.received_by_staff_id
                          where h.tenant_id = v_tenant and h.from_staff_id = v_me
                          order by h.created_at desc limit 10) r), '[]'),
    -- DL-5724: what was still with this person when a day was closed stays here until the desk has received it.
    'day_closed', app.money_left_after_close(v_tenant, v_me, v_cash.cash_in_hand_amount),
    'server_time', now()
  );
end;
$function$;

create or replace function app.run_money_reminders(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_count   integer := 0;
  v_row     record;
  v_rcpt    uuid;
  v_day     date;
begin
  -- Cash overdue.
  for v_row in
    select x.tenant_id, x.staff_id, c.overdue_amount, sp.full_name,
           (p_now at time zone ts.time_zone)::date as local_day
    from (select distinct p.tenant_id, p.collected_by_staff_id as staff_id from public.payments p
          where p.is_cash_like and not p.is_desk_collection and p.collected_by_staff_id is not null) x
    join public.tenant_settings ts on ts.tenant_id = x.tenant_id
    join public.staff_profiles sp on sp.tenant_id = x.tenant_id and sp.id = x.staff_id
    cross join lateral app.money_staff_cash(x.tenant_id, x.staff_id, p_now) c
    where c.overdue_amount > 0
  loop
    for v_rcpt in
      select v_row.staff_id
      union
      select m from public.staff_branches sb
      cross join lateral app.money_branch_managers(v_row.tenant_id, sb.branch_id, 'money') m
      where sb.tenant_id = v_row.tenant_id and sb.staff_id = v_row.staff_id and sb.is_active
      union
      select w from public.staff_branches sb
      cross join lateral app.branch_staff_with(v_row.tenant_id, sb.branch_id, 'money.view_all_cash') w
      where sb.tenant_id = v_row.tenant_id and sb.staff_id = v_row.staff_id and sb.is_active
      union
      select o from public.staff_branches sb
      cross join lateral app.owners_instead(v_row.tenant_id, sb.branch_id, 'money') o
      where sb.tenant_id = v_row.tenant_id and sb.staff_id = v_row.staff_id and sb.is_active
        and not exists (select 1 from app.money_branch_managers(v_row.tenant_id, sb.branch_id, 'money') m where m <> v_row.staff_id)
        and not exists (select 1 from app.branch_staff_with(v_row.tenant_id, sb.branch_id, 'money.view_all_cash') w where w <> v_row.staff_id)
    loop
      insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on)
      values (v_row.tenant_id, 'cash_overdue', v_row.staff_id, v_rcpt, v_row.local_day)
      on conflict do nothing;
      if found then
        perform app.notify(v_row.tenant_id, v_rcpt, 'money.cash_overdue',
                           jsonb_build_object('name', v_row.full_name, 'amount', v_row.overdue_amount),
                           'staff_profiles', v_row.staff_id,
                           case when v_rcpt = v_row.staff_id then '/field/cash' else '/money/cash' end);
        v_count := v_count + 1;
      end if;
    end loop;
  end loop;

  -- Day not closed (DL-5726): from the company's set time on the next day, for branches that had money that day.
  -- Going back by the set time first gives every time of day a full day in which the alert can go out.
  for v_row in
    select b.tenant_id, b.id as branch_id, b.name, ((p_now at time zone ts.time_zone) - ts.day_close_alert_at)::date - 1 as day
    from public.branches b
    join public.tenant_settings ts on ts.tenant_id = b.tenant_id
    where b.is_active
  loop
    v_day := v_row.day;
    continue when exists (select 1 from public.day_closes d where d.tenant_id = v_row.tenant_id
                                                            and d.branch_id = v_row.branch_id and d.business_date = v_day);
    continue when not (exists (select 1 from public.payments p where p.tenant_id = v_row.tenant_id
                                                               and p.branch_id = v_row.branch_id and p.business_date = v_day)
                       or exists (select 1 from public.cash_handovers h where h.tenant_id = v_row.tenant_id
                                                                     and h.branch_id = v_row.branch_id and h.business_date = v_day)
                       or exists (select 1 from public.invoice_rows r where r.tenant_id = v_row.tenant_id and r.branch_id = v_row.branch_id
                                                                        and r.business_date = v_day and r.amount <> 0)
                       or exists (select 1 from public.delivery_fees f where f.tenant_id = v_row.tenant_id and f.branch_id = v_row.branch_id
                                                                         and f.business_date = v_day and f.amount <> 0));
    for v_rcpt in
      select m from app.money_branch_managers(v_row.tenant_id, v_row.branch_id, 'money') m
      union
      select w from app.money_closing_staff(v_row.tenant_id, v_row.branch_id) w
      union
      select o from app.money_owner_ids(v_row.tenant_id) o
      union
      select o from app.owners_instead(v_row.tenant_id, v_row.branch_id, 'money') o
      where not exists (select 1 from app.money_branch_managers(v_row.tenant_id, v_row.branch_id, 'money'))
        and not exists (select 1 from app.branch_staff_with(v_row.tenant_id, v_row.branch_id, 'money.close_day'))
    loop
      insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on)
      values (v_row.tenant_id, 'day_not_closed', v_row.branch_id, v_rcpt, v_day)
      on conflict do nothing;
      if found then
        perform app.notify(v_row.tenant_id, v_rcpt, 'money.day_not_closed',
                           jsonb_build_object('branch', v_row.name, 'day', v_day),
                           'branches', v_row.branch_id, '/money/close');
        v_count := v_count + 1;
      end if;
    end loop;
  end loop;
  return v_count;
end;
$function$;
