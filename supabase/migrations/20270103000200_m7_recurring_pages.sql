-- M7, recurring orders: what the pages read, the approval file and the ready messages
-- (DL-6107 to DL-6110, DL-6112; card TC-P22M7-01). Tier C.
--
-- 1. The list, one plan, the form's choices, the calls to make and one call.
-- 2. One approval photo or document on a plan: private, inside the company's clean-up rule.
-- 3. Two message events with an example each. A person sends it with one tap; never by itself.
-- 4. A reminder call has one screen, with the plan's own answers.
set local lock_timeout = '5s';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception '% does not hold the text exactly once: %', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- ----------------------------------------------------------------------------- 1. what the pages read

-- The rule of the read policy on recurring_plans, for the functions that read past it.
create function app.recurring_may_see(p_plan public.recurring_plans) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce(p_plan.tenant_id = app.current_tenant_id()
    and (p_plan.signed_by_staff_id = app.current_staff_id()
         or p_plan.branch_id = any (app.branch_ids_with('jobs.manage_recurring'))
         or p_plan.branch_id = any (app.branch_ids_with('jobs.view_queue'))), false);
end;
$$;

-- The day an order really happens: a closed day moves to the next open one. Nothing within a year: empty.
create function app.recurring_visit_day(p_plan public.recurring_plans, p_target date, p_today date) returns date
language plpgsql stable
set search_path = ''
as $$
declare
  v_on date := greatest(p_target, p_today);
begin
  if p_target is null or p_plan.plan_type = 'reminder' or app.branch_is_open_on(p_plan.branch_id, v_on) then
    return v_on;
  end if;
  return app.branch_next_open_day(p_plan.branch_id, v_on);
end;
$$;

-- The next day of each plan on one page of the list, with the closed days already taken into account.
create function app.recurring_next_days(p_ids uuid[]) returns table (plan_id uuid, day date)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return query
    select p.id, app.recurring_visit_day(p, least(p.next_on, m.new_on), app.tenant_today(p.tenant_id))
    from public.recurring_plans p
    left join lateral (select min(x.new_on) as new_on from public.recurring_plan_dates x
                       where x.tenant_id = p.tenant_id and x.plan_id = p.id and x.state = 'moved' and not app.recurring_is_made(p, x.original_on)) m on true
    where p.id = any (p_ids[1:200]) and p.tenant_id = app.current_tenant_id() and p.status = 'active' and app.recurring_may_see(p);
end;
$$;

-- The coming dates of a plan with everything a person did to them, and why it cannot run now.
create function app.recurring_coming(p_plan_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_plan  public.recurring_plans;
  v_today date;
  v_out   jsonb;
begin
  select * into v_plan from public.recurring_plans p where p.id = p_plan_id and p.tenant_id = app.current_tenant_id();
  if v_plan.id is null or not app.recurring_may_see(v_plan) then
    return null;
  end if;
  v_today := app.tenant_today(v_plan.tenant_id);
  if v_plan.ended_at is not null then
    return jsonb_build_object('today', v_today, 'dates', '[]'::jsonb, 'more', 0);
  end if;
  with planned as (
    select d as original_on, row_number() over (order by d) as n, count(*) over () as total
    from app.recurring_dates(v_plan, greatest(v_plan.first_on, coalesce(v_plan.next_on, v_today)), v_plan.ends_on) d
    where not exists (select 1 from public.recurring_plan_dates x where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.original_on = d)
      and not app.recurring_is_made(v_plan, d)
  ), rows as (
    select p.original_on, 'planned' as state, p.original_on as target, null::text as reason, null::text as missed_why, null::uuid as changed_by from planned p where p.n <= 12
    union all
    select x.original_on, x.state, x.new_on, x.reason, x.missed_why, x.changed_by from public.recurring_plan_dates x
    where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and not app.recurring_is_made(v_plan, x.original_on)
      and case x.state when 'moved' then true when 'skipped' then x.original_on >= v_today else x.original_on >= v_today - 60 end
  )
  select jsonb_build_object(
    'today', v_today,
    'more', coalesce((select max(p.total) from planned p), 0) - (select count(*) from planned p where p.n <= 12),
    'unfit', app.recurring_unfit(v_plan),
    'dates', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('original_on', r.original_on, 'state', r.state,
        'day', case when r.target is not null then app.recurring_visit_day(v_plan, r.target, v_today) end, 'target', r.target,
        'reason', r.reason, 'missed_why', r.missed_why,
        'by', (select sd.full_name from public.staff_directory() sd where sd.id = r.changed_by))) order by coalesce(r.target, r.original_on), r.original_on) from rows r), '[]'::jsonb))
  into v_out;
  return v_out;
end;
$$;

-- Plans of the person's locations. view: all, one state, or 'ending' (within 30 days). The numbers
-- beside the views follow the other filters.
create function public.recurring_list(p jsonb) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant    uuid := app.current_tenant_id();
  v_today     date;
  v_view      text := coalesce(nullif(p ->> 'view', ''), 'all');
  v_type      text := nullif(p ->> 'plan_type', '');
  v_workspace uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_branch    uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_customer  uuid := nullif(p ->> 'customer_id', '')::uuid;
  v_text      text := nullif(btrim(p ->> 'search'), '');
  v_digits    text;
  v_page      integer := least(greatest(coalesce((p ->> 'page')::integer, 1), 1), 10000);
  v_size      constant integer := 50;
  v_out       jsonb;
begin
  if v_tenant is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_tenant, 'recurring_orders') then
    return null;
  end if;
  v_today := app.leads_today(v_tenant);
  v_text := replace(replace(replace(left(v_text, 80), '\', '\\'), '%', '\%'), '_', '\_');
  v_digits := nullif(regexp_replace(coalesce(v_text, ''), '\D', '', 'g'), '');

  with base as materialized (
    select r.*, c.name as customer_name, c.mobile,
           r.status in ('awaiting_confirmation', 'active', 'paused') and r.ends_on between v_today and v_today + 30 as is_ending
    from public.recurring_plans r
    left join public.customers c on c.tenant_id = r.tenant_id and c.id = r.customer_id
    where r.tenant_id = v_tenant
      and (v_type is null or r.plan_type = v_type)
      and (v_workspace is null or r.workspace_id = v_workspace)
      and (v_branch is null or r.branch_id = v_branch)
      and (v_customer is null or r.customer_id = v_customer)
      and (v_text is null or c.name ilike '%' || v_text || '%' or (v_digits is not null and char_length(v_digits) >= 3 and c.mobile like '%' || v_digits || '%'))
  ), shown as (
    select b.*, row_number() over (order by
        case when v_view = 'all' then array_position(array['awaiting_confirmation', 'active', 'paused', 'declined', 'expired', 'cancelled'], b.status) end,
        case when v_view = 'ending' then b.ends_on end,
        case when b.ended_at is null then b.next_on end nulls last, b.ended_at desc nulls first, b.created_at desc, b.id) as n
    from base b
    where case v_view when 'all' then true when 'ending' then b.is_ending else b.status = v_view end
  ), page as (
    select * from shown s where s.n > (v_page - 1) * v_size and s.n <= v_page * v_size
  ), days as (
    select * from app.recurring_next_days(array(select pg.id from page pg))
  )
  select jsonb_build_object(
    'today', v_today, 'page', v_page, 'page_size', v_size, 'total', (select count(*) from shown),
    'counts', (select jsonb_build_object('all', count(*), 'ending', count(*) filter (where b.is_ending),
                 'awaiting_confirmation', count(*) filter (where b.status = 'awaiting_confirmation'), 'active', count(*) filter (where b.status = 'active'),
                 'paused', count(*) filter (where b.status = 'paused'), 'expired', count(*) filter (where b.status = 'expired'),
                 'cancelled', count(*) filter (where b.status = 'cancelled'), 'declined', count(*) filter (where b.status = 'declined')) from base b),
    'rows', coalesce((select jsonb_agg(jsonb_build_object(
        'id', g.id, 'plan_type', g.plan_type, 'status', g.status, 'pause_kind', g.pause_kind, 'is_ending', g.is_ending,
        'customer_id', g.customer_id, 'customer_name', g.customer_name, 'mobile', g.mobile,
        'person_name', (select cp.name from public.customer_people cp where cp.tenant_id = g.tenant_id and cp.id = g.person_id),
        'branch_name', (select b.name from public.branches b where b.tenant_id = g.tenant_id and b.id = g.branch_id),
        'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = g.tenant_id and w.id = g.workspace_id),
        'repeat_every', g.repeat_every, 'repeat_unit', g.repeat_unit, 'day_of_month', g.day_of_month, 'first_on', g.first_on, 'ends_on', g.ends_on,
        'next_on', (select d.day from days d where d.plan_id = g.id), 'needs_text', left(g.needs_text, 200),
        'signed_by', (select sd.full_name from public.staff_directory() sd where sd.id = g.signed_by_staff_id),
        'ended_at', g.ended_at, 'declined_reason', g.declined_reason, 'declined_reason_text', g.declined_reason_text, 'call_back_on', g.call_back_on,
        'call_id', (select f.id from public.follow_up_items f where f.tenant_id = g.tenant_id and f.recurring_plan_id = g.id and f.status = 'open'
                      and f.kind in ('recurring_confirm', 'reminder_plan_call', 'declined_recurring_callback') order by f.due_at limit 1)) order by g.n) from page g), '[]'::jsonb))
  into v_out;
  return v_out;
end;
$$;

create function public.recurring_plan_page(p_plan_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans;
  v_coming jsonb;
  v_known  boolean;
begin
  select * into v_plan from public.recurring_plans r where r.id = p_plan_id and r.tenant_id = app.current_tenant_id();
  if v_plan.id is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_plan.tenant_id, 'recurring_orders') then
    return null;
  end if;
  v_coming := app.recurring_coming(v_plan.id);
  -- What was written about a customer whose details are removed is not shown any more.
  v_known := not exists (select 1 from public.customers c where c.tenant_id = v_plan.tenant_id and c.id = v_plan.customer_id and c.status = 'anonymised');
  return jsonb_build_object(
    'plan', to_jsonb(v_plan) - '{tenant_id,due_on}'::text[],
    'today', v_coming -> 'today', 'coming', v_coming -> 'dates', 'more', v_coming -> 'more', 'unfit', v_coming -> 'unfit',
    'can_manage', v_plan.branch_id = any (app.branch_ids_with('jobs.manage_recurring')),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = v_plan.tenant_id and c.id = v_plan.customer_id),
    'person_name', (select cp.name from public.customer_people cp where cp.tenant_id = v_plan.tenant_id and cp.id = v_plan.person_id),
    'address', (select jsonb_build_object('address_text', a.address_text, 'landmark', a.landmark, 'pin_code', a.pin_code)
                from public.customer_addresses a where a.tenant_id = v_plan.tenant_id and a.id = v_plan.address_id and a.erased_at is null),
    'branch_name', (select b.name from public.branches b where b.tenant_id = v_plan.tenant_id and b.id = v_plan.branch_id),
    'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = v_plan.tenant_id and w.id = v_plan.workspace_id),
    'signed_by', (select sd.full_name from public.staff_directory() sd where sd.id = v_plan.signed_by_staff_id),
    'approval_file', (select jsonb_build_object('id', a.id, 'file_name', a.file_name, 'mime_type', a.mime_type, 'storage_path', a.storage_path, 'at', a.created_at)
                      from public.attachments a where a.tenant_id = v_plan.tenant_id and a.id = v_plan.approval_attachment_id and a.deleted_at is null and a.erased_at is null),
    'orders', coalesce((select jsonb_agg(to_jsonb(x) - 'n' order by x.n) from (
        select j.id, j.job_number, j.recurring_for_on as planned_on, j.requested_on, s.name as stage, s.tag, j.completed_at, j.cancelled_at,
               row_number() over (order by j.recurring_for_on desc, j.created_at desc) as n
        from public.jobs j left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
        where j.tenant_id = v_plan.tenant_id and j.recurring_plan_id = v_plan.id order by j.recurring_for_on desc, j.created_at desc limit 60) x), '[]'::jsonb),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'due_at', f.due_at, 'note', f.note) order by f.due_at, f.id)
        from public.follow_up_items f where f.tenant_id = v_plan.tenant_id and f.recurring_plan_id = v_plan.id and f.status = 'open'), '[]'::jsonb),
    'calls', coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (
        select c.id, c.call_purpose, c.for_on, c.outcome, c.declined_reason, case when v_known then c.reason_text end as reason_text, c.call_back_at, c.created_at as at,
               (select sd.full_name from public.staff_directory() sd where sd.id = c.created_by) as by,
               -- The order typed on that call, for a reader who may open it.
               (select jsonb_build_object('id', j.id, 'job_number', j.job_number) from public.lead_calls lc
                join public.jobs j on j.tenant_id = lc.tenant_id and j.id = lc.converted_job_id
                where lc.tenant_id = c.tenant_id and lc.follow_up_item_id = c.follow_up_item_id and c.call_purpose = 'reminder' and c.outcome = 'confirmed' limit 1) as made_order
        from public.recurring_plan_calls c where c.tenant_id = v_plan.tenant_id and c.plan_id = v_plan.id order by c.created_at desc limit 60) x), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (
        select h.id, h.change_kind, h.affected_on, h.new_on, case when v_known then h.reason end as reason, h.details - '{from_customer_id}'::text[] as details, h.created_at as at,
               (select sd.full_name from public.staff_directory() sd where sd.id = h.created_by) as by
        from public.recurring_plan_changes h where h.tenant_id = v_plan.tenant_id and h.plan_id = v_plan.id order by h.created_at desc, h.id limit 120) x), '[]'::jsonb));
end;
$$;

-- What the form offers and what it starts with: for a customer, from a finished order, or for a plan.
create function public.recurring_form(p jsonb) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_mine     uuid[] := app.branch_ids_with('jobs.manage_recurring');
  v_today    date;
  v_max      smallint;
  v_plan     public.recurring_plans;
  v_job      public.jobs;
  v_cust     uuid := nullif(p ->> 'customer_id', '')::uuid;
  v_customer public.customers;
  v_start    jsonb := '{}'::jsonb;
  v_first    date;
begin
  if v_tenant is null or cardinality(v_mine) = 0 or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_tenant, 'recurring_orders') then
    return null;
  end if;
  v_today := app.leads_today(v_tenant);
  select ts.recurring_max_months into v_max from public.tenant_settings ts where ts.tenant_id = v_tenant;
  if p ->> 'plan_id' is not null then
    select * into v_plan from public.recurring_plans r where r.tenant_id = v_tenant and r.id = (p ->> 'plan_id')::uuid and r.branch_id = any (v_mine) and r.ended_at is null;
    if v_plan.id is null then
      return null;
    end if;
    v_cust := v_plan.customer_id;
  elsif p ->> 'job_id' is not null then
    select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = (p ->> 'job_id')::uuid and j.customer_id is not null;
    if v_job.id is null then
      return null;
    end if;
    v_cust := v_job.customer_id;
    -- A month after that order; a day at the end of a month becomes the 28th.
    v_first := greatest((date_trunc('month', v_job.requested_on) + interval '1 month')::date + least(extract(day from v_job.requested_on)::integer, 28) - 1, v_today);
    v_start := jsonb_strip_nulls(jsonb_build_object('branch_id', v_job.branch_id, 'workspace_id', v_job.workspace_id, 'person_id', v_job.person_id,
                                                    'address_id', v_job.address_id, 'needs_text', v_job.needs_text, 'from_job', v_job.job_number));
  end if;
  v_first := coalesce(v_first, v_today);
  if v_cust is not null then
    select * into v_customer from public.customers c where c.tenant_id = v_tenant and c.id = v_cust and c.status = 'active';
    if v_customer.id is null then
      return null;
    end if;
  end if;
  return jsonb_build_object(
    'today', v_today, 'max_months', coalesce(v_max, 12), 'me', app.current_staff_id(),
    'customer', case when v_customer.id is not null then jsonb_build_object('id', v_customer.id, 'name', v_customer.name, 'mobile', v_customer.mobile,
      'stops_contact', exists (select 1 from public.customer_flags f join public.flag_types ft on ft.tenant_id = f.tenant_id and ft.id = f.flag_type_id
                               where f.tenant_id = v_tenant and f.customer_id = v_customer.id and f.removed_at is null and ft.stops_contact)) end,
    'plan', case when v_plan.id is not null then to_jsonb(v_plan) - '{tenant_id,due_on}'::text[] end,
    'start', jsonb_build_object('first_on', v_first, 'preferred_branch_id', v_customer.preferred_branch_id) || v_start,
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'workspaces', (
                     select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name), '[]'::jsonb)
                     from public.branch_workspaces bw join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
                     where bw.tenant_id = v_tenant and bw.branch_id = b.id and bw.is_enabled)) order by b.name, b.id), '[]'::jsonb)
                 from public.branches b where b.tenant_id = v_tenant and b.id = any (v_mine) and b.is_active),
    'addresses', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'label', a.label_text, 'address_text', a.address_text, 'is_default', a.is_default)
                                            order by a.is_default desc, a.created_at), '[]'::jsonb)
                  from public.customer_addresses a where a.tenant_id = v_tenant and a.customer_id = v_customer.id and a.deleted_at is null and a.erased_at is null),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', cp.id, 'name', cp.name, 'relation', cp.relation) order by cp.created_at), '[]'::jsonb)
               from public.customer_people cp where cp.tenant_id = v_tenant and cp.customer_id = v_customer.id and (cp.is_active or cp.id = v_plan.person_id) and cp.erased_at is null),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.full_name) order by x.full_name, x.id), '[]'::jsonb) from app.recurring_signers() x));
end;
$$;

-- Everybody who could have signed a customer up: the names a person may see anyway, without who has left.
create function app.recurring_signers() returns table (id uuid, full_name text)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return query
    select sd.id, sd.full_name from public.staff_directory() sd
    join public.staff_profiles sp on sp.id = sd.id and sp.tenant_id = app.current_tenant_id() and sp.status = 'active'
    where cardinality(app.branch_ids_with('jobs.manage_recurring')) > 0;
end;
$$;

-- The calls and tasks of recurring orders, the oldest first; also those of the coming days.
create function public.recurring_calls(p jsonb) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_mine   boolean := coalesce((p ->> 'mine')::boolean, false);
  v_branch uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_rows   jsonb;
  v_total  bigint;
begin
  if v_tenant is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_tenant, 'recurring_orders') then
    return null;
  end if;
  with open_items as (
    select f.*, app.recurring_item_day(f) as for_on, count(*) over () as total from public.follow_up_items f
    where f.tenant_id = v_tenant and f.status = 'open'
      and f.kind in ('recurring_confirm', 'reminder_plan_call', 'declined_recurring_callback', 'plan_expired_message', 'plan_expiry_reminder', 'recurring_problem')
      and (not v_mine or f.assigned_staff_id = app.current_staff_id())
      and (v_branch is null or f.branch_id = v_branch)
      -- The same people as app.recurring_can_call, asked once.
      and (f.assigned_staff_id = (select app.current_staff_id())
           or f.branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])
           or f.branch_id = any ((select app.branch_ids_with('jobs.manage_recurring'))::uuid[])
           or (f.branch_id = any ((select app.branch_ids_with('leads.import_assign'))::uuid[]) and f.branch_id <> all ((select app.excluded_branch_ids('jobs'))::uuid[])))
    order by f.due_at, f.id limit 200
  )
  select max(f.total), coalesce(jsonb_agg(jsonb_build_object(
      'id', f.id, 'kind', f.kind, 'due_at', f.due_at, 'is_overdue', f.due_at < now(), 'note', f.note, 'name', c.name, 'mobile', c.mobile,
      'branch_name', (select b.name from public.branches b where b.tenant_id = f.tenant_id and b.id = f.branch_id),
      'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = f.tenant_id and w.id = f.workspace_id),
      'owner_name', (select sd.full_name from public.staff_directory() sd where sd.id = f.assigned_staff_id),
      'for_on', f.for_on,
      'href', app.follow_up_href(f.kind, f.id, f.job_id)) order by f.due_at, f.id), '[]'::jsonb)
  into v_total, v_rows
  from open_items f left join public.customers c on c.tenant_id = f.tenant_id and c.id = f.customer_id;
  return jsonb_build_object('rows', v_rows, 'total', coalesce(v_total, 0));
end;
$$;

-- Where a row of a follow-up list opens.
create function app.follow_up_href(p_kind text, p_id uuid, p_job_id uuid) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_kind in ('recurring_confirm', 'reminder_plan_call', 'plan_expired_message', 'plan_expiry_reminder', 'recurring_problem') then '/recurring/calls/' || p_id
              when p_kind = any (app.leads_item_kinds()) then '/follow-ups/' || p_id
              when p_job_id is not null then '/jobs/' || p_job_id end
$$;

-- One call or task, for whoever works the follow-up list: that person need not see the plans.
create function public.recurring_call_page(p_item_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_item public.follow_up_items;
  v_plan public.recurring_plans;
begin
  select * into v_item from public.follow_up_items f where f.id = p_item_id and f.tenant_id = app.current_tenant_id();
  if v_item.recurring_plan_id is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_item.tenant_id, 'recurring_orders') then
    return null;
  end if;
  select * into v_plan from public.recurring_plans r where r.tenant_id = v_item.tenant_id and r.id = v_item.recurring_plan_id;
  if not app.recurring_can_call(v_item) then
    return null;
  end if;
  return jsonb_build_object(
    'id', v_item.id, 'kind', v_item.kind, 'status', v_item.status, 'outcome', v_item.outcome, 'due_at', v_item.due_at, 'done_at', v_item.done_at, 'note', v_item.note,
    'can_open_plan', app.recurring_may_see(v_plan), 'can_make_order', v_item.kind = 'reminder_plan_call' and v_item.status = 'open' and app.leads_can_work_item(v_item), 'for_on', app.recurring_item_day(v_item),
    'plan', jsonb_build_object('id', v_plan.id, 'plan_type', v_plan.plan_type, 'status', v_plan.status, 'pause_kind', v_plan.pause_kind, 'needs_text', v_plan.needs_text,
      'repeat_every', v_plan.repeat_every, 'repeat_unit', v_plan.repeat_unit, 'day_of_month', v_plan.day_of_month, 'first_on', v_plan.first_on, 'ends_on', v_plan.ends_on,
      'expected_amount', v_plan.expected_amount, 'branch_id', v_plan.branch_id, 'address_id', v_plan.address_id, 'person_id', v_plan.person_id, 'unreachable_in_row', v_plan.unreachable_in_row,
      'next_on', case when v_plan.status = 'active' then (select n.day from app.recurring_next_days(array[v_plan.id]) n) end),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = v_item.tenant_id and c.id = v_item.customer_id),
    'person_name', (select cp.name from public.customer_people cp where cp.tenant_id = v_plan.tenant_id and cp.id = v_plan.person_id and cp.erased_at is null),
    'address_text', (select a.address_text from public.customer_addresses a where a.tenant_id = v_plan.tenant_id and a.id = v_plan.address_id and a.erased_at is null),
    'branch_name', (select b.name from public.branches b where b.tenant_id = v_plan.tenant_id and b.id = v_plan.branch_id),
    'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = v_plan.tenant_id and w.id = v_plan.workspace_id),
    'signed_by', (select sp.full_name from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_plan.signed_by_staff_id),
    'calls', coalesce((select jsonb_agg(to_jsonb(x) order by x.at desc) from (
        select c.id, c.call_purpose, c.outcome, c.declined_reason,
               case when not exists (select 1 from public.customers cu where cu.tenant_id = c.tenant_id and cu.id = v_plan.customer_id and cu.status = 'anonymised') then c.reason_text end as reason_text, c.call_back_at, c.created_at as at,
               (select sp.full_name from public.staff_profiles sp where sp.tenant_id = c.tenant_id and sp.id = c.created_by) as by
        from public.recurring_plan_calls c where c.tenant_id = v_plan.tenant_id and c.plan_id = v_plan.id order by c.created_at desc limit 30) x), '[]'::jsonb));
end;
$$;

-- The follow-up list opens the screens of recurring orders.
select pg_temp.swap('public.follow_up_list(jsonb)', '''href'', case when f.kind = any (app.leads_item_kinds()) then ''/follow-ups/'' || f.id
                          when f.job_id is not null then ''/jobs/'' || f.job_id end)', '''href'', app.follow_up_href(f.kind, f.id, f.job_id))');
-- With recurring orders switched off for the company their calls wait unseen: nobody could answer one.
select pg_temp.swap('public.follow_up_list(jsonb)', '    where f.tenant_id = v_tenant and f.status = ''open'' and f.due_at < v_eod
', '    where f.tenant_id = v_tenant and f.status = ''open'' and f.due_at < v_eod
      and (f.recurring_plan_id is null or (select app.module_on(v_tenant, ''recurring_orders'')))
');
-- A call about a recurring order is written down also in a company without the Leads part.
select pg_temp.swap('app.tg_p4_write_guard()', '    -- The empty default settings row a new workspace', '    if tg_table_name = ''lead_calls'' and tg_op = ''INSERT'' then
      if app.module_on(v_tenant, ''recurring_orders'') and exists (select 1 from public.follow_up_items f
           where f.tenant_id = v_tenant and f.id = new.follow_up_item_id and f.recurring_plan_id is not null) then
        return new;
      end if;
    end if;
    -- The empty default settings row a new workspace');

-- ------------------------------------------------------------------------- 2. the approval file

alter table public.attachments
  add column recurring_plan_id uuid,
  drop constraint attachments_purpose_check,
  drop constraint attachments_job_purpose_check,
  add constraint attachments_purpose_check check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery', 'order_upload',
    'checklist_photo', 'complaint_photo', 'invoice_photo', 'plan_approval')),
  add constraint attachments_job_purpose_check check (purpose in ('customer_photo', 'complaint_photo', 'plan_approval') or job_id is not null),
  add constraint attachments_plan_purpose_check check ((purpose = 'plan_approval') = (recurring_plan_id is not null)),
  add constraint attachments_plan_fk foreign key (tenant_id, recurring_plan_id) references public.recurring_plans (tenant_id, id) on delete restrict;
comment on column public.attachments.recurring_plan_id is 'The recurring order this approval photo or document belongs to.';
create index attachments_plan_idx on public.attachments (tenant_id, recurring_plan_id) where recurring_plan_id is not null;

select pg_temp.swap('app.tg_attachments_order_upload_guard()', 'old.purpose in (''order_upload'', ''complaint_photo'', ''invoice_photo'')',
  'old.purpose in (''order_upload'', ''complaint_photo'', ''invoice_photo'', ''plan_approval'')');
select pg_temp.swap('app.tg_attachments_order_upload_guard()', 'new.purpose in (''order_upload'', ''complaint_photo'', ''invoice_photo'')',
  'new.purpose in (''order_upload'', ''complaint_photo'', ''invoice_photo'', ''plan_approval'')');
-- A replaced approval is not brought back from the recycle bin: the plan has one, the newest.
select pg_temp.swap('app.tg_recycle_bin_register()', 'if v_row ->> ''purpose'' = ''invoice_photo'' then', 'if v_row ->> ''purpose'' in (''invoice_photo'', ''plan_approval'') then');

select pg_temp.swap('app.can_use_attachment_path(text)', '  v_complaint uuid;
', '  v_complaint uuid;
  v_plan      uuid;
');
select pg_temp.swap('app.can_use_attachment_path(text)', '        v_complaint := v_parts[5]::uuid;
', '        v_complaint := v_parts[5]::uuid;
      elsif v_parts[4] = ''plans'' then
        v_plan := v_parts[5]::uuid;
');
select pg_temp.swap('app.can_use_attachment_path(text)', '  if v_job is null and v_complaint is null then', '  if v_plan is not null then
    return exists (select 1 from public.recurring_plans r
                   join public.attachments a on a.tenant_id = r.tenant_id and a.recurring_plan_id = r.id and a.purpose = ''plan_approval'' and a.storage_path = p_name
                   where r.tenant_id = app.current_tenant_id() and r.id = v_plan and app.recurring_may_see(r))
       and app.module_on(app.current_tenant_id(), ''recurring_orders'');
  end if;
  if v_job is null and v_complaint is null then');

-- The policy as it stands, with one more line; the mirror adds the read of the platform's Support.
do $$
declare
  v_using text := (select qual from pg_catalog.pg_policies where schemaname = 'public' and tablename = 'attachments' and policyname = 'attachments_select');
  v_mark  constant text := ' AND ((purpose <> ''invoice_photo''::text) OR ';
  v_line  constant text := ' AND ((purpose <> ''plan_approval''::text) OR (recurring_plan_id IN (SELECT rp.id FROM public.recurring_plans rp)))';
begin
  if position(v_mark in v_using) = 0 then
    raise exception 'The read rule of the files is not the one this change was written for.';
  end if;
  execute format('alter policy attachments_select on public.attachments using (%s)', replace(v_using, v_mark, v_line || v_mark));
end;
$$;

-- Records the file; the screen then sends it straight to storage with a one-time ticket. A newer one
-- takes the place of the old one, which is no longer shown.
create function app.recurring_file_add(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan public.recurring_plans := app.recurring_load(p);
  v_mime text := p ->> 'mime_type';
  v_size integer := (p ->> 'size_bytes')::integer;
  v_path text := p ->> 'storage_path';
  v_id   uuid;
begin
  if v_mime is null or v_mime not in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf') then
    perform app.jobs_fail('file_type_invalid', 'This type of file is not accepted here.');
  end if;
  if v_size is null or v_size < 1 or v_size > 5242880 then
    perform app.jobs_fail('file_too_big', 'A file can be up to 5 MB.');
  end if;
  if v_path is null or v_path !~ ('^' || v_plan.tenant_id || '/customers/' || v_plan.customer_id || '/plans/' || v_plan.id
       || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic|pdf)$') then
    perform app.jobs_fail('path_invalid', 'The file is not in this recurring order''s folder.', '42501');
  end if;
  insert into public.attachments (tenant_id, customer_id, recurring_plan_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
  values (v_plan.tenant_id, v_plan.customer_id, v_plan.id, 'plan_approval', v_path, left(coalesce(nullif(btrim(p ->> 'file_name'), ''), 'approval'), 200),
          v_mime, v_size, app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'plan_id', v_plan.id);
end;
$$;

-- The file has arrived: from now on it is the approval of this plan.
create function app.recurring_file_done(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan public.recurring_plans := app.recurring_load(p);
  v_file public.attachments;
begin
  select * into v_file from public.attachments a where a.tenant_id = v_plan.tenant_id and a.recurring_plan_id = v_plan.id and a.id = nullif(p ->> 'attachment_id', '')::uuid
    and a.deleted_at is null and a.erased_at is null for update;
  if v_file.id is null then
    perform app.jobs_fail('file_not_found', 'This file is not there any more.');
  end if;
  update public.attachments a set deleted_at = now(), deleted_by = app.current_staff_id(), delete_reason = 'Replaced by a newer one'
  where a.tenant_id = v_plan.tenant_id and a.recurring_plan_id = v_plan.id and a.id <> v_file.id and a.deleted_at is null and a.erased_at is null;
  update public.recurring_plans r set approval_attachment_id = v_file.id where r.id = v_plan.id;
  return jsonb_build_object('plan_id', v_plan.id);
end;
$$;

create function app.recurring_file_remove(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
begin
  update public.attachments a set deleted_at = now(), deleted_by = app.current_staff_id(), delete_reason = v_reason
  where a.tenant_id = v_plan.tenant_id and a.recurring_plan_id = v_plan.id and a.id = nullif(p ->> 'attachment_id', '')::uuid and a.deleted_at is null and a.erased_at is null;
  if not found then
    perform app.jobs_fail('file_not_found', 'This file is not there any more.');
  end if;
  update public.recurring_plans r set approval_attachment_id = null where r.id = v_plan.id and r.approval_attachment_id = (p ->> 'attachment_id')::uuid;
  return jsonb_build_object('plan_id', v_plan.id);
end;
$$;

-- The company's clean-up rule: once the recurring order has ended, counted from the later of the two.
select pg_temp.swap('app.retention_erase_photos(uuid,timestamp with time zone)', '    join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
    where a.tenant_id = p_tenant_id
      and a.purpose in (''job_photo'', ''proof_of_delivery'', ''checklist_photo'')
      and a.erased_at is null
      and a.created_at < p_before
      and (j.completed_at is not null or j.cancelled_at is not null)', '    left join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
    left join public.recurring_plans r on r.tenant_id = a.tenant_id and r.id = a.recurring_plan_id
    where a.tenant_id = p_tenant_id
      and a.purpose in (''job_photo'', ''proof_of_delivery'', ''checklist_photo'', ''plan_approval'')
      and a.erased_at is null
      and a.created_at < p_before
      and (j.completed_at is not null or j.cancelled_at is not null or r.ended_at < p_before)');
select pg_temp.swap('app.retention_counts(uuid,smallint,smallint,timestamp with time zone)', '               join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
               where a.tenant_id = p_tenant_id and a.purpose in (''job_photo'', ''proof_of_delivery'', ''checklist_photo'')', '               left join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
               left join public.recurring_plans r on r.tenant_id = a.tenant_id and r.id = a.recurring_plan_id
               where a.tenant_id = p_tenant_id and a.purpose in (''job_photo'', ''proof_of_delivery'', ''checklist_photo'', ''plan_approval'')');
select pg_temp.swap('app.retention_counts(uuid,smallint,smallint,timestamp with time zone)', '(j.completed_at is not null or j.cancelled_at is not null)',
  '(j.completed_at is not null or j.cancelled_at is not null or r.ended_at < p_now - make_interval(months => p_photo_months))');
-- An ended plan never changes, but the file it names may go: the plan keeps the empty record.

-- --------------------------------------------------------------------------- 3. the ready messages

alter table public.message_templates
  drop constraint message_templates_when_used_check,
  add constraint message_templates_when_used_check check (when_used in ('job_received', 'dispatched_tracking', 'completed_rating', 'verification_needed', 'cancelled',
    'pay_later_reminder', 'plan_confirmed', 'plan_ended', 'custom'));

-- A message about a recurring order has other blanks than one about an order.
select pg_temp.swap('app.tg_message_templates_validate()', '''driver name'', ''driver phone'', ''vehicle number'', ''date'', ''time''];
begin', '''driver name'', ''driver phone'', ''vehicle number'', ''date'', ''time''];
begin
  if new.when_used in (''plan_confirmed'', ''plan_ended'') then
    v_allowed := array[''customer name'', ''customer label'', ''workspace'', ''branch trade name'', ''branch phone'', ''staff name'', ''how often'', ''next date'', ''end date''];
  end if;');

select pg_temp.swap('public.messaging_job_panel(uuid)', 't.workspace_id = v_job.workspace_id and t.is_active)', 't.workspace_id = v_job.workspace_id and t.is_active
        and t.when_used not in (''plan_confirmed'', ''plan_ended''))');
select pg_temp.swap('app.msg_open_template(uuid,uuid)', 't.workspace_id = v_job.workspace_id and t.is_active;', 't.workspace_id = v_job.workspace_id and t.is_active
    and t.when_used not in (''plan_confirmed'', ''plan_ended'');');

select pg_temp.swap('app.create_workspace_defaults(uuid)', '     ''Hello {customer name}, {job number} has been cancelled. Call {branch phone} at {branch trade name} if this is a mistake.'')
', '     ''Hello {customer name}, {job number} has been cancelled. Call {branch phone} at {branch trade name} if this is a mistake.''),
    (''Plan confirmed'', ''plan_confirmed'',
     ''Hello {customer name}, your recurring order with {branch trade name} is confirmed: {how often}. The next one is on {next date} and it runs until {end date}. Call {branch phone} to change or stop it.''),
    (''Plan ended'', ''plan_ended'',
     ''Hello {customer name}, your recurring order with {branch trade name} ended on {end date}. Would you like it to continue? Reply here or call {branch phone}.'')
');
insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
select w.tenant_id, w.id, t.name, t.when_used, t.message_text
from public.workspaces w cross join (values
  ('Plan confirmed', 'plan_confirmed',
   'Hello {customer name}, your recurring order with {branch trade name} is confirmed: {how often}. The next one is on {next date} and it runs until {end date}. Call {branch phone} to change or stop it.'),
  ('Plan ended', 'plan_ended',
   'Hello {customer name}, your recurring order with {branch trade name} ended on {end date}. Would you like it to continue? Reply here or call {branch phone}.')
) as t(name, when_used, message_text)
where not exists (select 1 from public.message_templates m where m.workspace_id = w.id and m.when_used = t.when_used);

alter table public.recurring_plan_changes
  drop constraint recurring_plan_changes_change_kind_check,
  add constraint recurring_plan_changes_change_kind_check check (change_kind in ('created', 'confirmed', 'declined', 'skip_date', 'change_date', 'pause', 'resume',
    'cancel', 'edit', 'unreachable_pause', 'expired', 'auto_pause', 'date_missed', 'customer_merged', 'customer_removed', 'message_sent'));

create function app.recurring_how_often(p_plan public.recurring_plans) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_plan.repeat_every = 1 then 'every ' || p_plan.repeat_unit else 'every ' || p_plan.repeat_every || ' ' || p_plan.repeat_unit || 's' end
         || case when p_plan.repeat_unit = 'month' then ' on day ' || p_plan.day_of_month else '' end
$$;

-- The text with this plan's details, for WhatsApp on the person's own phone. Opening it counts as
-- sent, as with every other message, and takes the desk's task off the list.
create function app.recurring_message(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_item   public.follow_up_items;
  v_plan   public.recurring_plans;
  v_event  text := p ->> 'event';
  v_cust   public.customers;
  v_branch public.branches;
  v_tpl    public.message_templates;
  v_rs     jsonb;
  v_values jsonb;
begin
  select * into v_item from public.follow_up_items f where f.tenant_id = v_tenant and f.id = nullif(p ->> 'item_id', '')::uuid for update;
  select * into v_plan from public.recurring_plans r where r.tenant_id = v_tenant and r.id = coalesce(v_item.recurring_plan_id, nullif(p ->> 'plan_id', '')::uuid);
  if v_plan.id is null or not (v_plan.branch_id = any (app.branch_ids_with('jobs.manage_recurring')) or (v_item.id is not null and app.recurring_can_call(v_item))) then
    perform app.jobs_fail('plan_not_found', 'This recurring order is not one of yours.', '42501');
  end if;
  if v_event is null or v_event not in ('plan_confirmed', 'plan_ended')
     or (v_event = 'plan_confirmed' and v_plan.status <> 'active') or (v_event = 'plan_ended' and v_plan.status not in ('expired', 'cancelled')) then
    perform app.jobs_fail('message_not_now', 'This message does not fit the recurring order now.');
  end if;
  select * into v_cust from public.customers c where c.tenant_id = v_tenant and c.id = v_plan.customer_id;
  if v_cust.status <> 'active' or v_cust.mobile is null then
    perform app.jobs_fail('no_mobile', 'This customer has no mobile number.');
  end if;
  if app.recurring_unfit(v_plan) = 'no_contact' then
    perform app.jobs_fail('no_contact', 'This customer asked not to be contacted.');
  end if;
  select * into v_branch from public.branches b where b.tenant_id = v_tenant and b.id = v_plan.branch_id;
  select * into v_tpl from public.message_templates t where t.tenant_id = v_tenant and t.workspace_id = v_plan.workspace_id and t.when_used = v_event and t.is_active
  order by t.created_at, t.id limit 1;
  if v_tpl.id is null then
    perform app.jobs_fail('no_template', 'There is no ready message for this. Add one in Settings, Message templates.');
  end if;
  v_rs := app.regional_for(v_tenant, v_plan.branch_id);
  v_values := jsonb_build_object(
    'customer name', coalesce(v_cust.name, ''),
    'customer label', coalesce((select ts.customer_label_singular from public.tenant_settings ts where ts.tenant_id = v_tenant), ''),
    'workspace', (select w.display_name from public.workspaces w where w.tenant_id = v_tenant and w.id = v_plan.workspace_id),
    'branch trade name', v_branch.trade_name, 'branch phone', v_branch.phone,
    'staff name', coalesce((select sp.full_name from public.staff_profiles sp where sp.tenant_id = v_tenant and sp.id = app.current_staff_id()), ''),
    'how often', app.recurring_how_often(v_plan),
    'next date', coalesce(app.fmt_date((select n.day from app.recurring_next_days(array[v_plan.id]) n), v_rs), ''),
    'end date', app.fmt_date(least(v_plan.ends_on, (v_plan.ended_at at time zone (v_rs ->> 'time_zone'))::date), v_rs));
  perform app.recurring_log(v_plan, 'message_sent', p_details => jsonb_build_object('event', v_event));
  if v_event = 'plan_ended' then
    update public.follow_up_items f set status = 'done', outcome = 'sent', done_at = now(), done_by = app.current_staff_id()
    where f.tenant_id = v_tenant and f.recurring_plan_id = v_plan.id and f.kind = 'plan_expired_message' and f.status = 'open';
  end if;
  return app.msg_fill(v_tpl.message_text, v_values) || jsonb_build_object('number', ltrim(v_cust.mobile, '+'), 'template_name', v_tpl.name, 'plan_id', v_plan.id);
end;
$$;

-- The longest a recurring order may run (Phase 2 section 5.3). Those already running keep their last day.
create function app.recurring_set_max_months(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_months integer := (p ->> 'months')::integer;
begin
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change this.', '42501');
  end if;
  if v_months is null or v_months not between 1 and 60 then
    perform app.jobs_fail('months_invalid', 'Give a number of months from 1 to 60.');
  end if;
  update public.tenant_settings set recurring_max_months = v_months where tenant_id = app.current_tenant_id() and recurring_max_months <> v_months;
  return jsonb_build_object('months', v_months);
end;
$$;

select pg_temp.swap('public.recurring_action(uuid,inet,text,jsonb)', '    when ''item_done'' then v_out := app.recurring_item_done(v);
', '    when ''item_done'' then v_out := app.recurring_item_done(v);
    when ''message'' then v_out := app.recurring_message(v);
    when ''file_add'' then v_out := app.recurring_file_add(v);
    when ''file_done'' then v_out := app.recurring_file_done(v);
    when ''file_remove'' then v_out := app.recurring_file_remove(v);
    when ''set_max_months'' then v_out := app.recurring_set_max_months(v);
');

-- ------------------------------------------------------------------------ 4. the reminder call

-- Its own screen counts the calls nobody answers; the lead answers would not.
select pg_temp.swap('app.leads_item_call(jsonb)', '  v_item := app.leads_load_item(nullif(p ->> ''item_id'', '''')::uuid);
', '  v_item := app.leads_load_item(nullif(p ->> ''item_id'', '''')::uuid);
  if v_item.kind = ''reminder_plan_call'' then
    perform app.jobs_fail(''item_kind_invalid'', ''This item is handled on its own screen.'');
  end if;
');
-- "Yes, and make the order now": the same step as for any other call, written on the plan as well.
select pg_temp.swap('app.leads_item_convert(jsonb)', '  update public.follow_up_items set status = ''done'', outcome = ''interested_convert''', '  if v_item.kind = ''reminder_plan_call'' then
    insert into public.recurring_plan_calls (tenant_id, branch_id, plan_id, follow_up_item_id, call_purpose, for_on, outcome, request_key, created_by)
    select r.tenant_id, r.branch_id, r.id, v_item.id, ''reminder'', app.recurring_item_day(v_item), ''confirmed'', gen_random_uuid(), app.current_staff_id()
    from public.recurring_plans r where r.tenant_id = v_item.tenant_id and r.id = v_item.recurring_plan_id;
    update public.recurring_plans r set unreachable_in_row = 0
    where r.tenant_id = v_item.tenant_id and r.id = v_item.recurring_plan_id and r.unreachable_in_row > 0 and r.ended_at is null;
  end if;
  update public.follow_up_items set status = ''done'', outcome = ''interested_convert''');

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'app' and p.proname in ('recurring_visit_day', 'recurring_file_add', 'recurring_file_done', 'recurring_file_remove', 'recurring_message', 'recurring_set_max_months',
               'recurring_how_often', 'recurring_may_see', 'recurring_next_days', 'recurring_coming', 'recurring_signers', 'follow_up_href', 'recurring_item_day')
                or n.nspname = 'public' and p.proname in ('recurring_list', 'recurring_plan_page', 'recurring_form', 'recurring_calls', 'recurring_call_page')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_f);
    execute format('grant execute on function %s to service_role', v_f);
  end loop;
end;
$$;
grant execute on function app.recurring_next_days(uuid[]), app.recurring_coming(uuid), app.recurring_signers(), app.follow_up_href(text, uuid, uuid), app.recurring_item_day(public.follow_up_items),
  public.recurring_list(jsonb), public.recurring_plan_page(uuid), public.recurring_form(jsonb), public.recurring_calls(jsonb), public.recurring_call_page(uuid) to authenticated;

drop function pg_temp.swap(regprocedure, text, text);
