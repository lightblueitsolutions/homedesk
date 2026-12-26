-- Milestone 8: the incentive for whoever signed a customer up for a recurring order (Phase 2 section
-- 9.2; DL-6210 to DL-6213). Tier C (money). No stored row is changed.
--
-- 1. A second kind of rule: one amount for the first order of a plan, another for the later ones.
-- 2. Which order of a plan is the first, and who gets the amount.
-- 3. The signer left: the Super Admin may let it continue once per plan.

create function pg_temp.m8r_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'recurring incentive: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- --------------------------------------------------------------------------------- 1. the rule
alter table public.incentive_rules
  add column first_amount   numeric(14, 2) check (first_amount >= 0),
  add column later_amount   numeric(14, 2) check (later_amount >= 0),
  add column earning_window text check (earning_window in ('12_months', 'plan')),
  drop constraint incentive_rules_who_earns_check,
  drop constraint incentive_rules_basis_check,
  drop constraint incentive_rules_check4,
  add constraint incentive_rules_who_earns_check check (who_earns in ('job_team', 'first_entry', 'plan_signer')),
  add constraint incentive_rules_basis_check check (basis in ('percent_of_sales', 'flat_per_job', 'tiered', 'plan_orders')),
  add constraint incentive_rules_terms_check check (
    (basis = 'percent_of_sales' and percent is not null and flat_amount is null and tier_measure is null)
    or (basis = 'flat_per_job' and flat_amount is not null and percent is null and tier_measure is null)
    or (basis = 'tiered' and tier_measure is not null and percent is null and flat_amount is null)
    or (basis = 'plan_orders' and percent is null and flat_amount is null and tier_measure is null)),
  add constraint incentive_rules_plan_orders_check check (
    case when basis = 'plan_orders'
         then who_earns = 'plan_signer' and first_amount is not null and later_amount is not null
              and first_amount + later_amount > 0 and earning_window is not null
         else who_earns <> 'plan_signer' and first_amount is null and later_amount is null and earning_window is null end);
comment on column public.incentive_rules.first_amount is 'Recurring order rule: the amount for the first finished order of a plan.';
comment on column public.incentive_rules.later_amount is 'Recurring order rule: the amount for every later finished order of a plan.';
comment on column public.incentive_rules.earning_window is 'Recurring order rule: 12_months counts from the first date of the plan; plan is the whole plan.';

select pg_temp.m8r_swap('app.tg_incentive_rules_guard()',
  'new.percent, new.flat_amount, new.tier_measure, new.active_from, new.first_used_at)',
  'new.percent, new.flat_amount, new.tier_measure, new.active_from, new.first_used_at, new.first_amount, new.later_amount, new.earning_window)');
select pg_temp.m8r_swap('app.tg_incentive_rules_guard()',
  'old.percent, old.flat_amount, old.tier_measure, old.active_from, old.first_used_at)',
  'old.percent, old.flat_amount, old.tier_measure, old.active_from, old.first_used_at, old.first_amount, old.later_amount, old.earning_window)');

select pg_temp.m8r_swap('app.incentive_rule_json(public.incentive_rules)',
  $f$'is_active', p_rule.is_active,$f$,
  $f$'is_active', p_rule.is_active,
    'first_amount', p_rule.first_amount, 'later_amount', p_rule.later_amount, 'earning_window', p_rule.earning_window,$f$);

select pg_temp.m8r_swap('app.incentive_parse_rule(jsonb, uuid)', '  v_measure   text;', '  v_measure   text;
  v_first     numeric;
  v_later     numeric;
  v_window    text;');
select pg_temp.m8r_swap('app.incentive_parse_rule(jsonb, uuid)',
  $f$  if v_who not in ('job_team', 'first_entry') then$f$,
  $f$  if v_who not in ('job_team', 'first_entry', 'plan_signer') or (v_who = 'plan_signer') <> (v_basis = 'plan_orders') then$f$);
select pg_temp.m8r_swap('app.incentive_parse_rule(jsonb, uuid)',
  $f$  elsif v_basis = 'tiered' then$f$,
  $f$  elsif v_basis = 'plan_orders' then
    v_first := app.earnings_number(p_args ->> 'first_amount', 'amount_invalid');
    v_later := app.earnings_number(p_args ->> 'later_amount', 'amount_invalid');
    if v_first + v_later <= 0 then
      perform app.jobs_fail('amount_invalid', 'Type an amount above zero.');
    end if;
    v_window := coalesce(p_args ->> 'earning_window', '12_months');
    if v_window not in ('12_months', 'plan') then
      perform app.jobs_fail('value_invalid', 'Choose how long it is earned.', '22023');
    end if;
  elsif v_basis = 'tiered' then$f$);
select pg_temp.m8r_swap('app.incentive_parse_rule(jsonb, uuid)',
  $f$'active_from', v_from, 'active_to', v_to,$f$,
  $f$'active_from', v_from, 'active_to', v_to,
    'first_amount', v_first, 'later_amount', v_later, 'earning_window', v_window,$f$);

select pg_temp.m8r_swap('app.earnings_save_rule(jsonb)', 'active_from, active_to, is_active, created_by)',
  'active_from, active_to, is_active, first_amount, later_amount, earning_window, created_by)');
select pg_temp.m8r_swap('app.earnings_save_rule(jsonb)', $f$(v_rule ->> 'is_active')::boolean, v_caller.staff_id)$f$,
  $f$(v_rule ->> 'is_active')::boolean, (v_rule ->> 'first_amount')::numeric, (v_rule ->> 'later_amount')::numeric,
            v_rule ->> 'earning_window', v_caller.staff_id)$f$);
select pg_temp.m8r_swap('app.earnings_save_rule(jsonb)', $f$        is_active = (v_rule ->> 'is_active')::boolean
    where r.id = v_id;$f$,
  $f$        is_active = (v_rule ->> 'is_active')::boolean, first_amount = (v_rule ->> 'first_amount')::numeric,
        later_amount = (v_rule ->> 'later_amount')::numeric, earning_window = v_rule ->> 'earning_window'
    where r.id = v_id;$f$);

select pg_temp.m8r_swap('public.earnings_rules()', $f$'tier_measure', r.tier_measure,$f$,
  $f$'tier_measure', r.tier_measure, 'first_amount', r.first_amount, 'later_amount', r.later_amount, 'earning_window', r.earning_window,$f$);

-- The calculator shows what a month of own orders pays. An amount per plan is no part of that.
select pg_temp.m8r_swap('app.incentive_calc_rules(uuid, uuid, boolean)', 'and r.is_active
', $f$and r.is_active and r.basis <> 'plan_orders'
$f$);
-- An amount typed by hand has no plan, so there is nothing to work out: only a real order shows it.
select pg_temp.m8r_swap('public.earnings_preview(jsonb, text, text, integer, boolean, text)',
  $f$  v_sales := app.earnings_number(coalesce(p_amount, '0'), 'amount_invalid');$f$,
  $f$  if v_rule ->> 'basis' = 'plan_orders' then
    perform app.jobs_fail('order_number_required', 'Type the number of an order that came from a recurring order.');
  end if;
  v_sales := app.earnings_number(coalesce(p_amount, '0'), 'amount_invalid');$f$);

-- --------------------------------------------------------------- 2. the first order, and who earns
-- Did another order of this plan take the first place already? A finished order took it unless its own
-- line says it was a later one: so when the first order is cancelled afterwards, and its amount taken
-- back, the next one to finish is the first. The place is written on the line and stays with it.
-- The caller holds the plan's lock (app.incentive_recalc_job), so two orders finished at the same
-- moment are never both the first.
create function app.incentive_plan_place(p_job public.jobs) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    -- An order that pays keeps its place. One whose amount was all taken back does not: another order
    -- may have become the first since.
    (select (array_agg(l.calc ->> 'place' order by l.created_at, l.id) filter (where l.calc ->> 'place' in ('first', 'later')))[1]
     from public.incentive_lines l join public.incentive_rules r on r.tenant_id = l.tenant_id and r.id = l.rule_id and r.basis = 'plan_orders'
     where l.tenant_id = p_job.tenant_id and l.job_id = p_job.id and l.status <> 'rejected'
     having sum(app.incentive_to_pay(l)) > 0),
    case when exists (
      select 1 from public.jobs j
      where j.tenant_id = p_job.tenant_id and j.recurring_plan_id = p_job.recurring_plan_id and j.id <> p_job.id
        and j.completed_at is not null and j.cancelled_at is null
        -- A preview looks back at a finished order as it was then.
        and (j.completed_at <= p_job.completed_at
             or exists (select 1 from public.incentive_lines l where l.tenant_id = j.tenant_id and l.job_id = j.id
                          and l.status <> 'rejected' and l.calc ->> 'place' = 'first'))
        and coalesce((select l.calc ->> 'place' from public.incentive_lines l
                      where l.tenant_id = j.tenant_id and l.job_id = j.id and l.calc ->> 'place' in ('first', 'later')
                      order by l.status = 'rejected', l.created_at desc, l.id desc limit 1),
                     -- Finished without a line: before there was a rule, or with an amount of 0. It took the
                     -- first place, unless an order of this plan is on record as the first.
                     case when exists (select 1 from public.incentive_lines l join public.jobs k on k.tenant_id = l.tenant_id and k.id = l.job_id
                                       where k.tenant_id = p_job.tenant_id and k.recurring_plan_id = p_job.recurring_plan_id and l.calc ->> 'place' = 'first')
                          then 'later' else 'first' end) = 'first')
    then 'later' else 'first' end)
$$;

-- Who gets the amount of a recurring order rule for this order: {staff_id, label, place}, or {reason}.
create function app.incentive_plan_earner(p_rule jsonb, p_job public.jobs) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_plan     public.recurring_plans;
  v_override public.recurring_incentive_overrides;
  v_staff    uuid;
  v_on       date;
  v_sp       public.staff_profiles;
begin
  if p_job.recurring_plan_id is null then
    return jsonb_build_object('reason', 'not_recurring');
  end if;
  -- What this rule already made on this order stays with that person (DL-120), whoever left since.
  select l.staff_id into v_staff from public.incentive_lines l
  where l.tenant_id = p_job.tenant_id and l.job_id = p_job.id and l.rule_id = nullif(p_rule ->> 'id', '')::uuid and l.status <> 'rejected'
  order by l.created_at, l.id limit 1;

  if v_staff is null then
    select * into v_plan from public.recurring_plans p where p.tenant_id = p_job.tenant_id and p.id = p_job.recurring_plan_id;
    -- The day the order is planned for: the date of the plan, or the one it was moved to.
    v_on := coalesce((select d.new_on from public.recurring_plan_dates d where d.tenant_id = p_job.tenant_id and d.plan_id = v_plan.id
                        and d.original_on = p_job.recurring_for_on and d.state = 'moved'), p_job.recurring_for_on);
    if v_on > v_plan.ends_on then
      return jsonb_build_object('reason', 'after_plan_end');
    end if;
    if p_rule ->> 'earning_window' = '12_months' and v_on >= (v_plan.began_on + interval '12 months')::date then
      return jsonb_build_object('reason', 'after_12_months');
    end if;
    -- The Super Admin's decision counts for orders finished after it, up to its end date.
    select * into v_override from public.recurring_incentive_overrides o
    where o.tenant_id = p_job.tenant_id and o.plan_id = v_plan.id and p_job.completed_at >= o.created_at and v_on <= o.ends_on;
    v_staff := coalesce(v_override.pay_to_staff_id, v_plan.signed_by_staff_id);
    select * into v_sp from public.staff_profiles sp where sp.tenant_id = p_job.tenant_id and sp.id = v_staff;
    -- Someone who left earns for what was finished before that. Only the Super Admin's own decision
    -- lets it go on for the person who left.
    if v_sp.disabled_at <= p_job.completed_at
       and not (v_override.id is not null and v_staff = v_plan.signed_by_staff_id) then
      return jsonb_build_object('reason', 'signer_left');
    end if;
    if v_override.id is null and not coalesce((p_rule ->> 'is_all_roles')::boolean, true)
       and not (p_rule -> 'role_ids') ? v_sp.role_id::text then
      return jsonb_build_object('reason', 'other_role');
    end if;
  else
    select * into v_sp from public.staff_profiles sp where sp.tenant_id = p_job.tenant_id and sp.id = v_staff;
  end if;
  return jsonb_build_object('staff_id', v_staff, 'label', v_sp.full_name, 'place', app.incentive_plan_place(p_job));
end;
$$;

select pg_temp.m8r_swap('app.incentive_math(jsonb, numeric, jsonb, text, numeric)',
  $f$    elsif v_basis = 'percent_of_sales' then$f$,
  $f$    elsif v_basis = 'plan_orders' then
      v_a := (p_rule ->> case when v_e ->> 'place' = 'first' then 'first_amount' else 'later_amount' end)::numeric;
    elsif v_basis = 'percent_of_sales' then$f$);
select pg_temp.m8r_swap('app.incentive_math(jsonb, numeric, jsonb, text, numeric)',
  $f$'measure', v_e -> 'measure',$f$, $f$'measure', v_e -> 'measure', 'place', v_e -> 'place',$f$);

select pg_temp.m8r_swap('app.incentive_job_calc_core(jsonb, uuid)', '  v_paid      boolean;', '  v_paid      boolean;
  v_signer    jsonb;');
select pg_temp.m8r_swap('app.incentive_job_calc_core(jsonb, uuid)',
  $f$  if p_rule ->> 'who_earns' = 'first_entry' then$f$,
  $f$  if p_rule ->> 'who_earns' = 'plan_signer' then
    v_signer := app.incentive_plan_earner(p_rule, v_job);
    if v_signer ? 'reason' then
      return jsonb_build_object('applies', false, 'reason', v_signer -> 'reason', 'lines', '[]'::jsonb);
    end if;
    v_split := 'single';
    v_earners := jsonb_build_array(v_signer);
  elsif p_rule ->> 'who_earns' = 'first_entry' then$f$);

-- Working an order out: the plan's lock first, so its place is looked up by one order at a time. Taken
-- after the order's own lock and followed by no other order's, and not on the plan's row: whoever
-- cancels a plan holds that row and then asks for its orders.
select pg_temp.m8r_swap('app.incentive_recalc_job(uuid, text)',
  '  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;',
  '  if v_job.recurring_plan_id is not null then
    perform pg_advisory_xact_lock(hashtextextended(''incentive plan '' || v_job.recurring_plan_id, 0));
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;');
select pg_temp.m8r_swap('app.incentive_recalc_job(uuid, text)', $f$'tier_measure', v_rule.tier_measure))$f$,
  $f$'tier_measure', v_rule.tier_measure,
                      'first_amount', v_rule.first_amount, 'later_amount', v_rule.later_amount, 'earning_window', v_rule.earning_window))$f$);

-- The lists show which of the two amounts a line is.
select pg_temp.m8r_swap('app.earnings_line_json(public.incentive_lines, text, text, text, text)', $f$'tier', p_line.calc -> 'tier',$f$, $f$'tier', p_line.calc -> 'tier', 'place', p_line.calc -> 'place',$f$);

-- ----------------------------------------------------------------------------- 3. the signer left
-- The running plans whose signer left, while a recurring order rule could pay for them.
create function public.earnings_leavers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.is_owner(), false) then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'plan_id', p.id, 'customer_name', c.name, 'branch_name', b.name, 'workspace_name', w.display_name,
             'signer_id', sp.id, 'signer_name', sp.full_name, 'left_on', (sp.disabled_at at time zone ts.time_zone)::date,
             'plan_ends_on', p.ends_on,
             'continued', (select jsonb_build_object('name', o_sp.full_name, 'ends_on', o.ends_on, 'reason', o.reason, 'is_signer', o.pay_to_staff_id = sp.id,
                                                     'has_left', o_sp.disabled_at is not null and o.pay_to_staff_id <> sp.id)
                           from public.recurring_incentive_overrides o
                           join public.staff_profiles o_sp on o_sp.tenant_id = o.tenant_id and o_sp.id = o.pay_to_staff_id
                           where o.tenant_id = p.tenant_id and o.plan_id = p.id),
             'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.full_name) order by m.full_name, m.id), '[]')
                        from public.staff_profiles m
                        where m.tenant_id = p.tenant_id and m.status = 'active' and app.earnings_works_at(p.tenant_id, m.id, p.branch_id)))
           order by sp.disabled_at desc, c.name, p.id)
    from public.recurring_plans p
    join public.staff_profiles sp on sp.tenant_id = p.tenant_id and sp.id = p.signed_by_staff_id and sp.disabled_at is not null
    join public.customers c on c.tenant_id = p.tenant_id and c.id = p.customer_id
    join public.branches b on b.tenant_id = p.tenant_id and b.id = p.branch_id
    join public.workspaces w on w.tenant_id = p.tenant_id and w.id = p.workspace_id
    join public.tenant_settings ts on ts.tenant_id = p.tenant_id
    where p.tenant_id = v_tenant and app.incentive_plan_can_earn(p)), '[]');
end;
$$;

-- Works at this location now, or everywhere as the Super Admin does.
create function app.earnings_works_at(p_tenant_id uuid, p_staff_id uuid, p_branch_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select app.earnings_is_owner(p_tenant_id, p_staff_id)
      or exists (select 1 from public.staff_branches sb
                 where sb.tenant_id = p_tenant_id and sb.staff_id = p_staff_id and sb.branch_id = p_branch_id and sb.is_active)
$$;

-- Is this plan running, and could a rule still pay for one of its coming orders?
create function app.incentive_plan_can_earn(p_plan public.recurring_plans) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_plan.plan_type = 'standing_order' and p_plan.status in ('active', 'paused')
     and app.module_on(p_plan.tenant_id, 'recurring_orders')
     and p_plan.ends_on >= app.tenant_today(p_plan.tenant_id)
     and exists (select 1 from public.incentive_rules r
                 where r.tenant_id = p_plan.tenant_id and r.basis = 'plan_orders' and r.is_active
                   and r.workspace_ids @> array[p_plan.workspace_id]
                   and (r.is_all_branches or p_plan.branch_id = any (r.branch_ids))
                   and (r.active_to is null or r.active_to >= app.tenant_today(p_plan.tenant_id))
                   and (r.earning_window = 'plan' or app.tenant_today(p_plan.tenant_id) < (p_plan.began_on + interval '12 months')::date))
$$;

create function app.earnings_continue_plan(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller record;
  v_plan   public.recurring_plans;
  v_pay_to uuid := (p_args ->> 'pay_to_staff_id')::uuid;
  v_ends   date := (p_args ->> 'ends_on')::date;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Super Admin decides this.', '42501');
  end if;
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  -- The plan's row, so its end date and state stay as they are read here.
  select * into v_plan from public.recurring_plans p where p.tenant_id = v_caller.tenant_id and p.id = (p_args ->> 'plan_id')::uuid for update;
  if v_plan.id is null then
    perform app.jobs_fail('not_found', 'Recurring order not found.', 'P0002');
  end if;
  if exists (select 1 from public.recurring_incentive_overrides o where o.tenant_id = v_plan.tenant_id and o.plan_id = v_plan.id) then
    perform app.jobs_fail('already_continued', 'This was decided once for this recurring order.');
  end if;
  if v_plan.status not in ('active', 'paused') then
    perform app.jobs_fail('plan_ended', 'This recurring order has ended.');
  end if;
  if not exists (select 1 from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_plan.signed_by_staff_id and sp.status = 'disabled') then
    perform app.jobs_fail('signer_here', 'The person who signed the customer up still works here.');
  end if;
  if v_pay_to is null or (v_pay_to <> v_plan.signed_by_staff_id
       and not exists (select 1 from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_pay_to and sp.status = 'active'
                         and app.earnings_works_at(v_plan.tenant_id, sp.id, v_plan.branch_id))) then
    perform app.jobs_fail('staff_invalid', 'Choose somebody who works at this location.');
  end if;
  if v_ends is null or v_ends < app.tenant_today(v_plan.tenant_id) or v_ends > v_plan.ends_on then
    perform app.jobs_fail('end_date_invalid', 'Choose a date from today up to the end of the recurring order.');
  end if;
  insert into public.recurring_incentive_overrides (tenant_id, branch_id, plan_id, original_signer_staff_id, pay_to_staff_id, ends_on, reason, request_key, created_by)
  values (v_plan.tenant_id, v_plan.branch_id, v_plan.id, v_plan.signed_by_staff_id, v_pay_to, v_ends, v_reason, gen_random_uuid(), v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('continued_id', v_id);
end;
$$;

select pg_temp.m8r_swap('public.earnings_action(uuid, inet, text, jsonb)',
  $f$    when 'correct_team' then v_out := app.earnings_correct_team(v);$f$,
  $f$    when 'correct_team' then v_out := app.earnings_correct_team(v);
    when 'continue_plan' then v_out := app.earnings_continue_plan(v);$f$);

-- Every Super Admin is told when somebody leaves whose recurring orders still run, and when a customer
-- confirms one after the person who signed them up has left.
create function app.earnings_tell_signer_left(p_tenant_id uuid, p_staff_id uuid, p_plan_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_name  text;
  v_count integer;
begin
  select sp.full_name into v_name from public.staff_profiles sp
  where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'disabled';
  select count(*) into v_count from public.recurring_plans p
  where p.tenant_id = p_tenant_id and p.signed_by_staff_id = p_staff_id and (p_plan_id is null or p.id = p_plan_id) and app.incentive_plan_can_earn(p)
    and not exists (select 1 from public.recurring_incentive_overrides o where o.tenant_id = p.tenant_id and o.plan_id = p.id);
  if v_name is not null and v_count > 0 then
    perform app.notify(p_tenant_id, sp.id, 'earnings.signer_left', jsonb_build_object('staff_name', v_name, 'count', v_count),
                       'staff_profiles', p_staff_id, '/earnings/rules')
    from public.staff_profiles sp
    where sp.tenant_id = p_tenant_id and sp.status = 'active' and app.earnings_is_owner(p_tenant_id, sp.id);
  end if;
end;
$$;
create function app.tg_staff_left_plans() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'staff_profiles' then
    perform app.earnings_tell_signer_left(new.tenant_id, new.id, null);
  else
    perform app.earnings_tell_signer_left(new.tenant_id, new.signed_by_staff_id, new.id);
  end if;
  return null;
end;
$$;
create trigger staff_left_plans after update of status on public.staff_profiles
  for each row when (new.status = 'disabled' and old.status <> 'disabled') execute function app.tg_staff_left_plans();
create trigger plan_confirmed_signer_left after update of confirmed_at on public.recurring_plans
  for each row when (new.confirmed_at is not null and old.confirmed_at is null and new.signed_by_staff_id is not null) execute function app.tg_staff_left_plans();

revoke execute on function app.incentive_plan_place(public.jobs), app.incentive_plan_earner(jsonb, public.jobs),
  app.earnings_works_at(uuid, uuid, uuid), app.incentive_plan_can_earn(public.recurring_plans), app.earnings_continue_plan(jsonb),
  app.earnings_tell_signer_left(uuid, uuid, uuid), app.tg_staff_left_plans() from public, anon, authenticated;
grant execute on function app.incentive_plan_place(public.jobs), app.incentive_plan_earner(jsonb, public.jobs),
  app.earnings_works_at(uuid, uuid, uuid), app.incentive_plan_can_earn(public.recurring_plans), app.earnings_continue_plan(jsonb),
  app.earnings_tell_signer_left(uuid, uuid, uuid), app.tg_staff_left_plans() to service_role;
revoke execute on function public.earnings_leavers() from public, anon;
grant execute on function public.earnings_leavers() to authenticated, service_role;

-- ------------------------------------------------------------------ the five alerts about incentives
-- They stand in the list of staff alerts like every other (standard 11.3): the bell always, push and
-- email when the company switches them on, and the company's own words.
select pg_temp.m8r_swap('app.notification_catalogue()', $x$    ('jobs.recurring_ending', $x$,
  $x$    ('earnings.dispute_closed', false, array['job_number']),
    ('earnings.dispute_decided', false, array['job_number']),
    ('earnings.dispute_raised', false, array['staff_name', 'job_number']),
    ('earnings.line_corrected', false, array['job_number']),
    ('earnings.signer_left', false, array['staff_name', 'count']),
    ('jobs.recurring_ending', $x$);
