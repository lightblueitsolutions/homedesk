-- Incentive calculator (Ibrahim's request, 23 Nov 2026). Tier C (money-adjacent read, a tenant
-- setting, permissions). Cards TC-P3M12-01 to TC-P3M12-04; decisions DL-1100 to DL-1110.
--
-- A person who earns incentives picks one of THEIR plans (a current incentive rule that covers
-- their role and branch), drags "jobs this month", and sees what the month would pay. It is a
-- preview: it records nothing, changes nothing, and the amounts come from the SAME arithmetic the
-- real run uses (app.incentive_math, migration 20261123110100), one job at a time, exactly as the
-- real run reaches each job of the month:
--   job k of the month has measure k (tiers by jobs) or k x average sale (tiers by sales), and
--   pays what app.incentive_math gives one earner for a job of the average sale.
-- Assumptions the preview states on screen (DL-1102, DL-1103): every job has the same sale (the
-- average the person typed or their own recent average), and the person earns each job alone (a
-- job shared with a team is split, so pays less).
--
-- Who sees what (DL-1104, DL-1105):
--   a staff member with "View own incentives" sees only the plans that cover them now, and only
--     their own numbers (their own month so far and their own recent average sale);
--   someone with "Manage incentive rules" (the Owner) may preview any current plan, with no
--     person's numbers, so they can see what their staff see;
--   the company switch (tenant_settings.is_incentive_calculator_on, default on) hides it from
--     staff; rule managers still see it, with a note that staff cannot.

-- ---------------------------------------------------------------------------
-- The company switch
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_incentive_calculator_on boolean not null default true;

comment on column public.tenant_settings.is_incentive_calculator_on is
  'Whether staff who earn incentives can open the incentive calculator (DL-1100). Rule managers always can.';

-- ---------------------------------------------------------------------------
-- The plans a person may preview
-- ---------------------------------------------------------------------------

-- Current rules (active, today between its dates, at least one active workspace) that cover the
-- person: their role (or all roles) and one of their active branches (or all branches). With
-- p_any true (rule managers), every current rule of the tenant.
create or replace function app.incentive_calc_rules(p_tenant_id uuid, p_staff_id uuid, p_any boolean)
returns setof public.incentive_rules
language sql stable security definer
set search_path = ''
as $$
  select r.*
  from public.incentive_rules r
  where r.tenant_id = p_tenant_id
    and r.is_active
    and r.active_from <= app.tenant_today(p_tenant_id)
    and (r.active_to is null or r.active_to >= app.tenant_today(p_tenant_id))
    and exists (select 1 from public.workspaces w
                where w.tenant_id = r.tenant_id and w.id = any (r.workspace_ids) and w.is_active)
    and (p_any or exists (
          select 1 from public.staff_profiles sp
          where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'active'
            and (r.is_all_roles or sp.role_id = any (r.role_ids))
            and (r.is_all_branches
                 or exists (select 1 from public.staff_branches sb
                            where sb.tenant_id = p_tenant_id and sb.staff_id = sp.id and sb.is_active
                              and sb.branch_id = any (r.branch_ids)))))
$$;

-- The person's own recent work under a rule in one workspace: completed (not cancelled) jobs of
-- the last 90 days, in the plan's branches, that they earn from as the rule says (team member or first-entry person), how
-- many and their average recorded sale. Only ever called for the signed-in person.
create or replace function app.incentive_calc_history(p_rule public.incentive_rules, p_staff_id uuid, p_workspace_id uuid,
                                                      out jobs integer, out avg_sale numeric)
language sql stable security definer
set search_path = ''
as $$
  with mine as (
    select j.id from public.jobs j
    where j.tenant_id = p_rule.tenant_id and j.workspace_id = p_workspace_id
      and j.completed_at >= now() - interval '90 days' and j.cancelled_at is null
      -- Only jobs in the plan's own branches, as the real run counts them (review S1).
      and (p_rule.is_all_branches or j.branch_id = any (p_rule.branch_ids))
      and ((p_rule.who_earns = 'first_entry' and j.first_entry_by = p_staff_id)
           or (p_rule.who_earns = 'job_team' and exists (
                 select 1 from public.job_assignments a
                 where a.tenant_id = j.tenant_id and a.job_id = j.id and a.staff_id = p_staff_id and a.removed_at is null)))
  )
  select (select count(*) from mine)::integer,
         case when (select count(*) from mine) = 0 then null
              else round((select coalesce(sum(r.amount), 0) from public.invoice_rows r
                          where r.tenant_id = p_rule.tenant_id and r.job_id in (select id from mine))
                         / (select count(*) from mine), 2) end
$$;

-- Does a rule's amount depend on the sale of a job? (Percent of sales, a tier paid as a percent,
-- or tiers counted by sales.) Then the screen asks for the average sale.
create or replace function app.incentive_calc_needs_sale(p_rule jsonb) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_rule ->> 'basis' = 'percent_of_sales'
      or (p_rule ->> 'basis' = 'tiered'
          and (p_rule ->> 'tier_measure' = 'sales_this_month'
               or exists (select 1 from jsonb_array_elements(coalesce(p_rule -> 'tiers', '[]'::jsonb)) t
                          where t ->> 'tier_percent' is not null)))
$$;

-- ---------------------------------------------------------------------------
-- The month: what the 1st, 2nd, ... nth job of a month pays, and the running total.
-- No table is read: rule as data + average sale + how many jobs. Same arithmetic as the real run.
-- ---------------------------------------------------------------------------

create or replace function app.incentive_calc_month(p_rule jsonb, p_avg_sale numeric, p_max integer)
returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_sales_measure boolean := p_rule ->> 'basis' = 'tiered' and p_rule ->> 'tier_measure' = 'sales_this_month';
  v_avg   numeric := greatest(coalesce(p_avg_sale, 0), 0);
  v_n     integer := least(greatest(coalesce(p_max, 0), 0), 500);
  v_k     integer;
  v_line  jsonb;
  v_amt   numeric;
  v_tier  integer;
  v_last  integer := -1;
  v_total numeric := 0;
  v_curve jsonb := '[0]'::jsonb;
  v_per   jsonb := '[]'::jsonb;
  v_steps jsonb := '[]'::jsonb;
begin
  for v_k in 1..v_n loop
    v_line := app.incentive_math(
      p_rule, v_avg,
      jsonb_build_array(jsonb_build_object('label', 'me', 'is_lead', false,
                                           'measure', case when v_sales_measure then v_k * v_avg else v_k end)),
      'single', null) -> 0;
    v_amt := coalesce((v_line ->> 'amount')::numeric, 0);
    v_tier := coalesce((v_line ->> 'tier')::integer, 0);
    v_total := v_total + v_amt;
    v_curve := v_curve || to_jsonb(v_total);
    v_per := v_per || to_jsonb(v_amt);
    -- A new level starts where the tier (or, without tiers, the per-job amount) changes.
    if v_tier <> v_last then
      v_steps := v_steps || jsonb_build_array(jsonb_build_object('from_job', v_k, 'tier', nullif(v_tier, 0), 'per_job', v_amt));
      v_last := v_tier;
    end if;
  end loop;
  return jsonb_build_object('curve', v_curve, 'per_job', v_per, 'levels', v_steps);
end;
$$;

-- A sensible top for the slider: past the highest tier, past twice the person's recent month, at
-- least 30; rounded up to a multiple of 10; at most 500.
create or replace function app.incentive_calc_slider_max(p_rule jsonb, p_avg_sale numeric, p_recent_month integer)
returns integer
language plpgsql immutable
set search_path = ''
as $$
declare
  v_top numeric := 0;
  v_t   jsonb;
  v_v   numeric;
begin
  for v_t in select x from jsonb_array_elements(coalesce(p_rule -> 'tiers', '[]'::jsonb)) x loop
    v_v := greatest((v_t ->> 'from_value')::numeric, coalesce((v_t ->> 'to_value')::numeric, 0));
    if p_rule ->> 'tier_measure' = 'sales_this_month' then
      v_v := case when coalesce(p_avg_sale, 0) > 0 then v_v / p_avg_sale else 0 end;
    end if;
    v_top := greatest(v_top, v_v);
  end loop;
  v_top := greatest(30, v_top * 1.5, coalesce(p_recent_month, 0) * 2);
  return least(500, (ceil(v_top / 10) * 10)::integer);
end;
$$;

-- ---------------------------------------------------------------------------
-- Reads the screen calls (signed-in users; they change nothing)
-- ---------------------------------------------------------------------------

-- The calculator's choices: departments (workspaces) with the person's plans in each, the
-- company switch, and the person's own month so far. Null when the person may not use it.
create or replace function public.incentive_calculator_options() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_manager boolean := coalesce(app.has_permission('earnings.manage_rules'), false);
  v_on      boolean;
  v_now     timestamptz := now();
begin
  if v_tenant is null or v_me is null
     or not (coalesce(app.has_permission('earnings.view_own'), false) or v_manager) then
    return null;
  end if;
  select ts.is_incentive_calculator_on into v_on from public.tenant_settings ts where ts.tenant_id = v_tenant;
  if not coalesce(v_on, false) and not v_manager then
    return jsonb_build_object('is_on', false, 'is_manager', false, 'departments', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'is_on', coalesce(v_on, false),
    'is_manager', v_manager,
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name, 'plans', p.plans)
                       order by w.sort_order, w.display_name)
      from public.workspaces w
      cross join lateral (
        select jsonb_agg(jsonb_build_object(
                 'rule_id', r.id, 'name', r.rule_name, 'basis', r.basis, 'who_earns', r.who_earns,
                 'percent', r.percent, 'flat_amount', r.flat_amount, 'tier_measure', r.tier_measure,
                 'tiers', app.incentive_rule_json(r) -> 'tiers',
                 'needs_sale', app.incentive_calc_needs_sale(app.incentive_rule_json(r)),
                 -- The person's own numbers: none for a manager previewing a plan that is not theirs.
                 'is_mine', m.is_mine,
                 'jobs_this_month', case when m.is_mine then app.incentive_measure(
                     app.incentive_rule_json(r) || '{"tier_measure": "jobs_this_month"}'::jsonb, v_tenant, v_me, v_now)::integer end,
                 'recent_jobs', case when m.is_mine then h.jobs end,
                 'avg_sale', case when m.is_mine then h.avg_sale end)
               order by lower(r.rule_name)) as plans
        from app.incentive_calc_rules(v_tenant, v_me, v_manager) r
        cross join lateral (select exists (select 1 from app.incentive_calc_rules(v_tenant, v_me, false) x
                                           where x.id = r.id) as is_mine) m
        cross join lateral (select * from app.incentive_calc_history(r, v_me, w.id)) h
        where w.id = any (r.workspace_ids)
      ) p
      where w.tenant_id = v_tenant and w.is_active and p.plans is not null), '[]'::jsonb));
end;
$$;

-- The month for one plan: the running total for 0..max jobs, what each job pays, where each level
-- starts, and the slider's top. Average sale: the one typed, else the person's own recent average.
-- Refused (rule key in HINT) when the plan is not one the person may preview.
create or replace function public.incentive_calculator(p_rule_id uuid, p_workspace_id uuid, p_avg_sale text default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_manager boolean := coalesce(app.has_permission('earnings.manage_rules'), false);
  v_rule    public.incentive_rules;
  v_json    jsonb;
  v_mine    boolean;
  v_hjobs   integer := 0;
  v_havg    numeric;
  v_avg     numeric;
  v_needs   boolean;
  v_max     integer;
  v_month   jsonb;
begin
  if v_tenant is null or v_me is null
     or not (coalesce(app.has_permission('earnings.view_own'), false) or v_manager) then
    perform app.jobs_fail('not_allowed', 'You cannot use the incentive calculator.', '42501');
  end if;
  if not v_manager and not coalesce((select ts.is_incentive_calculator_on from public.tenant_settings ts
                                     where ts.tenant_id = v_tenant), false) then
    perform app.jobs_fail('calculator_off', 'The incentive calculator is switched off.', '42501');
  end if;
  select r.* into v_rule from app.incentive_calc_rules(v_tenant, v_me, v_manager) r where r.id = p_rule_id;
  if v_rule.id is null or p_workspace_id is null or not (p_workspace_id = any (v_rule.workspace_ids)) then
    perform app.jobs_fail('plan_not_found', 'This plan is not one of yours.', '42501');
  end if;
  v_mine := exists (select 1 from app.incentive_calc_rules(v_tenant, v_me, false) x where x.id = v_rule.id);
  v_json := app.incentive_rule_json(v_rule);
  v_needs := app.incentive_calc_needs_sale(v_json);

  if v_mine then
    select h.jobs, h.avg_sale into v_hjobs, v_havg from app.incentive_calc_history(v_rule, v_me, p_workspace_id) h;
  end if;
  if nullif(btrim(coalesce(p_avg_sale, '')), '') is not null then
    v_avg := app.earnings_number(btrim(p_avg_sale), 'amount_invalid');
  else
    v_avg := coalesce(v_havg, 0);
  end if;
  if not v_needs then
    v_avg := 0;
  end if;

  v_max := app.incentive_calc_slider_max(v_json, v_avg, v_hjobs / 3);
  v_month := app.incentive_calc_month(v_json, v_avg, v_max);
  return v_month || jsonb_build_object(
    'rule_id', v_rule.id, 'workspace_id', p_workspace_id, 'max', v_max,
    'avg_sale', v_avg, 'needs_sale', v_needs, 'is_mine', v_mine,
    'jobs_this_month', case when v_mine then app.incentive_measure(
        v_json || '{"tier_measure": "jobs_this_month"}'::jsonb, v_tenant, v_me, now())::integer end);
end;
$$;

-- ---------------------------------------------------------------------------
-- The company switch: changed only through the server-only door, by the Owner (DL-1110).
-- ---------------------------------------------------------------------------

create or replace function app.incentive_calc_save_settings(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_on     boolean;
begin
  select * into v_caller from app.jobs_caller();
  -- The Owner only, like the other company switches (review S3, DL-1110).
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can switch the incentive calculator.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_on') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Switch the calculator on or off.', '22023');
  end if;
  v_on := (p_args ->> 'is_on')::boolean;
  update public.tenant_settings set is_incentive_calculator_on = v_on where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('is_on', v_on);
end;
$$;

create or replace function public.incentive_calculator_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_settings' then v_out := app.incentive_calc_save_settings(coalesce(p_args, '{}'::jsonb));
    else
      perform app.jobs_fail('value_invalid', 'Unknown incentive calculator action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.incentive_calculator_action(uuid, inet, text, jsonb) is
  'Server only: changes the incentive calculator switch as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.incentive_calc_rules(uuid, uuid, boolean), app.incentive_calc_history(public.incentive_rules, uuid, uuid),
  app.incentive_calc_needs_sale(jsonb), app.incentive_calc_month(jsonb, numeric, integer),
  app.incentive_calc_slider_max(jsonb, numeric, integer), app.incentive_calc_save_settings(jsonb)
from public, anon, authenticated;
grant execute on function
  app.incentive_calc_rules(uuid, uuid, boolean), app.incentive_calc_history(public.incentive_rules, uuid, uuid),
  app.incentive_calc_needs_sale(jsonb), app.incentive_calc_month(jsonb, numeric, integer),
  app.incentive_calc_slider_max(jsonb, numeric, integer), app.incentive_calc_save_settings(jsonb)
to service_role;

revoke execute on function public.incentive_calculator_options(), public.incentive_calculator(uuid, uuid, text)
from public, anon;
grant execute on function public.incentive_calculator_options(), public.incentive_calculator(uuid, uuid, text)
to authenticated, service_role;

revoke execute on function public.incentive_calculator_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.incentive_calculator_action(uuid, inet, text, jsonb) to service_role;
