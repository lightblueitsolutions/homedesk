-- P1 earnings 4/5: every earnings action, and the one server-only door they go through.
-- Tier C (money, permissions). Phase 1 section 10; decisions DL-110 to DL-119.
--
-- Same design as the money and jobs doors: every action is a security definer function in the app
-- schema that signed-in users cannot call; only public.earnings_action can, and only the HomeDesk
-- server can call that (with the person's live session and the verified visitor address). Each
-- action checks, itself: signed in, same tenant, the permission and its branch scope, and the rule.
-- Refusals carry a short key in HINT that the screen turns into words.

-- ---------------------------------------------------------------------------
-- A rule from the editor, checked and tidied (the save and the preview both use it)
-- ---------------------------------------------------------------------------

create or replace function app.earnings_uuid_list(p_value jsonb) returns uuid[]
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return '{}';
  end if;
  if jsonb_typeof(p_value) <> 'array' then
    perform app.jobs_fail('value_invalid', 'A list is not valid.', '22023');
  end if;
  return array(select distinct x::uuid from jsonb_array_elements_text(p_value) x order by 1);
end;
$$;

-- A number from the screen: plain, at most two decimals, not negative, below 100 crore.
create or replace function app.earnings_number(p_value text, p_key text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then
    perform app.jobs_fail(p_key, 'Type a number with at most two decimals.');
  end if;
  return p_value::numeric(14, 2);
end;
$$;

create or replace function app.incentive_parse_rule(p_args jsonb, p_tenant_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_name      text := btrim(coalesce(p_args ->> 'rule_name', ''));
  v_ws        uuid[] := app.earnings_uuid_list(p_args -> 'workspace_ids');
  v_all_br    boolean := coalesce((p_args ->> 'is_all_branches')::boolean, true);
  v_br        uuid[] := case when v_all_br then '{}'::uuid[] else app.earnings_uuid_list(p_args -> 'branch_ids') end;
  v_all_roles boolean := coalesce((p_args ->> 'is_all_roles')::boolean, true);
  v_roles     uuid[] := case when v_all_roles then '{}'::uuid[] else app.earnings_uuid_list(p_args -> 'role_ids') end;
  v_who       text := coalesce(p_args ->> 'who_earns', 'job_team');
  v_basis     text := coalesce(p_args ->> 'basis', 'flat_per_job');
  v_percent   numeric;
  v_flat      numeric;
  v_measure   text;
  v_from      date;
  v_to        date;
  v_tiers     jsonb := '[]'::jsonb;
  v_t         jsonb;
  v_prev_to   numeric;
  v_last_open boolean := false;
  v_f         numeric;
  v_tt        numeric;
  v_amt       numeric;
  v_pct       numeric;
begin
  if char_length(v_name) not between 2 and 80 then
    perform app.jobs_fail('rule_name_invalid', 'Give the rule a name of 2 to 80 characters.');
  end if;
  if cardinality(v_ws) = 0 then
    perform app.jobs_fail('workspaces_required', 'Choose at least one workspace.');
  end if;
  if not v_all_br and cardinality(v_br) = 0 then
    perform app.jobs_fail('branches_required', 'Choose at least one branch, or all branches.');
  end if;
  if not v_all_roles and cardinality(v_roles) = 0 then
    perform app.jobs_fail('roles_required', 'Choose at least one role, or all roles.');
  end if;
  if exists (select 1 from unnest(v_ws) x where not exists (select 1 from public.workspaces w where w.tenant_id = p_tenant_id and w.id = x))
     or exists (select 1 from unnest(v_br) x where not exists (select 1 from public.branches b where b.tenant_id = p_tenant_id and b.id = x))
     or exists (select 1 from unnest(v_roles) x where not exists (select 1 from public.roles r where r.tenant_id = p_tenant_id and r.id = x)) then
    perform app.jobs_fail('rule_scope_invalid', 'Choose workspaces, branches and roles of your company.');
  end if;
  if v_who not in ('job_team', 'first_entry') then
    perform app.jobs_fail('value_invalid', 'Choose who earns.', '22023');
  end if;

  if v_basis = 'percent_of_sales' then
    v_percent := app.earnings_number(p_args ->> 'percent', 'percent_invalid');
    if v_percent <= 0 or v_percent > 100 then
      perform app.jobs_fail('percent_invalid', 'Type a percentage above 0 and up to 100.');
    end if;
  elsif v_basis = 'flat_per_job' then
    v_flat := app.earnings_number(p_args ->> 'flat_amount', 'amount_invalid');
    if v_flat <= 0 then
      perform app.jobs_fail('amount_invalid', 'Type an amount above zero.');
    end if;
  elsif v_basis = 'tiered' then
    v_measure := coalesce(p_args ->> 'tier_measure', 'jobs_this_month');
    if v_measure not in ('jobs_this_month', 'sales_this_month') then
      perform app.jobs_fail('value_invalid', 'Choose what the tiers count.', '22023');
    end if;
    if jsonb_typeof(p_args -> 'tiers') is distinct from 'array'
       or jsonb_array_length(p_args -> 'tiers') not between 1 and 20 then
      perform app.jobs_fail('tiers_invalid', 'Add 1 to 20 tiers.');
    end if;
    for v_t in select x from jsonb_array_elements(p_args -> 'tiers') x loop
      if v_last_open then
        perform app.jobs_fail('tiers_invalid', 'Only the last tier can be open-ended.');
      end if;
      v_f := app.earnings_number(v_t ->> 'from_value', 'tiers_invalid');
      v_tt := case when nullif(v_t ->> 'to_value', '') is null then null
                   else app.earnings_number(v_t ->> 'to_value', 'tiers_invalid') end;
      v_amt := case when nullif(v_t ->> 'tier_amount', '') is null then null
                    else app.earnings_number(v_t ->> 'tier_amount', 'tiers_invalid') end;
      v_pct := case when nullif(v_t ->> 'tier_percent', '') is null then null
                    else app.earnings_number(v_t ->> 'tier_percent', 'tiers_invalid') end;
      if (v_amt is null) = (v_pct is null) or v_pct > 100
         or (v_tt is not null and v_tt < v_f)
         or (v_prev_to is not null and v_f <= v_prev_to) then
        perform app.jobs_fail('tiers_invalid', 'Each tier needs a from, a to above the last tier''s, and an amount or a percentage.');
      end if;
      v_last_open := v_tt is null;
      v_prev_to := coalesce(v_tt, v_f);
      v_tiers := v_tiers || jsonb_build_array(jsonb_build_object('from_value', v_f, 'to_value', v_tt,
                                                                 'tier_amount', v_amt, 'tier_percent', v_pct));
    end loop;
  else
    perform app.jobs_fail('value_invalid', 'Choose a basis.', '22023');
  end if;

  v_from := coalesce(nullif(p_args ->> 'active_from', '')::date, app.tenant_today(p_tenant_id));
  v_to := nullif(p_args ->> 'active_to', '')::date;
  if v_to is not null and v_to < v_from then
    perform app.jobs_fail('dates_invalid', 'The end date must be on or after the start date.');
  end if;

  return jsonb_build_object(
    'tenant_id', p_tenant_id, 'rule_name', v_name,
    'is_all_branches', v_all_br, 'branch_ids', to_jsonb(v_br), 'workspace_ids', to_jsonb(v_ws),
    'who_earns', v_who, 'is_all_roles', v_all_roles, 'role_ids', to_jsonb(v_roles),
    'basis', v_basis, 'percent', v_percent, 'flat_amount', v_flat, 'tier_measure', v_measure,
    'active_from', v_from, 'active_to', v_to,
    'is_active', coalesce((p_args ->> 'is_active')::boolean, true), 'tiers', v_tiers);
end;
$$;

-- ---------------------------------------------------------------------------
-- Rules
-- ---------------------------------------------------------------------------

create or replace function app.earnings_save_rule(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_rule   jsonb;
  v_id     uuid := nullif(p_args ->> 'rule_id', '')::uuid;
  v_old    public.incentive_rules;
  v_t      jsonb;
  v_i      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('earnings.manage_rules'), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner manages incentive rules.', '42501');
  end if;
  v_rule := app.incentive_parse_rule(p_args, v_caller.tenant_id);

  if exists (select 1 from public.incentive_rules r
             where r.tenant_id = v_caller.tenant_id and lower(r.rule_name) = lower(v_rule ->> 'rule_name')
               and r.id is distinct from v_id) then
    perform app.jobs_fail('rule_name_taken', 'Another rule has this name.');
  end if;

  if v_id is null then
    insert into public.incentive_rules (tenant_id, rule_name, is_all_branches, branch_ids, workspace_ids, who_earns,
                                        is_all_roles, role_ids, basis, percent, flat_amount, tier_measure,
                                        active_from, active_to, is_active, created_by)
    values (v_caller.tenant_id, v_rule ->> 'rule_name', (v_rule ->> 'is_all_branches')::boolean,
            app.earnings_uuid_list(v_rule -> 'branch_ids'), app.earnings_uuid_list(v_rule -> 'workspace_ids'),
            v_rule ->> 'who_earns', (v_rule ->> 'is_all_roles')::boolean, app.earnings_uuid_list(v_rule -> 'role_ids'),
            v_rule ->> 'basis', (v_rule ->> 'percent')::numeric, (v_rule ->> 'flat_amount')::numeric,
            v_rule ->> 'tier_measure', (v_rule ->> 'active_from')::date, (v_rule ->> 'active_to')::date,
            (v_rule ->> 'is_active')::boolean, v_caller.staff_id)
    returning id into v_id;
  else
    select * into v_old from public.incentive_rules r where r.tenant_id = v_caller.tenant_id and r.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Rule not found.', 'P0002');
    end if;
    if v_old.first_used_at is not null then
      -- Used: only the name, the Active switch and the end date may change (DL-111).
      if app.incentive_rule_json(v_old) - array['id', 'rule_name', 'is_active', 'active_to']
         is distinct from v_rule - array['rule_name', 'is_active', 'active_to'] then
        perform app.jobs_fail('rule_used', 'This rule has made incentive lines, so its terms are fixed. Pause it and make a new rule.');
      end if;
      -- The end date may not move before a day the rule already paid for (DL-120).
      if (v_rule ->> 'active_to')::date < (select max(l.earned_on) from public.incentive_lines l
                                           where l.tenant_id = v_caller.tenant_id and l.rule_id = v_id
                                             and l.line_kind = 'earning' and l.status <> 'rejected') then
        perform app.jobs_fail('end_before_lines', 'This rule has already paid for jobs completed after that day. Pick a later end date.');
      end if;
      update public.incentive_rules r
      set rule_name = v_rule ->> 'rule_name', is_active = (v_rule ->> 'is_active')::boolean,
          active_to = (v_rule ->> 'active_to')::date
      where r.id = v_id;
      return jsonb_build_object('rule_id', v_id);
    end if;
    update public.incentive_rules r
    set rule_name = v_rule ->> 'rule_name', is_all_branches = (v_rule ->> 'is_all_branches')::boolean,
        branch_ids = app.earnings_uuid_list(v_rule -> 'branch_ids'),
        workspace_ids = app.earnings_uuid_list(v_rule -> 'workspace_ids'), who_earns = v_rule ->> 'who_earns',
        is_all_roles = (v_rule ->> 'is_all_roles')::boolean, role_ids = app.earnings_uuid_list(v_rule -> 'role_ids'),
        basis = v_rule ->> 'basis', percent = (v_rule ->> 'percent')::numeric,
        flat_amount = (v_rule ->> 'flat_amount')::numeric, tier_measure = v_rule ->> 'tier_measure',
        active_from = (v_rule ->> 'active_from')::date, active_to = (v_rule ->> 'active_to')::date,
        is_active = (v_rule ->> 'is_active')::boolean
    where r.id = v_id;
    -- An unused rule's tiers are settings, replaced as a whole (the activity log keeps the old ones).
    delete from public.incentive_rule_tiers t where t.tenant_id = v_caller.tenant_id and t.rule_id = v_id;
  end if;

  for v_t in select x from jsonb_array_elements(v_rule -> 'tiers') x loop
    v_i := v_i + 1;
    insert into public.incentive_rule_tiers (tenant_id, rule_id, from_value, to_value, tier_amount, tier_percent, sort_order, created_by)
    values (v_caller.tenant_id, v_id, (v_t ->> 'from_value')::numeric, (v_t ->> 'to_value')::numeric,
            (v_t ->> 'tier_amount')::numeric, (v_t ->> 'tier_percent')::numeric, v_i, v_caller.staff_id);
  end loop;
  return jsonb_build_object('rule_id', v_id);
end;
$$;

create or replace function app.earnings_set_rule_active(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid := (p_args ->> 'rule_id')::uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('earnings.manage_rules'), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner manages incentive rules.', '42501');
  end if;
  if p_args ->> 'is_active' not in ('true', 'false') then
    perform app.jobs_fail('value_invalid', 'Choose on or off.', '22023');
  end if;
  update public.incentive_rules r set is_active = (p_args ->> 'is_active')::boolean
  where r.tenant_id = v_caller.tenant_id and r.id = v_id;
  if not found then
    perform app.jobs_fail('not_found', 'Rule not found.', 'P0002');
  end if;
  return jsonb_build_object('rule_id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Lines: approve, reject, mark settled (Phase 1 section 10.3 items 5 and 6)
-- ---------------------------------------------------------------------------

-- May the signed-in user approve or reject this line? The Owner: any line. Otherwise "Approve
-- incentives" and either the line's branch is one they can see or they are the earner's chosen
-- approver. Nobody but the Owner decides their own lines (DL-117).
create or replace function app.earnings_may_approve(p_line public.incentive_lines) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.approve'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and (app.can_see_branch(p_line.branch_id)
          or exists (select 1 from public.staff_profiles sp
                     where sp.tenant_id = p_line.tenant_id and sp.id = p_line.staff_id
                       and sp.incentive_approver_staff_id = app.current_staff_id()));
end;
$$;

-- May the signed-in user mark this line settled? "Mark incentives settled" in a branch they can see;
-- not their own lines, except the Owner (DL-117).
create or replace function app.earnings_may_settle(p_line public.incentive_lines) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.mark_settled'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and coalesce(app.can_see_branch(p_line.branch_id), false);
end;
$$;

-- Locks and returns the lines named by the screen; all must exist in the caller's tenant.
create or replace function app.earnings_load_lines(p_tenant_id uuid, p_args jsonb) returns setof public.incentive_lines
language plpgsql
set search_path = ''
as $$
declare
  v_ids uuid[] := app.earnings_uuid_list(p_args -> 'line_ids');
  v_n   integer;
begin
  if cardinality(v_ids) not between 1 and 500 then
    perform app.jobs_fail('lines_required', 'Choose 1 to 500 lines.');
  end if;
  select count(*) into v_n from public.incentive_lines l where l.tenant_id = p_tenant_id and l.id = any (v_ids);
  if v_n <> cardinality(v_ids) then
    perform app.jobs_fail('not_found', 'Line not found.', 'P0002');
  end if;
  -- Lock the lines' jobs first, in id order, then the lines: the same order a recalculation takes
  -- (job row, then its lines), so approving or settling a line and recalculating its job run one
  -- after the other and never on a stale total (review B1; DL-115).
  perform 1 from public.jobs j
  where j.tenant_id = p_tenant_id
    and j.id in (select l.job_id from public.incentive_lines l where l.tenant_id = p_tenant_id and l.id = any (v_ids))
  order by j.id
  for no key update;
  return query select * from public.incentive_lines l
               where l.tenant_id = p_tenant_id and l.id = any (v_ids) order by l.id for update;
end;
$$;

create or replace function app.earnings_decide_lines(p_args jsonb, p_approve boolean) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_line   public.incentive_lines;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_n      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not p_approve and (v_reason is null or char_length(v_reason) > 300) then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  for v_line in select * from app.earnings_load_lines(v_caller.tenant_id, p_args) loop
    if not app.earnings_may_approve(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot decide this line.', '42501');
    end if;
    if v_line.status <> 'pending_approval' then
      perform app.jobs_fail('line_status_changed', 'This line is no longer waiting for approval.');
    end if;
    update public.incentive_lines l
    set status = case when p_approve then 'approved' else 'rejected' end,
        decided_by = v_caller.staff_id, decided_at = now(),
        reject_reason = case when p_approve then null else v_reason end
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('count', v_n);
end;
$$;

create or replace function app.earnings_settle_lines(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_line   public.incentive_lines;
  v_note   text := nullif(btrim(coalesce(p_args ->> 'note', '')), '');
  v_n      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if char_length(v_note) > 200 then
    perform app.jobs_fail('note_invalid', 'Keep the note to 200 characters.');
  end if;
  for v_line in select * from app.earnings_load_lines(v_caller.tenant_id, p_args) loop
    if not app.earnings_may_settle(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot mark this line settled.', '42501');
    end if;
    if v_line.status <> 'approved' then
      perform app.jobs_fail('line_status_changed', 'Only approved lines can be marked settled.');
    end if;
    update public.incentive_lines l
    set status = 'settled', settled_by = v_caller.staff_id, settled_at = now(), settle_note = v_note
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('count', v_n);
end;
$$;

-- ---------------------------------------------------------------------------
-- Shares of a team job ("Set percentages", DL-112)
-- ---------------------------------------------------------------------------

-- May the signed-in user set the shares of this job? Before Completed: "Dispatch jobs" in the job's
-- branch. After: the edit window of a completed job (branch manager 7 days, Owner any time).
create or replace function app.earnings_may_set_shares(p_job public.jobs) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  if p_job.cancelled_at is not null then
    return false;
  end if;
  if p_job.completed_at is not null then
    return coalesce(app.jobs_can_edit(p_job), false);
  end if;
  return coalesce(app.has_permission('jobs.dispatch'), false) and coalesce(app.can_see_branch(p_job.branch_id), false);
end;
$$;

create or replace function app.earnings_set_job_shares(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_ws     public.workspaces;
  v_team   uuid[];
  v_given  uuid[];
  v_sum    numeric := 0;
  v_s      jsonb;
  v_p      numeric;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load((p_args ->> 'job_id')::uuid);
  if not app.earnings_may_set_shares(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot change this job''s shares.', '42501');
  end if;
  select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  if v_ws.team_split <> 'set_percentages' or v_ws.is_lead_worker_used then
    perform app.jobs_fail('shares_not_used', 'This workspace does not use set percentages.');
  end if;
  select coalesce(array_agg(a.staff_id order by a.staff_id), '{}') into v_team from public.job_assignments a
  where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null;
  if jsonb_typeof(p_args -> 'shares') is distinct from 'array' then
    perform app.jobs_fail('shares_invalid', 'Give a share for each person on the job.');
  end if;
  select coalesce(array_agg((x ->> 'staff_id')::uuid order by (x ->> 'staff_id')::uuid), '{}') into v_given
  from jsonb_array_elements(p_args -> 'shares') x;
  if cardinality(v_team) < 2 or v_given is distinct from v_team then
    perform app.jobs_fail('shares_invalid', 'Give a share for each person on the job.');
  end if;
  for v_s in select x from jsonb_array_elements(p_args -> 'shares') x loop
    v_p := app.earnings_number(v_s ->> 'share_percent', 'shares_invalid');
    if v_p > 100 then
      perform app.jobs_fail('shares_invalid', 'A share is at most 100%.');
    end if;
    v_sum := v_sum + v_p;
  end loop;
  if v_sum <> 100 then
    perform app.jobs_fail('shares_total', 'The shares must add up to 100%.');
  end if;
  for v_s in select x from jsonb_array_elements(p_args -> 'shares') x loop
    insert into public.incentive_job_shares (tenant_id, job_id, staff_id, share_percent, created_by)
    values (v_job.tenant_id, v_job.id, (v_s ->> 'staff_id')::uuid, (v_s ->> 'share_percent')::numeric, v_caller.staff_id)
    on conflict (tenant_id, job_id, staff_id) do update set share_percent = excluded.share_percent
    where public.incentive_job_shares.share_percent is distinct from excluded.share_percent;
  end loop;
  return jsonb_build_object('job_id', v_job.id);
end;
$$;

-- ---------------------------------------------------------------------------
-- The door
-- ---------------------------------------------------------------------------

create or replace function public.earnings_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_rule' then v_out := app.earnings_save_rule(v);
    when 'set_rule_active' then v_out := app.earnings_set_rule_active(v);
    when 'approve_lines' then v_out := app.earnings_decide_lines(v, true);
    when 'reject_lines' then v_out := app.earnings_decide_lines(v, false);
    when 'settle_lines' then v_out := app.earnings_settle_lines(v);
    when 'set_job_shares' then v_out := app.earnings_set_job_shares(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown earnings action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number or date from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.earnings_action(uuid, inet, text, jsonb) is
  'Server only: runs one earnings action as the person of a live session, logging the verified visitor address.';

revoke execute on function
  app.earnings_uuid_list(jsonb), app.earnings_number(text, text), app.incentive_parse_rule(jsonb, uuid),
  app.earnings_save_rule(jsonb), app.earnings_set_rule_active(jsonb), app.earnings_may_approve(public.incentive_lines),
  app.earnings_may_settle(public.incentive_lines), app.earnings_load_lines(uuid, jsonb),
  app.earnings_decide_lines(jsonb, boolean), app.earnings_settle_lines(jsonb), app.earnings_may_set_shares(public.jobs),
  app.earnings_set_job_shares(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.earnings_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.earnings_action(uuid, inet, text, jsonb) to service_role;
