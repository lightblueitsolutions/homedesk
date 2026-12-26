-- M6: the month-end statement of one location (DL-6020 to DL-6023), a report with its own figures in
-- the report list, so who may open it, one location at a time, and the file follow the reports' rules.
-- Changes no existing row.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'month-end statement: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

alter table public.tenant_settings add column is_month_left_shown boolean not null default true;
comment on column public.tenant_settings.is_month_left_shown is 'The month-end statement ends with what is left before rent and salaries.';

-- Days with money that nobody closed. The morning briefing asks for the 31 days before its day.
create function app.money_days_open(p_tenant_id uuid, p_branch_ids uuid[], p_from date, p_to date)
returns table (branch_id uuid, business_date date)
language sql stable security definer
set search_path = ''
as $$
  select x.branch_id, x.business_date
  from (select p.branch_id, p.business_date from public.payments p
        where p.tenant_id = p_tenant_id and p.branch_id = any (p_branch_ids) and p.business_date between p_from and p_to
        union
        select h.branch_id, h.business_date from public.cash_handovers h
        where h.tenant_id = p_tenant_id and h.branch_id = any (p_branch_ids) and h.business_date between p_from and p_to) x
  where not exists (select 1 from public.day_closes d where d.tenant_id = p_tenant_id and d.branch_id = x.branch_id and d.business_date = x.business_date)
$$;
create or replace function app.briefing_days_open(p_tenant_id uuid, p_branch_ids uuid[], p_day date)
returns table (branch_id uuid, business_date date)
language sql stable security definer
set search_path = ''
as $$ select d.branch_id, d.business_date from app.money_days_open(p_tenant_id, p_branch_ids, p_day - 31, p_day - 1) d $$;

-- Every figure is the one of the report, or the day-end close, that it stands for.
create function public.report_month_statement(p_from date default null, p_to date default null, p_branch_id uuid default null, p_type_label text default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_payload_ids('month_statement', p_branch_id, p_type_label);
  v_set     public.tenant_settings;
  v_today   date;
  v_from    date := p_from;
  v_to      date := p_to;
  v_day     record;
  v_out     jsonb;
  v_modes   jsonb;
  v_points  numeric;
  v_inc     jsonb;
  v_pay     jsonb;
  v_later   jsonb;
  v_sold    numeric;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select * into v_set from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_today := (now() at time zone v_set.time_zone)::date;
  v_to := coalesce(v_to, (date_trunc('month', v_today) + interval '1 month')::date - 1);
  v_from := coalesce(v_from, date_trunc('month', v_to)::date);
  -- As the other reports: no turned-around days, no more than five years, nothing before the year 2000.
  if v_from > v_to or v_from < date '2000-01-01' or not isfinite(v_to) or v_to > v_from + 1830 then
    return null;
  end if;

  select coalesce(sum(f.delivery_fees), 0) as fees, coalesce(sum(f.surcharges), 0) as surcharges, coalesce(sum(f.received), 0) as received,
         coalesce(sum(f.money_in), 0) as money_in, coalesce(sum(f.received_cash), 0) as cash, coalesce(sum(f.tips), 0) as tips,
         coalesce(sum(f.refunds), 0) as refunds, coalesce(sum(f.corrections), 0) as corrections, coalesce(sum(f.handed_over), 0) as handed_over,
         coalesce(sum(f.billed), 0) as billed
    into v_day
  from app.money_day_figures(v_tenant, v_scope, v_from, v_to) f;

  -- What was billed, by workspace, as it was written; and how much of it is on orders cancelled by now.
  select jsonb_build_object(
           'written', coalesce(sum(w.written), 0), 'corrections', coalesce(sum(w.corrections), 0), 'cancelled', coalesce(sum(w.cancelled), 0),
           'delivery_fees', v_day.fees, 'surcharges', v_day.surcharges, 'total', v_day.billed + v_day.fees + v_day.surcharges,
           'workspaces', coalesce(jsonb_agg(jsonb_build_object('name', w.name, 'written', w.written, 'corrections', w.corrections, 'total', w.written + w.corrections)
                                            order by w.sort_order, w.name, w.id), '[]'::jsonb))
    into v_out
  from (select s.id, s.display_name as name, s.sort_order,
               coalesce(sum(r.amount) filter (where r.row_kind <> 'correction'), 0) as written,
               coalesce(sum(r.amount) filter (where r.row_kind = 'correction'), 0) as corrections,
               coalesce(sum(r.amount) filter (where j.cancelled_at is not null), 0) as cancelled
        from public.invoice_rows r
        join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
        join public.workspaces s on s.tenant_id = j.tenant_id and s.id = j.workspace_id
        where r.tenant_id = v_tenant and r.branch_id = any (v_scope) and r.business_date between v_from and v_to
        group by s.id) w;

  select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'key', m.base_key, 'collected', x.received - x.refunds - x.corrections, 'refunds', x.refunds,
                                               'corrections', x.corrections, 'total', x.received, 'is_money', m.base_key is null or m.base_key not in ('pay_later', 'loyalty_points', 'prepaid_balance'))
                            order by m.sort_order, m.name, m.id), '[]'::jsonb),
         coalesce(sum(x.received) filter (where m.base_key = 'loyalty_points'), 0)
    into v_modes, v_points
  from (select p.payment_mode_id, sum(p.received_amount) as received, sum(p.refund_amount) as refunds, sum(p.correction_amount) as corrections
        from app.fig_payments p
        where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to and p.counts_as <> 'tip'
        group by p.payment_mode_id) x
  join public.payment_modes m on m.tenant_id = v_tenant and m.id = x.payment_mode_id;

  -- Memberships and prepaid balance that were sold: received without any bill.
  select coalesce(sum(p.received_amount), 0) into v_sold
  from app.fig_payments p
  where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to and p.kind = 'membership_sale';

  if app.can_read_wallets() then
    select jsonb_build_object(
             'charged', coalesce(sum(e.amount) filter (where e.entry_kind = 'charge'), 0),
             'paid_back', coalesce(sum(e.amount) filter (where e.entry_kind = 'settlement'), 0),
             'written_off', coalesce(sum(e.amount) filter (where e.entry_kind = 'write_off'), 0),
             'other', coalesce(sum(e.signed_amount) filter (where e.entry_kind not in ('charge', 'settlement', 'write_off')), 0),
             'change', coalesce(sum(e.signed_amount), 0))
      into v_later
    from public.wallet_entries e
    where e.tenant_id = v_tenant and e.branch_id = any (v_scope) and e.bucket = 'pay_later' and e.business_date between v_from and v_to;
  end if;

  -- Staff pay only for who may see it at every location in the answer.
  if v_scope <@ app.report_branch_ids('incentives') then
    select jsonb_build_object('earned', coalesce(sum(l.amount), 0), 'settled', coalesce(sum(l.amount) filter (where l.status = 'settled'), 0),
             'promoters', (select coalesce(sum(p.amount), 0) from public.promoter_pay_lines p
                           where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.earned_on between v_from and v_to and p.status <> 'rejected'))
      into v_inc
    from public.incentive_lines l
    where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.earned_on between v_from and v_to and l.status <> 'rejected';
  end if;
  if v_scope <@ app.report_branch_ids('driver_payouts') then
    select jsonb_build_object('pay', coalesce(sum(d.payable - d.tips), 0), 'tips', coalesce(sum(d.tips), 0), 'settled', coalesce(sum(d.payable - d.tips) filter (where d.status = 'settled'), 0))
      into v_pay
    from (select v.payout_amount as payable, v.status, v.tip_amount + case when app.fig_driver_line_is_tip(v.line_kind, v.calculation) then v.payout_amount - v.tip_amount else 0 end as tips
          from public.driver_payouts v
          where v.tenant_id = v_tenant and v.branch_id = any (v_scope) and v.business_date between v_from and v_to) d;
  end if;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'is_over', v_to < v_today, 'branch_id', case when cardinality(v_scope) = 1 then v_scope[1] end,
    'type_label', (select b.type_label from public.branches b where b.id = v_scope[1]), 'branches', app.report_branch_list(v_tenant, app.report_branch_ids('month_statement')),
    'can_export', app.report_may_export('month_statement'), 'can_compare', app.can_compare_branches(), 'is_left_shown', v_set.is_month_left_shown,
    'open_days', coalesce((select jsonb_agg(jsonb_build_object('branch_id', b.id, 'name', b.name, 'days', o.days) order by b.name, b.id)
                           from (select d.branch_id, jsonb_agg(d.business_date order by d.business_date) as days
                                 from app.money_days_open(v_tenant, v_scope, v_from, least(v_to, v_today - 1)) d group by d.branch_id) o
                           join public.branches b on b.tenant_id = v_tenant and b.id = o.branch_id), '[]'::jsonb),
    'billed', v_out,
    -- Already taken off the bills: named, never taken off again.
    'discounts', jsonb_build_object('points', v_points, 'vouchers', (
      select coalesce(sum(u.discount) filter (where not u.is_released), 0)
      from app.report_voucher_uses(v_tenant, v_scope, v_from::timestamp at time zone v_set.time_zone, (v_to + 1)::timestamp at time zone v_set.time_zone) u)),
    'received', jsonb_build_object('modes', v_modes, 'refunds', v_day.refunds, 'corrections', v_day.corrections, 'sold', v_sold, 'total', v_day.received, 'money_in', v_day.money_in),
    'tips', v_day.tips,
    'cash', jsonb_build_object('received', v_day.cash, 'handed_over', v_day.handed_over, 'difference', (
      select coalesce(sum(d.difference_amount), 0) from public.day_closes d
      where d.tenant_id = v_tenant and d.branch_id = any (v_scope) and d.business_date between v_from and v_to)),
    'pay_later', v_later,
    -- As it stands now, whatever month is shown.
    'owed', jsonb_build_object(
      'orders', (select coalesce(sum(o.balance), 0) from unnest(v_scope) b cross join lateral app.money_open_balances(v_tenant, b) o where o.balance > 0),
      -- What was added to Pay Later here and not yet paid back here: over all locations this is what is owed.
      'pay_later', case when v_later is not null then (
        select coalesce(sum(e.signed_amount), 0) from public.wallet_entries e
        where e.tenant_id = v_tenant and e.branch_id = any (v_scope) and e.bucket = 'pay_later') end),
    'incentives', v_inc,
    'driver_pay', v_pay,
    'left', jsonb_build_object(
      'why', case when not v_set.is_month_left_shown then 'hidden' when v_inc is null or v_pay is null then 'staff_pay' end,
      'amount', case when v_set.is_month_left_shown then
                  v_day.money_in - (v_inc ->> 'earned')::numeric - (v_inc ->> 'promoters')::numeric - (v_pay ->> 'pay')::numeric end),
    'server_time', now());
end;
$$;

insert into app.reports (report_key, sort_order, group_key, kind, permission_keys, area, date_kind)
values ('month_statement', 1400, 'money', 'payload', '{insights.view_money_reports}', 'money', 'range');

-- A file of the statement ends when its reader loses the right to a part of it, and when the Owner hides
-- "what is left".
select pg_temp.swap('app.report_file_rights(text)', '''compare'', app.can_compare_branches(),',
  '''compare'', app.can_compare_branches(),
      ''left'', p_key = ''month_statement'' and (select ts.is_month_left_shown from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id()),');
select pg_temp.swap('app.report_file_rights(text)', 'when p_key = ''redo_complaints'' then array[''complaints'']',
  'when p_key = ''redo_complaints'' then array[''complaints'']
                when p_key = ''month_statement'' then array[''incentives'', ''driver_payouts'']');
select pg_temp.swap('app.report_area_ids(text,text)', 'when p_area = ''names_of_places'' then app.visible_branch_ids_for(''insights'')',
  'when p_area = ''names_of_places'' then app.visible_branch_ids_for(''insights'')
              -- Staff pay in the month-end statement.
              when p_area in (''incentives'', ''driver_payouts'')
              then array(select unnest(app.report_branch_ids(p_key)) intersect select unnest(app.report_branch_ids(p_area)))');

-- The Owner's switch for "what is left".
create function public.month_statement_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_tenant_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  if p_action is distinct from 'save_left' or jsonb_typeof(p_args -> 'is_shown') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Say on or off.', '22023');
  end if;
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change the month-end statement.', '42501');
  end if;
  update public.tenant_settings set is_month_left_shown = (p_args ->> 'is_shown')::boolean where tenant_id = app.current_tenant_id();
  return jsonb_build_object('is_shown', p_args -> 'is_shown');
end;
$$;
select pg_temp.swap('public.keyed_action(text,uuid,inet,text,jsonb,text)', '''briefing_action'',', '''briefing_action'', ''month_statement_action'',');

revoke all on function app.money_days_open(uuid, uuid[], date, date), app.briefing_days_open(uuid, uuid[], date) from public, anon, authenticated;
grant execute on function app.money_days_open(uuid, uuid[], date, date), app.briefing_days_open(uuid, uuid[], date) to service_role;
revoke all on function public.report_month_statement(date, date, uuid, text) from public, anon;
grant execute on function public.report_month_statement(date, date, uuid, text) to authenticated, service_role;
revoke all on function public.month_statement_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.month_statement_action(uuid, inet, text, jsonb) to service_role;
drop function pg_temp.swap(regprocedure, text, text);
