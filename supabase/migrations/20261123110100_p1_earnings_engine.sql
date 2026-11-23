-- P1 earnings 2/5: the incentive calculation and how lines are made (Phase 1 section 10.3).
-- Tier C (money). Decisions DL-110 to DL-119.
--
-- ONE calculation serves both the real run and the rule editor's preview (Playbook 11.2 item 9):
--   app.incentive_math      the arithmetic: rule + sales + the people who earn -> who gets what;
--   app.incentive_job_calc  reads a job (team, lead worker, shares, sales, month so far) and calls
--                           app.incentive_math; the preview "pick a past job" calls exactly this;
--   app.incentive_recalc_job makes, removes (Rejected) and corrects the lines of one job so they
--                           match what the calculation says now. It runs when a job is Completed,
--                           cancelled, or its invoice rows, team or shares change afterwards.
--
-- How a job's amount is worked out (DL-113, DL-114):
--   1. A rule applies when it is active (or already has lines on this job), its workspaces include
--      the job's workspace, its branches include the job's branch, and the day the job was
--      completed falls between its active from and to dates.
--   2. Who earns: "Job team" = the assigned and accompanying staff on the job (job_assignments);
--      "First-entry person" = whoever made the first entry. Only people whose role can earn.
--   3. The rule amount: flat per job; or % of the job's recorded sales (its invoice rows, net of
--      corrections; the delivery fee is not sales); or a tier: the tier the person has reached this
--      calendar month (tenant time zone) counting this job, by jobs or by recorded sales.
--   4. The split of a team job: one person gets all; with lead worker on, the lead gets the lead
--      share and the rest is split equally; with "Set percentages", the job's percentages (scaled to
--      the people who can earn); otherwise equal. Pennies are shared out so the lines add up to the
--      rule amount exactly.
--
-- How lines follow the job (DL-115):
--   for each rule and person: settled lines are history. If what is due now differs from what is
--   settled plus what is still open, the open lines (Pending approval or Approved) are Rejected with
--   the reason, and one new line is added for the difference: an "earning" when nothing was settled,
--   otherwise a "correction" (+ or -). A line an approver rejected stays rejected: that person gets
--   nothing more from that rule for that job (DL-116).

-- ---------------------------------------------------------------------------
-- The rule as data (the same shape the editor sends for a preview)
-- ---------------------------------------------------------------------------

create or replace function app.incentive_rule_json(p_rule public.incentive_rules) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_rule.id, 'tenant_id', p_rule.tenant_id, 'rule_name', p_rule.rule_name,
    'is_all_branches', p_rule.is_all_branches, 'branch_ids', to_jsonb(p_rule.branch_ids),
    'workspace_ids', to_jsonb(p_rule.workspace_ids), 'who_earns', p_rule.who_earns,
    'is_all_roles', p_rule.is_all_roles, 'role_ids', to_jsonb(p_rule.role_ids),
    'basis', p_rule.basis, 'percent', p_rule.percent, 'flat_amount', p_rule.flat_amount,
    'tier_measure', p_rule.tier_measure, 'active_from', p_rule.active_from, 'active_to', p_rule.active_to,
    'is_active', p_rule.is_active,
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('from_value', t.from_value, 'to_value', t.to_value,
                                                           'tier_amount', t.tier_amount, 'tier_percent', t.tier_percent)
                                        order by t.sort_order)
                       from public.incentive_rule_tiers t
                       where t.tenant_id = p_rule.tenant_id and t.rule_id = p_rule.id), '[]'::jsonb))
$$;

-- ---------------------------------------------------------------------------
-- The arithmetic. No table is read here.
--   p_rule    : rule as data (above);
--   p_sales   : the job's recorded sales;
--   p_earners : ordered array of {staff_id, label, is_lead, share_percent, measure} (people who can earn);
--   p_split   : 'single' (first-entry rules), 'equal', 'lead', 'percent';
--   p_lead_percent : the workspace's lead worker share.
-- Returns an array of {staff_id, label, is_lead, measure, tier, rule_amount, share_percent, amount, note}.
-- ---------------------------------------------------------------------------

create or replace function app.incentive_math(p_rule jsonb, p_sales numeric, p_earners jsonb, p_split text,
                                              p_lead_percent numeric) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_n         integer := jsonb_array_length(coalesce(p_earners, '[]'::jsonb));
  v_basis     text := p_rule ->> 'basis';
  v_sales     numeric := greatest(coalesce(p_sales, 0), 0);
  v_out       jsonb := '[]'::jsonb;
  v_e         jsonb;
  v_t         jsonb;
  v_i         integer;
  v_amounts   numeric[] := '{}';
  v_tiers     integer[] := '{}';
  v_shares    numeric[] := '{}';
  v_alloc     numeric[] := '{}';
  v_rem       numeric[] := '{}';
  v_note      text;
  v_split     text := p_split;
  v_sum       numeric;
  v_same      boolean;
  v_total     numeric;
  v_left      integer;
  v_m         numeric;
  v_a         numeric;
  v_tier      integer;
  v_lead_n    integer;
  v_order     integer[];
  v_o         bigint;
begin
  if v_n = 0 then
    return v_out;
  end if;

  -- 1. The rule amount for each person.
  for v_i in 1..v_n loop
    v_e := p_earners -> (v_i - 1);
    v_tier := null;
    if v_basis = 'flat_per_job' then
      v_a := (p_rule ->> 'flat_amount')::numeric;
    elsif v_basis = 'percent_of_sales' then
      v_a := round(v_sales * (p_rule ->> 'percent')::numeric / 100, 2);
    else
      v_m := coalesce((v_e ->> 'measure')::numeric, 0);
      v_a := 0;
      for v_t, v_o in select x, o from jsonb_array_elements(coalesce(p_rule -> 'tiers', '[]'::jsonb)) with ordinality as e(x, o) order by o loop
        if v_m >= (v_t ->> 'from_value')::numeric
           and (v_t ->> 'to_value' is null or v_m <= (v_t ->> 'to_value')::numeric) then
          v_tier := v_o;
          v_a := case when v_t ->> 'tier_amount' is not null then (v_t ->> 'tier_amount')::numeric
                      else round(v_sales * (v_t ->> 'tier_percent')::numeric / 100, 2) end;
          exit;
        end if;
      end loop;
    end if;
    v_amounts := v_amounts || coalesce(v_a, 0);
    v_tiers := v_tiers || v_tier;
  end loop;

  -- 2. The split (percent of the rule amount for each person).
  if v_n = 1 or v_split = 'single' then
    v_split := 'single';
  elsif v_split = 'lead' then
    select count(*) into v_lead_n from jsonb_array_elements(p_earners) x where coalesce((x ->> 'is_lead')::boolean, false);
    if v_lead_n <> 1 then
      v_split := 'equal';
    end if;
  elsif v_split = 'percent' then
    select sum((x ->> 'share_percent')::numeric), bool_and(x ->> 'share_percent' is not null)
    into v_sum, v_same from jsonb_array_elements(p_earners) x;
    if not coalesce(v_same, false) or coalesce(v_sum, 0) <= 0 then
      v_split := 'equal';
      v_note := 'shares_not_set';
    elsif v_sum <> 100 then
      v_note := 'shares_scaled';
    end if;
  else
    v_split := 'equal';
  end if;

  for v_i in 1..v_n loop
    v_e := p_earners -> (v_i - 1);
    v_shares := v_shares || case v_split
      when 'single' then 100::numeric
      when 'lead' then case when coalesce((v_e ->> 'is_lead')::boolean, false) then coalesce(p_lead_percent, 50)
                            else (100 - coalesce(p_lead_percent, 50)) / (v_n - 1) end
      when 'percent' then (v_e ->> 'share_percent')::numeric * 100 / v_sum
      else 100::numeric / v_n end;
  end loop;

  -- 3. Amounts. When everyone's rule amount is the same (always, except tiers), the job's amount is
  -- shared out to the penny: round down, then the left-over pennies go to the largest remainders
  -- (earlier people first on a tie), so the lines add up to the rule amount exactly.
  select count(distinct a) = 1 into v_same from unnest(v_amounts) a;
  if v_split <> 'single' and v_same then
    v_total := v_amounts[1];
    for v_i in 1..v_n loop
      v_alloc := v_alloc || floor(v_total * v_shares[v_i]) / 100;
      v_rem := v_rem || (v_total * v_shares[v_i] / 100 - floor(v_total * v_shares[v_i]) / 100);
    end loop;
    v_left := round((v_total - (select sum(a) from unnest(v_alloc) a)) * 100)::integer;
    select array_agg(i order by r desc, i) into v_order
    from unnest(v_rem) with ordinality as x(r, i);
    for v_i in 1..greatest(v_left, 0) loop
      v_alloc[v_order[v_i]] := v_alloc[v_order[v_i]] + 0.01;
    end loop;
  else
    for v_i in 1..v_n loop
      v_alloc := v_alloc || round(v_amounts[v_i] * v_shares[v_i] / 100, 2);
    end loop;
  end if;

  for v_i in 1..v_n loop
    v_e := p_earners -> (v_i - 1);
    v_out := v_out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'staff_id', v_e -> 'staff_id', 'label', v_e -> 'label', 'is_lead', coalesce((v_e ->> 'is_lead')::boolean, false),
      'measure', v_e -> 'measure', 'tier', v_tiers[v_i], 'rule_amount', v_amounts[v_i],
      'share_percent', round(v_shares[v_i], 2), 'amount', round(v_alloc[v_i], 2), 'split', v_split, 'note', v_note)));
  end loop;
  return v_out;
end;
$$;

-- ---------------------------------------------------------------------------
-- Reading a job for the calculation
-- ---------------------------------------------------------------------------

-- What a person has done this calendar month (tenant time zone) up to and including a moment, for a
-- tiered rule: completed jobs in the rule's workspaces and branches that the person earns from
-- (as team member or first-entry person, as the rule says), counted or summed by recorded sales.
create or replace function app.incentive_measure(p_rule jsonb, p_tenant_id uuid, p_staff_id uuid, p_at timestamptz)
returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tz     text := (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_tenant_id);
  v_start  timestamptz;
  v_ws     uuid[] := array(select jsonb_array_elements_text(p_rule -> 'workspace_ids')::uuid);
  v_br     uuid[] := array(select jsonb_array_elements_text(coalesce(p_rule -> 'branch_ids', '[]'))::uuid);
  v_all_br boolean := coalesce((p_rule ->> 'is_all_branches')::boolean, true);
  v_first  boolean := p_rule ->> 'who_earns' = 'first_entry';
  v_out    numeric;
begin
  v_start := (date_trunc('month', p_at at time zone v_tz)) at time zone v_tz;
  with jobs as (
    select j.id from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at >= v_start and j.completed_at <= p_at
      and j.cancelled_at is null
      and j.workspace_id = any (v_ws) and (v_all_br or j.branch_id = any (v_br))
      and ((v_first and j.first_entry_by = p_staff_id)
           or (not v_first and exists (select 1 from public.job_assignments a
                                       where a.tenant_id = p_tenant_id and a.job_id = j.id
                                         and a.staff_id = p_staff_id and a.removed_at is null)))
  )
  select case when p_rule ->> 'tier_measure' = 'sales_this_month'
              then coalesce((select sum(r.amount) from public.invoice_rows r
                             where r.tenant_id = p_tenant_id and r.job_id in (select id from jobs)), 0)
              else (select count(*) from jobs)::numeric end
  into v_out;
  return v_out;
end;
$$;

-- Who gets what from one rule for one job, worked out from the job as it is now.
-- Returns {applies, reason, sales, split, lines: [...]}; "applies" false with a reason when the rule
-- does not cover this job (workspace, branch, dates, not completed).
create or replace function app.incentive_job_calc(p_rule jsonb, p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job       public.jobs;
  v_ws        public.workspaces;
  v_tz        text;
  v_day       date;
  v_sales     numeric;
  v_earners   jsonb;
  v_split     text;
  v_roles     uuid[] := array(select jsonb_array_elements_text(coalesce(p_rule -> 'role_ids', '[]'))::uuid);
  v_all_roles boolean := coalesce((p_rule ->> 'is_all_roles')::boolean, true);
  v_tiered    boolean := p_rule ->> 'basis' = 'tiered';
  v_rule_id   uuid := nullif(p_rule ->> 'id', '')::uuid;
  v_paid      boolean;
begin
  select * into v_job from public.jobs j where j.id = p_job_id;
  if v_job.id is null or v_job.tenant_id is distinct from (p_rule ->> 'tenant_id')::uuid then
    return jsonb_build_object('applies', false, 'reason', 'not_found', 'lines', '[]'::jsonb);
  end if;
  if v_job.completed_at is null or v_job.cancelled_at is not null then
    return jsonb_build_object('applies', false, 'reason', 'not_completed', 'lines', '[]'::jsonb);
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  v_day := (v_job.completed_at at time zone v_tz)::date;
  if not (p_rule -> 'workspace_ids') ? v_job.workspace_id::text then
    return jsonb_build_object('applies', false, 'reason', 'other_workspace', 'lines', '[]'::jsonb);
  end if;
  if not coalesce((p_rule ->> 'is_all_branches')::boolean, true)
     and not (p_rule -> 'branch_ids') ? v_job.branch_id::text then
    return jsonb_build_object('applies', false, 'reason', 'other_branch', 'lines', '[]'::jsonb);
  end if;
  -- A rule that already has lines on this job keeps applying to it, whatever its dates now: moving
  -- a used rule's end date must never take back what it paid (DL-120). (A preview has no rule id.)
  v_paid := v_rule_id is not null and exists (
    select 1 from public.incentive_lines l
    where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_rule_id and l.status <> 'rejected');
  if not v_paid
     and (v_day < (p_rule ->> 'active_from')::date
          or (p_rule ->> 'active_to' is not null and v_day > (p_rule ->> 'active_to')::date)) then
    return jsonb_build_object('applies', false, 'reason', 'outside_dates', 'lines', '[]'::jsonb);
  end if;

  select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  v_sales := app.money_job_invoice_amount(v_job.tenant_id, v_job.id);

  if p_rule ->> 'who_earns' = 'first_entry' then
    v_split := 'single';
    select coalesce(jsonb_agg(jsonb_build_object(
             'staff_id', sp.id, 'label', sp.full_name, 'is_lead', false,
             'measure', case when v_tiered then app.incentive_measure(p_rule, v_job.tenant_id, sp.id, v_job.completed_at) end)),
           '[]'::jsonb)
    into v_earners
    from public.staff_profiles sp
    where sp.tenant_id = v_job.tenant_id and sp.id = v_job.first_entry_by
      -- Someone the rule already paid on this job stays an earner after a role change (DL-120).
      and (v_all_roles or sp.role_id = any (v_roles) or exists (select 1 from public.incentive_lines l
                                              where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                                                and l.rule_id = v_rule_id and l.staff_id = sp.id and l.status <> 'rejected'));
  else
    v_split := case when v_ws.is_lead_worker_used then 'lead'
                    when v_ws.team_split = 'set_percentages' then 'percent'
                    else 'equal' end;
    select coalesce(jsonb_agg(jsonb_build_object(
             'staff_id', x.staff_id, 'label', x.full_name, 'is_lead', x.is_lead_worker,
             'share_percent', x.share_percent,
             'measure', case when v_tiered then app.incentive_measure(p_rule, v_job.tenant_id, x.staff_id, v_job.completed_at) end)
             order by x.is_lead_worker desc, x.assignment_role = 'assigned' desc, x.full_name, x.staff_id),
           '[]'::jsonb)
    into v_earners
    from (
      select a.staff_id, a.is_lead_worker, a.assignment_role, sp.full_name, s.share_percent
      from public.job_assignments a
      join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
      left join public.incentive_job_shares s on s.tenant_id = a.tenant_id and s.job_id = a.job_id and s.staff_id = a.staff_id
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null
        and (v_all_roles or sp.role_id = any (v_roles) or exists (select 1 from public.incentive_lines l
                                              where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                                                and l.rule_id = v_rule_id and l.staff_id = a.staff_id and l.status <> 'rejected'))
    ) x;
  end if;

  return jsonb_build_object('applies', true, 'sales', v_sales, 'split', v_split, 'earned_on', v_day,
                            'lines', app.incentive_math(p_rule, v_sales, v_earners, v_split, v_ws.lead_worker_share_percent));
end;
$$;

-- ---------------------------------------------------------------------------
-- Making the lines of one job match the calculation
-- ---------------------------------------------------------------------------

create or replace function app.incentive_recalc_job(p_job_id uuid, p_reason text) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_tz       text;
  v_today    date;
  v_rule     public.incentive_rules;
  v_calc     jsonb;
  v_line     jsonb;
  v_key      record;
  v_open     numeric;
  v_settled  numeric;
  v_due      numeric;
  v_new      numeric;
  v_status   text;
  v_was_settled boolean;
  v_made     integer := 0;
  v_due_all  jsonb := '[]'::jsonb;
  v_d        jsonb;
begin
  -- One recalculation of a job at a time (two edits saved at once cannot both add a line): lock the
  -- job's row. A row lock, not an advisory lock, so a bulk change of thousands of jobs in one
  -- transaction does not fill the shared lock table (max_locks_per_transaction). "No key update",
  -- not "update": an invoice row or assignment being added already holds the light key-share lock
  -- on its job, and a full update lock would make two such saves deadlock (review R1).
  select * into v_job from public.jobs j where j.id = p_job_id for no key update;
  if v_job.id is null then
    return 0;
  end if;
  -- Nothing to do for a job that is not completed and never had a line (the common case).
  if v_job.completed_at is null
     and not exists (select 1 from public.incentive_lines l where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id) then
    return 0;
  end if;

  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  v_today := (now() at time zone v_tz)::date;

  if v_job.completed_at is not null and v_job.cancelled_at is null then
    for v_rule in
      select r.* from public.incentive_rules r
      where r.tenant_id = v_job.tenant_id and r.workspace_ids @> array[v_job.workspace_id]
        and (r.is_active
             or exists (select 1 from public.incentive_lines l
                        where l.tenant_id = r.tenant_id and l.job_id = v_job.id and l.rule_id = r.id))
      order by r.created_at, r.id
    loop
      v_calc := app.incentive_job_calc(app.incentive_rule_json(v_rule), v_job.id);
      if (v_calc ->> 'applies')::boolean then
        for v_line in select x from jsonb_array_elements(v_calc -> 'lines') x loop
          v_due_all := v_due_all || jsonb_build_array(jsonb_build_object(
            'rule_id', v_rule.id, 'staff_id', v_line -> 'staff_id', 'amount', v_line -> 'amount',
            'earned_on', v_calc -> 'earned_on',
            'calc', v_line || jsonb_strip_nulls(jsonb_build_object(
                      'rule_name', v_rule.rule_name, 'basis', v_rule.basis, 'sales', v_calc -> 'sales',
                      'percent', v_rule.percent, 'flat_amount', v_rule.flat_amount, 'tier_measure', v_rule.tier_measure))));
        end loop;
      end if;
    end loop;
  end if;

  for v_key in
    select k.rule_id, k.staff_id from (
      select (d ->> 'rule_id')::uuid as rule_id, (d ->> 'staff_id')::uuid as staff_id from jsonb_array_elements(v_due_all) d
      union
      select l.rule_id, l.staff_id from public.incentive_lines l where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
    ) k
    order by k.rule_id, k.staff_id
  loop
    -- A line an approver rejected stays rejected: nothing more for this person from this rule (DL-116).
    continue when exists (select 1 from public.incentive_lines l
                          where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id
                            and l.staff_id = v_key.staff_id and l.status = 'rejected' and l.decided_by is not null);
    select coalesce(sum(l.amount) filter (where l.status = 'settled'), 0),
           coalesce(sum(l.amount) filter (where l.status in ('pending_approval', 'approved')), 0)
    into v_settled, v_open
    from public.incentive_lines l
    where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id and l.staff_id = v_key.staff_id;
    v_d := (select d from jsonb_array_elements(v_due_all) d
            where (d ->> 'rule_id')::uuid = v_key.rule_id and (d ->> 'staff_id')::uuid = v_key.staff_id limit 1);
    v_due := coalesce((v_d ->> 'amount')::numeric, 0);
    continue when v_due = v_settled + v_open;

    update public.incentive_lines l
    set status = 'rejected', reject_reason = p_reason, decided_at = now(), decided_by = null
    where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id
      and l.staff_id = v_key.staff_id and l.status in ('pending_approval', 'approved');

    v_new := v_due - v_settled;
    if v_new <> 0 then
      v_was_settled := exists (select 1 from public.incentive_lines l
                               where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                                 and l.rule_id = v_key.rule_id and l.staff_id = v_key.staff_id and l.status = 'settled');
      select case when sp.is_incentive_approval_needed then 'pending_approval' else 'approved' end
      into v_status from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = v_key.staff_id;
      insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount,
                                          status, earned_on, calc, decided_at, created_by)
      select v_job.tenant_id, v_job.branch_id, v_job.workspace_id, v_job.id, v_key.rule_id, v_key.staff_id,
             case when v_was_settled then 'correction' else 'earning' end,
             v_new, v_status,
             -- A correction after a payout belongs to today; a first earning to the job's day (review N1).
             case when v_was_settled then v_today else coalesce((v_d ->> 'earned_on')::date, v_today) end,
             coalesce(v_d -> 'calc', '{}'::jsonb) || jsonb_build_object('reason', p_reason, 'due', v_due, 'settled_before', v_settled),
             case when v_status = 'approved' then now() end,
             -- Whoever's action made the line, when they are of this company (a background run: nobody).
             (select sp.id from public.staff_profiles sp
              where sp.tenant_id = v_job.tenant_id and sp.id = app.current_staff_id());
      v_made := v_made + 1;
      update public.incentive_rules r set first_used_at = now()
      where r.tenant_id = v_job.tenant_id and r.id = v_key.rule_id and r.first_used_at is null;
    end if;
  end loop;
  return v_made;
end;
$$;

comment on function app.incentive_recalc_job(uuid, text) is
  'Makes the incentive lines of one job match the calculation now: open lines replaced, settled lines corrected.';

-- ---------------------------------------------------------------------------
-- When lines are worked out
-- ---------------------------------------------------------------------------

-- The job: Completed, or cancelled (or reopened) after it.
create or replace function app.tg_jobs_incentives() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.completed_at is distinct from old.completed_at or new.cancelled_at is distinct from old.cancelled_at then
    perform app.incentive_recalc_job(new.id,
      case when new.cancelled_at is not null then 'Job cancelled'
           when new.completed_at is null then 'Job reopened'
           else 'Job completed' end);
  end if;
  return null;
end;
$$;

create trigger jobs_incentives after update of completed_at, cancelled_at on public.jobs
  for each row execute function app.tg_jobs_incentives();

-- After Completed: invoice rows (amount changes are new rows), the team, and the shares.
create or replace function app.tg_incentive_job_changed() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.jobs j where j.id = new.job_id and j.completed_at is not null) then
    perform app.incentive_recalc_job(new.job_id, tg_argv[0]);
  end if;
  return null;
end;
$$;

create trigger invoice_rows_incentives after insert on public.invoice_rows
  for each row execute function app.tg_incentive_job_changed('Recalculated: invoice changed');
create trigger job_assignments_incentives after insert or update on public.job_assignments
  for each row execute function app.tg_incentive_job_changed('Recalculated: team changed');
create trigger incentive_job_shares_incentives after insert or update on public.incentive_job_shares
  for each row execute function app.tg_incentive_job_changed('Recalculated: shares changed');

revoke execute on function app.incentive_rule_json(public.incentive_rules), app.incentive_math(jsonb, numeric, jsonb, text, numeric),
  app.incentive_measure(jsonb, uuid, uuid, timestamptz), app.incentive_job_calc(jsonb, uuid),
  app.incentive_recalc_job(uuid, text)
from public, anon, authenticated;
revoke execute on function app.tg_jobs_incentives(), app.tg_incentive_job_changed() from public, anon;
grant execute on function app.tg_jobs_incentives(), app.tg_incentive_job_changed() to authenticated, service_role;
grant execute on all functions in schema app to service_role;
