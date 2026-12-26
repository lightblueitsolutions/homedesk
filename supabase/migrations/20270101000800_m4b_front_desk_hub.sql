-- M4B, card TC-P22M4-04 (DL-5923, DL-5924). "One front desk for every location" (Phase 1 section 3.2): the switch
-- was saved and changed nothing. With it on, everyone who may view the front-desk queue sees and handles
-- the orders of every location. Two limits win over it: a location closed to a person (Orders switched
-- off there), and everything that is not the handling of orders. Money, pay, approvals of
-- cancellations, corrections of finished orders, complaints and the recycle bin stay with a person's own locations.
-- With the switch off, nothing changes for anybody.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

create function app.is_front_desk_hub() returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return coalesce((select ts.is_front_desk_hub_tenant_wide from public.tenant_settings ts
                   where ts.tenant_id = app.current_tenant_id()), false)
     and coalesce(app.has_permission('jobs.view_queue'), false);
end;
$$;
revoke all on function app.is_front_desk_hub() from public, anon;

create function app.hub_branch_ids() returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
begin
  return coalesce((select array_agg(b.id) from public.branches b
                   where b.tenant_id = app.current_tenant_id() and (b.is_active or b.id = any (app.visible_branch_ids()))), '{}'::uuid[]);
end;
$$;
revoke all on function app.hub_branch_ids() from public, anon;

-- The rule as it was, under its own name: a person's own locations for an area.
do $$
begin
  execute replace(pg_get_functiondef('app.visible_branch_ids_for(text)'::regprocedure), 'app.visible_branch_ids_for(', 'app.home_branch_ids_for(');
end $$;
revoke all on function app.home_branch_ids_for(text) from public, anon;
grant execute on function app.home_branch_ids_for(text) to authenticated;
select pg_temp.change_function('app.visible_branch_ids_for(text)',
  'v_all uuid[] := app.visible_branch_ids();',
  'v_all uuid[] := case when p_area = ''jobs'' and app.is_front_desk_hub() then app.hub_branch_ids() else app.visible_branch_ids() end;');

-- A location a person reaches only through the single front desk. Closing that location to them, or making
-- it inactive, does not turn it into one of their own.
create function app.is_hub_branch(p_branch_id uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return p_branch_id is not null and app.is_front_desk_hub() and not (p_branch_id = any (app.visible_branch_ids()));
end;
$$;
revoke all on function app.is_hub_branch(uuid) from public, anon;
grant execute on function app.is_hub_branch(uuid) to authenticated;

-- The locations whose money stays closed to a person who only took an order for them. After the switch is
-- turned off again these are the ones where they never worked.
create function app.far_branch_ids() returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare
  v_own uuid[] := app.visible_branch_ids();
  v_hub boolean := app.is_front_desk_hub();
  v_me  uuid := app.current_staff_id();
begin
  if v_me is null then
    return '{}';
  end if;
  return coalesce((
    select array_agg(b.id) from public.branches b
    where b.tenant_id = app.current_tenant_id() and not (b.id = any (v_own))
      and (v_hub
           or not (exists (select 1 from public.staff_branches sb where sb.tenant_id = b.tenant_id and sb.staff_id = v_me and sb.branch_id = b.id)
                   or exists (select 1 from public.branch_managers bm
                              where bm.tenant_id = b.tenant_id and bm.staff_id = v_me and bm.branch_id in (b.id, b.parent_branch_id))))), '{}');
end;
$$;
revoke all on function app.far_branch_ids() from public, anon;
grant execute on function app.far_branch_ids() to authenticated;

-- ---------------------------------------------------------------- what stays with the own locations
-- Only the lists that show orders open wider (app.queue_branch_ids and the area of orders itself). Asked
-- for a key, the answer is the own locations: follow-up calls, repeat plans, goodwill points, answers after
-- a visit and changes from phones without signal stay there.
select pg_temp.change_function('app.branch_ids_with(text)',
  'then app.visible_branch_ids_for(app.permission_area(p_key))',
  'then app.home_branch_ids_for(app.permission_area(p_key))');
select pg_temp.change_function('app.money_dispatch_branch_ids()', 'app.visible_branch_ids_for(''jobs'')', 'app.home_branch_ids_for(''jobs'')');
select pg_temp.change_function('app.can_see_job_part(uuid, uuid, text)',
  'return not app.is_area_off_at(p_branch_id, p_area) or',
  'return (not app.is_area_off_at(p_branch_id, p_area) and not (p_area = ''money'' and p_branch_id = any (app.far_branch_ids()))) or');
-- Own work opens a bill, but taking an order for another location is not work at that location: only being
-- sent out on it is.
select pg_temp.change_function('app.my_job_ids_for(text)',
  'v_send boolean := coalesce(app.has_permission(''jobs.dispatch''), false);',
  'v_send boolean := coalesce(app.has_permission(''jobs.dispatch''), false);
  v_hub  uuid[] := ''{}'';');
select pg_temp.change_function('app.my_job_ids_for(text)',
  '  if cardinality(v_off) = 0 or',
  '  if p_area = ''money'' and cardinality(v_mine) > 0 then
    v_hub := app.far_branch_ids();
    v_off := v_off || v_hub;
  end if;
  if cardinality(v_off) = 0 or');
select pg_temp.change_function('app.my_job_ids_for(text)',
  'or j.first_entry_by = v_me or j.created_by = v_me',
  'or ((j.first_entry_by = v_me or j.created_by = v_me) and not j.branch_id = any (v_hub))');
-- How the customer pays and whether it is urgent are part of taking an order: who took it says so.
select pg_temp.change_function('app.money_may_choose_payment(public.jobs)',
  'and app.can_see_job_part(p_job.branch_id, p_job.id, ''money'')',
  'and (app.can_see_job_part(p_job.branch_id, p_job.id, ''money'')
                           or (app.is_hub_branch(p_job.branch_id) and app.can_see_branch_for(p_job.branch_id, ''jobs'')
                               and p_job.first_entry_by = app.current_staff_id()))');
select pg_temp.change_function('app.may_decide_cancellation(uuid)',
  'app.can_see_branch_for(p_branch_id, ''jobs'')', 'app.can_see_branch_for(p_branch_id, ''jobs'') and not app.is_hub_branch(p_branch_id)');
select pg_temp.change_function('app.jobs_cancel_core(uuid, text, text, uuid, boolean)',
  'and not app.has_permission(''jobs.approve_cancellation'') then',
  'and (not app.has_permission(''jobs.approve_cancellation'') or app.is_hub_branch(v_job.branch_id)) then');
select pg_temp.change_function('app.jobs_can_edit(public.jobs)',
  'app.can_see_branch_for(p_job.branch_id, ''jobs''), false)', 'app.can_see_branch_for(p_job.branch_id, ''jobs'') and not app.is_hub_branch(p_job.branch_id), false)');
select pg_temp.change_function('app.complaints_can_manage(uuid)',
  'app.can_see_branch_for(p_branch_id, ''jobs'')', 'app.can_see_branch_for(p_branch_id, ''jobs'') and not app.is_hub_branch(p_branch_id)');
select pg_temp.change_function('app.driver_pay_override(jsonb)',
  'app.can_see_branch_for(v_line.branch_id, ''jobs'')', 'app.can_see_branch_for(v_line.branch_id, ''jobs'') and not app.is_hub_branch(v_line.branch_id)');
select pg_temp.change_function('public.driver_pay_job(uuid)',
  'app.can_see_branch_for(v_job.branch_id, ''jobs'')', 'app.can_see_branch_for(v_job.branch_id, ''jobs'') and not app.is_hub_branch(v_job.branch_id)');
select pg_temp.change_function('app.earnings_may_set_shares(public.jobs)',
  'coalesce(app.can_see_branch_for(p_job.branch_id, ''jobs''), false)',
  'coalesce(app.can_see_branch_for(p_job.branch_id, ''jobs'') and not app.is_hub_branch(p_job.branch_id), false)');
select pg_temp.change_function('public.restore_recycle_bin_item(uuid)',
  'app.can_see_branch_for(j.branch_id, ''jobs'')', 'app.can_see_branch_for(j.branch_id, ''jobs'') and not app.is_hub_branch(j.branch_id)');

select pg_temp.change_function('public.messaging_job_panel(uuid)',
  'and not app.is_area_off_at(v_job.branch_id, ''messages'')', 'and not app.is_area_off_at(v_job.branch_id, ''messages'') and not app.is_hub_branch(v_job.branch_id)');
-- The urgent mark stays in view; its charge and the goodwill points do not.
select pg_temp.change_function('public.offers_job_panel(uuid)',
  '''surcharge'', coalesce(v_cur.amount, 0),
    ''bill_surcharge'', app.offers_bill_surcharge(v_job.tenant_id, v_bill),',
  '''surcharge'', case when not app.is_hub_branch(v_job.branch_id) or app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') then coalesce(v_cur.amount, 0) end,
    ''bill_surcharge'', case when not app.is_hub_branch(v_job.branch_id) or app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') then app.offers_bill_surcharge(v_job.tenant_id, v_bill) end,');
select pg_temp.change_function('public.offers_job_panel(uuid)',
  '''compensation'', case when v_comp.id is not null then',
  '''compensation'', case when v_comp.id is not null and not app.is_hub_branch(v_job.branch_id) then');
-- A call nobody has yet: the answer was empty for everybody else, and an empty answer let them through.
select pg_temp.change_function('app.leads_can_work_item(public.follow_up_items)',
  'select p_item.tenant_id = app.current_tenant_id()
     and (p_item.assigned_staff_id = app.current_staff_id()
          or p_item.branch_id = any (app.branch_ids_with(''jobs.view_queue''))
          or p_item.branch_id = any (app.leads_manage_branch_ids()))',
  'select coalesce(p_item.tenant_id = app.current_tenant_id()
     and (p_item.assigned_staff_id is not distinct from app.current_staff_id()
          or p_item.branch_id = any (app.branch_ids_with(''jobs.view_queue''))
          or p_item.branch_id = any (app.leads_manage_branch_ids())), false)');

-- ---------------------------------------------------------------- names of what they now see
-- The other locations' names, hours and workspaces, and the names of the staff there: without them an
-- order of another location would show blanks.
create function app.named_branch_ids() returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_front_desk_hub() then
    return app.visible_branch_ids();
  end if;
  return coalesce((select array_agg(distinct x) from unnest(app.visible_branch_ids() || app.visible_branch_ids_for('jobs')) x), '{}'::uuid[]);
end;
$$;
revoke all on function app.named_branch_ids() from public, anon;
grant execute on function app.named_branch_ids() to authenticated;

create function pg_temp.change_policy(p_table regclass, p_policy text, p_find text, p_put text, p_find_too text default null, p_put_too text default null) returns void
language plpgsql as $$
declare
  -- The rule before the Support reads were folded into it; the last line of this file folds them in again.
  v_qual text := coalesce(
    (select f.source_qual from app.p4_support_folds f where format('public.%I', f.tablename)::regclass = p_table and f.policyname = p_policy),
    (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = p_table and polname = p_policy));
begin
  if v_qual is null or position(p_find in v_qual) = 0 or (p_find_too is not null and position(p_find_too in v_qual) = 0) then
    raise exception 'The place to change was not found in % on %', p_policy, p_table;
  end if;
  v_qual := replace(v_qual, p_find, p_put);
  if p_find_too is not null then
    v_qual := replace(v_qual, p_find_too, p_put_too);
  end if;
  execute format('alter policy %I on %s using (%s)', p_policy, p_table, v_qual);
end;
$$;
select pg_temp.change_policy('public.branches', 'branches_select', 'app.visible_branch_ids()', 'app.named_branch_ids()');
select pg_temp.change_policy('public.branch_workspaces', 'branch_workspaces_select', 'app.visible_branch_ids()', 'app.named_branch_ids()');
select pg_temp.change_policy('public.branch_hours', 'branch_hours_select', 'app.visible_branch_ids()', 'app.named_branch_ids()');
select pg_temp.change_policy('public.branch_holidays', 'branch_holidays_select', 'app.visible_branch_ids()', 'app.named_branch_ids()');
select pg_temp.change_policy('public.recycle_bin', 'recycle_bin_select', 'app.visible_branch_ids_for(''jobs''::text)', 'app.home_branch_ids_for(''jobs''::text)');
-- How a team shares its pay is pay, so it stays with the own locations.
create function app.home_queue_branch_ids() returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
begin
  return case when app.has_permission('jobs.view_queue') then app.home_branch_ids_for('jobs') else '{}'::uuid[] end;
end;
$$;
revoke all on function app.home_queue_branch_ids() from public, anon;
grant execute on function app.home_queue_branch_ids() to authenticated;
-- Own work, without the orders a person only took for another location.
create function app.my_near_job_ids(p_area text) returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare v_mine uuid[] := app.my_job_ids_for(p_area);
begin
  if not app.is_front_desk_hub() then
    return v_mine;
  end if;
  return array(select j.id from public.jobs j where j.id = any (v_mine) and (not app.is_hub_branch(j.branch_id) or j.id = any (app.my_job_ids_for('money'))));
end;
$$;
revoke all on function app.my_near_job_ids(text) from public, anon;
grant execute on function app.my_near_job_ids(text) to authenticated;
select pg_temp.change_function('public.earnings_job(uuid)',
  '''shares'', case when v_ws.team_split',
  '''shares'', case when (not app.is_hub_branch(v_job.branch_id) or v_job.branch_id = any (v_branches) or v_job.id = any (app.my_near_job_ids(''jobs''))) and v_ws.team_split');
select pg_temp.change_policy('public.urgent_surcharges', 'urgent_surcharges_select', 'app.queue_branch_ids()', 'app.home_queue_branch_ids()',
  'app.my_job_ids_for(''loyalty''::text)', 'app.my_near_job_ids(''loyalty''::text)');
-- A request from the booking page becomes an order, so it follows the orders.
select pg_temp.change_policy('public.booking_requests', 'booking_requests_select', 'app.branch_ids_with(''jobs.view_queue''::text)', 'app.queue_branch_ids()');
select pg_temp.change_policy('public.incentive_job_shares', 'incentive_job_shares_select', 'app.queue_branch_ids()', 'app.home_queue_branch_ids()',
  'app.my_job_ids_for(''jobs''::text)', 'app.my_near_job_ids(''jobs''::text)');
select pg_temp.change_function('public.staff_directory()', 'v_branches := app.visible_branch_ids();', 'v_branches := app.named_branch_ids();');

-- The home page counts the orders of every location they handle; its money parts keep their own limits.
select pg_temp.change_function('public.today_board(uuid)', 'v_visible := app.visible_branch_ids();', 'v_visible := app.named_branch_ids();');

-- The screens offer these locations for orders; everything else keeps branch_ids.
select pg_temp.change_function('public.my_access()',
  '''branch_ids'', to_jsonb(app.visible_branch_ids()),',
  '''branch_ids'', to_jsonb(app.visible_branch_ids()),
    ''job_branch_ids'', to_jsonb(app.visible_branch_ids_for(''jobs'')),');

-- A person can be kept out of a location they do not belong to, which only matters with the switch on.
select pg_temp.change_function('app.admin_save_module_exclusions(jsonb)',
  'or not ((e ->> ''branch_id'')::uuid = any (v_mine))) then',
  'or not ((e ->> ''branch_id'')::uuid = any (v_mine)
               or (e ->> ''area'' = ''jobs''
                   and (select ts.is_front_desk_hub_tenant_wide from public.tenant_settings ts where ts.tenant_id = v_tenant)
                   and exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.id = (e ->> ''branch_id'')::uuid)))) then');
-- With the switch off that list is not on the screen, so a save there leaves such a limit alone.
select pg_temp.change_function('app.admin_save_module_exclusions(jsonb)',
  'and (v_is_owner or x.branch_id = any (v_visible))',
  'and (v_is_owner or x.branch_id = any (v_visible))
    and (x.area <> ''jobs'' or x.branch_id = any (v_mine)
         or (select ts.is_front_desk_hub_tenant_wide from public.tenant_settings ts where ts.tenant_id = v_tenant))');

select app.p4_mirror_support_reads();

-- All files may run in one session: the helpers of this file end with it.
drop function pg_temp.change_function(regprocedure, text, text, integer);
drop function pg_temp.change_policy(regclass, text, text, text, text, text);
