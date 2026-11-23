-- P1 earnings 5/5: what the earnings screens read (Phase 1 section 10.1). Tier C (permissions, money).
--
-- Reads are security definer functions that signed-in users call directly (they change nothing).
-- Each checks the permission itself and returns only what the person may see, with the same rules as
-- the row level security of migration 3/5. Lists are worked out once per call, not once per row.

-- ---------------------------------------------------------------------------
-- Rule editor
-- ---------------------------------------------------------------------------

-- The choices the rule editor offers: workspaces (with their team split), branches and roles.
create or replace function public.earnings_options() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.has_permission('earnings.manage_rules'), false) then
    return null;
  end if;
  return jsonb_build_object(
    'today', app.tenant_today(v_tenant),
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
                     'id', w.id, 'name', w.display_name, 'is_active', w.is_active, 'team_split', w.team_split,
                     'is_lead_worker_used', w.is_lead_worker_used, 'lead_worker_share_percent', w.lead_worker_share_percent)
                     order by w.sort_order, w.display_name)
                   from public.workspaces w where w.tenant_id = v_tenant), '[]'),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'is_active', b.is_active)
                     order by b.name)
                   from public.branches b where b.tenant_id = v_tenant), '[]'),
    'roles', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name) order by r.name)
                   from public.roles r where r.tenant_id = v_tenant), '[]'));
end;
$$;

create or replace function public.earnings_rules() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date;
begin
  if v_tenant is null or not coalesce(app.has_permission('earnings.manage_rules'), false) then
    return null;
  end if;
  v_today := app.tenant_today(v_tenant);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', r.id, 'rule_name', r.rule_name, 'basis', r.basis, 'who_earns', r.who_earns,
             'percent', r.percent, 'flat_amount', r.flat_amount, 'tier_measure', r.tier_measure,
             'active_from', r.active_from, 'active_to', r.active_to, 'is_active', r.is_active,
             'is_used', r.first_used_at is not null,
             'is_current', r.is_active and r.active_from <= v_today and (r.active_to is null or r.active_to >= v_today),
             'workspace_names', (select coalesce(jsonb_agg(w.display_name order by w.sort_order, w.display_name), '[]')
                                 from public.workspaces w where w.tenant_id = r.tenant_id and w.id = any (r.workspace_ids)),
             'is_all_branches', r.is_all_branches, 'branch_count', cardinality(r.branch_ids),
             'line_count', (select count(*) from public.incentive_lines l where l.tenant_id = r.tenant_id and l.rule_id = r.id))
           order by r.is_active desc, lower(r.rule_name))
    from public.incentive_rules r where r.tenant_id = v_tenant), '[]');
end;
$$;

create or replace function public.earnings_rule(p_rule_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_rule   public.incentive_rules;
begin
  if v_tenant is null or not coalesce(app.has_permission('earnings.manage_rules'), false) then
    return null;
  end if;
  select * into v_rule from public.incentive_rules r where r.tenant_id = v_tenant and r.id = p_rule_id;
  if v_rule.id is null then
    return null;
  end if;
  return app.incentive_rule_json(v_rule) - 'tenant_id' || jsonb_build_object('is_used', v_rule.first_used_at is not null);
end;
$$;

-- The preview box (Phase 1 section 10.1): the rule as typed in the editor (saved or not), and
-- either a past job (by its number) or a typed amount with a team size. Uses the same calculation
-- as the real run, so it shows the same amount the real line gets.
create or replace function public.earnings_preview(p_rule jsonb, p_job_number text default null, p_amount text default null,
                                                   p_team_size integer default 1, p_with_lead boolean default false,
                                                   p_month_so_far text default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_rule    jsonb;
  v_job     public.jobs;
  v_ws      public.workspaces;
  v_sales   numeric;
  v_n       integer := least(greatest(coalesce(p_team_size, 1), 1), 10);
  v_split   text;
  v_measure numeric;
  v_earners jsonb := '[]'::jsonb;
  v_i       integer;
  v_calc    jsonb;
begin
  if v_tenant is null or not coalesce(app.has_permission('earnings.manage_rules'), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner manages incentive rules.', '42501');
  end if;
  v_rule := app.incentive_parse_rule(coalesce(p_rule, '{}'::jsonb), v_tenant);

  if nullif(btrim(p_job_number), '') is not null then
    select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.job_number = upper(btrim(p_job_number));
    if v_job.id is null then
      perform app.jobs_fail('job_not_found', 'No job has this number.');
    end if;
    v_calc := app.incentive_job_calc(v_rule, v_job.id);
    return v_calc || jsonb_build_object('mode', 'job', 'job_number', v_job.job_number);
  end if;

  v_sales := app.earnings_number(coalesce(p_amount, '0'), 'amount_invalid');
  select * into v_ws from public.workspaces w
  where w.tenant_id = v_tenant and w.id = (v_rule -> 'workspace_ids' ->> 0)::uuid;
  if v_rule ->> 'basis' = 'tiered' then
    v_measure := app.earnings_number(coalesce(nullif(p_month_so_far, ''), '1'), 'measure_invalid');
  end if;
  if v_rule ->> 'who_earns' = 'first_entry' then
    v_n := 1;
    v_split := 'single';
  else
    v_split := case when v_ws.is_lead_worker_used then 'lead' else 'equal' end;
  end if;
  for v_i in 1..v_n loop
    v_earners := v_earners || jsonb_build_array(jsonb_build_object(
      'label', 'person_' || v_i, 'is_lead', coalesce(p_with_lead, false) and v_i = 1 and v_split = 'lead',
      'measure', v_measure));
  end loop;
  return jsonb_build_object('mode', 'amount', 'applies', true, 'sales', v_sales,
                            'split', case when v_n = 1 then 'single' else v_split end,
                            'lines', app.incentive_math(v_rule, v_sales, v_earners, v_split, v_ws.lead_worker_share_percent));
end;
$$;

-- ---------------------------------------------------------------------------
-- Lines
-- ---------------------------------------------------------------------------

-- One line as the screens show it.
create or replace function app.earnings_line_json(p_line public.incentive_lines, p_job_number text, p_staff_name text,
                                                  p_rule_name text, p_branch_name text) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_line.id, 'job_id', p_line.job_id, 'job_number', p_job_number, 'staff_id', p_line.staff_id,
    'staff_name', p_staff_name, 'rule_id', p_line.rule_id, 'rule_name', p_rule_name, 'branch_name', p_branch_name,
    'line_kind', p_line.line_kind, 'amount', p_line.amount, 'status', p_line.status, 'earned_on', p_line.earned_on,
    'reject_reason', p_line.reject_reason, 'is_system_rejection', p_line.status = 'rejected' and p_line.decided_by is null,
    'decided_at', p_line.decided_at, 'settled_at', p_line.settled_at, 'settle_note', p_line.settle_note,
    'share_percent', p_line.calc -> 'share_percent', 'sales', p_line.calc -> 'sales', 'basis', p_line.calc -> 'basis',
    'is_lead', p_line.calc -> 'is_lead', 'tier', p_line.calc -> 'tier', 'note', p_line.calc -> 'note',
    'created_at', p_line.created_at)
$$;

-- Month filter "2026-11" -> first and last day; anything else -> no filter.
create or replace function app.earnings_month(p_month text, out first_day date, out last_day date)
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then
    first_day := (p_month || '-01')::date;
    last_day := (first_day + interval '1 month' - interval '1 day')::date;
  end if;
end;
$$;

-- The incentive lines screen (OW, BM for their branches, approvers, settlers): filters by person,
-- status, month and branch; at most 500 lines, newest first; totals by status over the whole filter.
create or replace function public.earnings_lines(p_status text default null, p_staff_id uuid default null,
                                                 p_month text default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_branches uuid[];
  v_approvees uuid[];
  v_owner    boolean;
  v_approve  boolean;
  v_settle   boolean;
  v_m        record;
begin
  if v_tenant is null or v_me is null then
    return null;
  end if;
  v_owner := coalesce(app.is_owner(), false);
  v_approve := coalesce(app.has_permission('earnings.approve'), false);
  v_settle := coalesce(app.has_permission('earnings.mark_settled'), false);
  v_branches := app.earnings_branch_ids();
  v_approvees := app.earnings_approvee_ids();
  if not (v_approve or v_settle) then
    return null;
  end if;
  select * into v_m from app.earnings_month(p_month);

  return (
    with visible as (
      select l.* from public.incentive_lines l
      where l.tenant_id = v_tenant
        and (l.branch_id = any (v_branches) or l.staff_id = any (v_approvees))
        and (p_status is null or l.status = p_status)
        and (p_staff_id is null or l.staff_id = p_staff_id)
        and (p_branch_id is null or l.branch_id = p_branch_id)
        and (v_m.first_day is null or l.earned_on between v_m.first_day and v_m.last_day)
    ),
    page as (
      select v.* from visible v order by v.earned_on desc, v.created_at desc, v.id limit 500
    )
    select jsonb_build_object(
      'lines', coalesce((
        select jsonb_agg(app.earnings_line_json(p, j.job_number, s.full_name, r.rule_name, b.name)
                         || jsonb_build_object(
                              'can_decide', p.status = 'pending_approval' and (v_owner or (v_approve and p.staff_id <> v_me)),
                              'can_settle', p.status = 'approved' and (v_owner or (v_settle and p.staff_id <> v_me
                                                                                   and p.branch_id = any (v_branches))))
                         order by p.earned_on desc, p.created_at desc, p.id)
        from page p
        join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        join public.staff_profiles s on s.tenant_id = p.tenant_id and s.id = p.staff_id
        join public.incentive_rules r on r.tenant_id = p.tenant_id and r.id = p.rule_id
        join public.branches b on b.tenant_id = p.tenant_id and b.id = p.branch_id), '[]'),
      'totals', (select jsonb_build_object(
                   'pending_approval', coalesce(sum(amount) filter (where status = 'pending_approval'), 0),
                   'approved', coalesce(sum(amount) filter (where status = 'approved'), 0),
                   'settled', coalesce(sum(amount) filter (where status = 'settled'), 0),
                   'rejected', coalesce(sum(amount) filter (where status = 'rejected'), 0),
                   'count', count(*))
                 from visible),
      'people', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name) order by s.full_name)
                          from public.staff_profiles s
                          where s.tenant_id = v_tenant
                            and s.id in (select l.staff_id from public.incentive_lines l
                                         where l.tenant_id = v_tenant
                                           and (l.branch_id = any (v_branches) or l.staff_id = any (v_approvees)))), '[]'),
      'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                            from public.branches b where b.tenant_id = v_tenant and b.id = any (v_branches)), '[]'),
      'can_approve', v_approve or v_owner, 'can_settle', v_settle or v_owner, 'is_truncated',
      (select count(*) from visible) > 500));
end;
$$;

-- My earnings (every staff member with "View own incentives"): own lines of a month and totals.
create or replace function public.earnings_mine(p_month text default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_m      record;
  v_month  text := coalesce(nullif(p_month, ''), to_char(app.tenant_today(app.current_tenant_id()), 'YYYY-MM'));
begin
  if v_tenant is null or v_me is null or not coalesce(app.has_permission('earnings.view_own'), false) then
    return null;
  end if;
  select * into v_m from app.earnings_month(v_month);
  if v_m.first_day is null then
    perform app.jobs_fail('value_invalid', 'Choose a month.', '22023');
  end if;
  return (
    with mine as (
      select l.* from public.incentive_lines l
      where l.tenant_id = v_tenant and l.staff_id = v_me and l.earned_on between v_m.first_day and v_m.last_day
    )
    select jsonb_build_object(
      'month', v_month,
      'lines', coalesce((select jsonb_agg(app.earnings_line_json(m, j.job_number, null, r.rule_name, b.name)
                                          order by m.earned_on desc, m.created_at desc, m.id)
                         from mine m
                         join public.jobs j on j.tenant_id = m.tenant_id and j.id = m.job_id
                         join public.incentive_rules r on r.tenant_id = m.tenant_id and r.id = m.rule_id
                         join public.branches b on b.tenant_id = m.tenant_id and b.id = m.branch_id), '[]'),
      'totals', (select jsonb_build_object(
                   'pending_approval', coalesce(sum(amount) filter (where status = 'pending_approval'), 0),
                   'approved', coalesce(sum(amount) filter (where status = 'approved'), 0),
                   'settled', coalesce(sum(amount) filter (where status = 'settled'), 0),
                   'rejected', coalesce(sum(amount) filter (where status = 'rejected'), 0))
                 from mine),
      -- Approved but not yet paid, over every month: what the company still owes the person.
      'unpaid_total', (select coalesce(sum(l.amount), 0) from public.incentive_lines l
                       where l.tenant_id = v_tenant and l.staff_id = v_me and l.status = 'approved')));
end;
$$;

-- The incentives part of a job sheet: the lines of this job the person may see, and the team shares
-- (when the workspace uses "Set percentages").
create or replace function public.earnings_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_job      public.jobs;
  v_ws       public.workspaces;
  v_branches uuid[];
  v_approvees uuid[];
  v_own      boolean;
begin
  if v_tenant is null or v_me is null then
    return null;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or not coalesce(app.can_see_job(v_job.branch_id, v_job.id), false) then
    return null;
  end if;
  select * into v_ws from public.workspaces w where w.tenant_id = v_tenant and w.id = v_job.workspace_id;
  v_branches := app.earnings_branch_ids();
  v_approvees := app.earnings_approvee_ids();
  v_own := coalesce(app.has_permission('earnings.view_own'), false);
  return jsonb_build_object(
    'lines', coalesce((
      select jsonb_agg(app.earnings_line_json(l, v_job.job_number, s.full_name, r.rule_name, null)
                       order by l.created_at, l.id)
      from public.incentive_lines l
      join public.staff_profiles s on s.tenant_id = l.tenant_id and s.id = l.staff_id
      join public.incentive_rules r on r.tenant_id = l.tenant_id and r.id = l.rule_id
      where l.tenant_id = v_tenant and l.job_id = v_job.id
        and (l.branch_id = any (v_branches) or l.staff_id = any (v_approvees) or (v_own and l.staff_id = v_me))), '[]'),
    'shares', case when v_ws.team_split = 'set_percentages' and not v_ws.is_lead_worker_used then jsonb_build_object(
      'can_edit', app.earnings_may_set_shares(v_job),
      'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'name', s.full_name,
                                                            'share_percent', sh.share_percent)
                                         order by a.assignment_role = 'assigned' desc, s.full_name)
                        from public.job_assignments a
                        join public.staff_profiles s on s.tenant_id = a.tenant_id and s.id = a.staff_id
                        left join public.incentive_job_shares sh on sh.tenant_id = a.tenant_id and sh.job_id = a.job_id
                                                                and sh.staff_id = a.staff_id
                        where a.tenant_id = v_tenant and a.job_id = v_job.id and a.removed_at is null), '[]')) end);
end;
$$;

revoke execute on function app.earnings_line_json(public.incentive_lines, text, text, text, text),
  app.earnings_month(text) from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.earnings_options(), public.earnings_rules(), public.earnings_rule(uuid),
  public.earnings_preview(jsonb, text, text, integer, boolean, text),
  public.earnings_lines(text, uuid, text, uuid), public.earnings_mine(text), public.earnings_job(uuid)
from public, anon;
grant execute on function public.earnings_options(), public.earnings_rules(), public.earnings_rule(uuid),
  public.earnings_preview(jsonb, text, text, integer, boolean, text),
  public.earnings_lines(text, uuid, text, uuid), public.earnings_mine(text), public.earnings_job(uuid)
to authenticated, service_role;
