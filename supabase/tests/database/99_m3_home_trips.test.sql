-- The staff frame and Home in one read each (DL-5752). Every part of the two answers is compared with the single
-- question it took the place of, for every role of two companies and at each location: the same rows, the same numbers.
begin;
\ir _fixtures.psql

select no_plan();

-- ======================================================================== what there is to count
-- Sixty orders in every workspace of every location of both companies, over twelve days: waiting leads, open, completed
-- and cancelled ones.
create temp table made as
select x.*, g as n, gen_random_uuid() as job_id, g % 5 = 0 as is_pending, g % 5 <> 0 and g % 7 = 0 as is_cancelled,
       g % 5 <> 0 and g % 7 <> 0 and g % 6 = 0 as is_completed, now() - make_interval(hours => (g - 1) * 5) as at
from generate_series(1, 60) g
cross join (
  select w.tenant_id as tenant, b.id as branch, w.id as workspace, row_number() over (order by b.id, w.id) as place,
         (select s.id from public.workspace_stages s where s.workspace_id = w.id and not s.is_hidden and s.tag not in ('completed', 'cancelled')
          order by s.sort_order limit 1) as stage,
         (select c.id from public.customers c where c.tenant_id = w.tenant_id order by c.id limit 1) as customer,
         (select sp.id from public.staff_profiles sp where sp.tenant_id = w.tenant_id order by sp.id limit 1) as staff
  from public.workspaces w join public.branches b on b.tenant_id = w.tenant_id
  where w.tenant_id in (:tenant_a, :tenant_b)) x;
set local session_replication_role = replica;
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id,
                         stage_changed_at, is_pending_lead, completed_at, completed_by, cancelled_at, cancelled_by, cancel_reason,
                         first_entry_by, created_by, created_at)
select m.job_id, m.tenant, m.branch, m.workspace, 'HT-' || (700000 + m.place * 100 + m.n), m.customer, 'phone', m.at::date, 'Something to do',
       case when not m.is_pending then m.stage end, m.at, m.is_pending, case when m.is_completed then m.at end, case when m.is_completed then m.staff end,
       case when m.is_cancelled then m.at end, case when m.is_cancelled then m.staff end, case when m.is_cancelled then 'duplicate' end,
       m.staff, m.staff, m.at
from made m;
-- A field person works on orders in every location, also where they do not belong.
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
select m.tenant, m.job_id, :a_field1, 'assigned' from made m where m.tenant = :tenant_a and m.n in (1, 2, 5, 10, 11);
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, status)
select sp.tenant_id, (select b.id from public.branches b where b.tenant_id = sp.tenant_id order by b.id limit 1), sp.id,
       '+9190000' || lpad((row_number() over ())::text, 5, '0'), s
from public.staff_profiles sp cross join unnest(array['new', 'follow_up', 'closed_invalid']) s where sp.tenant_id in (:tenant_a, :tenant_b);
insert into public.complaints (tenant_id, branch_id, complaint_number, customer_id, category_id, description, assigned_staff_id, status, resolution_note)
select b.tenant_id, b.id, 'HT-' || row_number() over (), (select c.id from public.customers c where c.tenant_id = b.tenant_id order by c.id limit 1),
       (select k.id from public.choice_lists k where k.tenant_id = b.tenant_id order by k.id limit 1), 'Something went wrong',
       (select sp.id from public.staff_profiles sp where sp.tenant_id = b.tenant_id order by sp.id limit 1), s, 'Settled'
from public.branches b cross join unnest(array['open', 'in_progress', 'reopened', 'resolved', 'closed']) s where b.tenant_id in (:tenant_a, :tenant_b);
insert into public.quick_entry_buttons (id, tenant_id, workspace_id, label, is_active)
select gen_random_uuid(), w.tenant_id, w.id, left('Trip ' || n || ' ' || w.job_number_prefix, 20), n = 1
from public.workspaces w cross join generate_series(1, 2) n where w.tenant_id in (:tenant_a, :tenant_b);
insert into public.quick_entry_button_branches (tenant_id, button_id, branch_id, is_enabled)
select q.tenant_id, q.id, b.id, b.id <> :a_branch_child from public.quick_entry_buttons q join public.branches b on b.tenant_id = q.tenant_id
where q.label like 'Trip %';
insert into public.tenant_setup (tenant_id, done_steps) values (:tenant_b, '{company}') on conflict (tenant_id) do update set done_steps = '{company}', finished_at = null;
update public.branches set uses_own_format = true, override_time_format = '24h' where id = :a_branch_child;
set local session_replication_role = origin;

-- ======================================================================== the single questions, as the pages asked them
create function pg_temp.sorted(j jsonb) returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(x order by x::text), '[]'::jsonb) from jsonb_array_elements(j) x $$;
grant execute on function pg_temp.sorted(jsonb) to authenticated;

create function pg_temp.frame_before(p_user uuid, p_branch uuid) returns jsonb language plpgsql as $$
declare v jsonb; v_staff uuid; v_tenant uuid;
begin
  select id, tenant_id into v_staff, v_tenant from public.staff_profiles where user_id = p_user;
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := jsonb_build_object(
    'settings', (select to_jsonb(x) from (select customer_label_singular, customer_label_plural, clock_show_date, mask_phones, is_setup_shown, country_code, state_code, phone_country_code,
        time_zone, currency_code, time_format, date_format, number_format, support_name, support_email, support_phone
        from public.tenant_settings where tenant_id = v_tenant) x),
    'branch_formats', (select to_jsonb(x) from (select uses_own_format, override_country_code, override_state_code, override_phone_country_code, override_time_zone,
        override_time_format, override_date_format, override_number_format from public.branches where tenant_id = v_tenant and id = p_branch) x),
    'rail_tone', (select rail_tone from public.staff_profiles where id = v_staff),
    'plan', public.my_company_plan(),
    'landing', public.my_landing_path(),
    'branches', (select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), '[]') from (select id, name, short_name, is_active from public.branches where is_active) x),
    'workspaces', (select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), '[]') from (select id, display_name, sort_order from public.workspaces where is_active) x),
    'branch_workspaces', (select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), '[]') from (select branch_id, workspace_id from public.branch_workspaces where is_enabled) x),
    'buttons', (select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), '[]') from (select id, workspace_id, label, colour, icon, sort_order from public.quick_entry_buttons where is_active) x),
    'button_branches', (select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), '[]') from (select button_id, branch_id from public.quick_entry_button_branches where is_enabled) x),
    'pending', (select coalesce(jsonb_object_agg(workspace_id, n), '{}') from (select workspace_id, count(*) as n from public.jobs
        where is_pending_lead and completed_at is null and cancelled_at is null group by workspace_id) x),
    'my_leads', (select count(*) from public.leads where owner_staff_id = v_staff and status in ('new', 'follow_up')),
    'complaints', (select count(*) from public.complaints where status in ('open', 'in_progress', 'reopened')));
  perform set_config('role', 'none', true);
  return v;
end; $$;

create function pg_temp.frame_now(p_user uuid, p_branch uuid) returns jsonb language plpgsql as $$
declare v jsonb; k text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.staff_frame(p_branch);
  perform set_config('role', 'none', true);
  foreach k in array array['branches', 'workspaces', 'branch_workspaces', 'buttons', 'button_branches'] loop
    v := jsonb_set(v, array[k], pg_temp.sorted(v -> k));
  end loop;
  return v;
end; $$;

-- Home: the workspaces come from the person's own job locations, each with its board; the days are counted one by one
-- in the locations the Today board names; the rest is asked only of whom it is shown to.
create function pg_temp.home_before(p_user uuid, p_branch uuid) returns jsonb language plpgsql as $$
declare
  v_tenant uuid; v_tz text; v_today date; v_board jsonb; v_mine uuid[]; v_places uuid[]; v_spaces jsonb; v_days jsonb := '[]'; v jsonb; r record; i int; n bigint;
begin
  select tenant_id into v_tenant from public.staff_profiles where user_id = p_user;
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v_board := public.today_board(p_branch);
  v_mine := array(select jsonb_array_elements_text(public.my_access() -> 'job_branch_ids'))::uuid[];
  select time_zone into v_tz from public.tenant_settings where tenant_id = v_tenant;
  v_today := (now() at time zone v_tz)::date;
  if (public.my_access() -> 'permissions') ? 'jobs.view_queue' then
    v_spaces := '[]';
    for r in select w.id, w.display_name from public.workspaces w where w.is_active
             and exists (select 1 from public.branch_workspaces l where l.workspace_id = w.id and l.is_enabled and l.branch_id = any (v_mine)
                         and (p_branch is null or l.branch_id = p_branch)) order by w.sort_order, w.display_name loop
      v := public.workspace_board(r.id, p_branch);
      v_spaces := v_spaces || jsonb_build_object('id', r.id, 'name', r.display_name, 'jobs', v -> 'jobs',
        'stages', (select coalesce(jsonb_agg(jsonb_build_object('id', s ->> 'id', 'name', s ->> 'name') order by s ->> 'id'), '[]') from jsonb_array_elements(v -> 'stages') s));
    end loop;
  end if;
  if coalesce((v_board #>> '{can,stages}')::boolean, false) then
    v_places := case when p_branch is not null then array[p_branch] else array(select (b ->> 'id')::uuid from jsonb_array_elements(v_board -> 'branches') b) end;
    if cardinality(v_places) > 0 then
      for i in reverse 7..0 loop
        select count(*) into n from public.jobs where not is_pending_lead and cancelled_at is null and tenant_id = v_tenant and branch_id = any (v_places)
          and created_at >= (v_today - i)::timestamp at time zone v_tz and created_at < (v_today - i + 1)::timestamp at time zone v_tz;
        v_days := v_days || jsonb_build_object('day', v_today - i, 'count', n);
      end loop;
    end if;
  end if;
  v := jsonb_build_object(
    'workspaces', v_spaces, 'order_days', nullif(v_days, '[]'),
    'auto_cancel_at', (select pending_auto_cancel_at from public.tenant_settings where tenant_id = v_tenant),
    'country_code', (select phone_country_code from public.tenant_settings where tenant_id = v_tenant),
    'cancel_categories', case when (public.my_access() -> 'permissions') ? 'jobs.cancel' then
       (select coalesce(jsonb_agg(to_jsonb(x) order by x.sort_order, x.name), '[]') from (select id, name, is_text_required, is_active, sort_order from public.job_cancel_categories) x) end,
    'locations', case when p_branch is not null then
       (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]') from public.branches where is_active
          and id = any (array(select jsonb_array_elements_text(public.my_access() -> 'branch_ids'))::uuid[])) end,
    'setup', case when (public.my_access() ->> 'is_owner')::boolean then
       (select to_jsonb(x) from (select done_steps, skipped_steps, finished_at from public.tenant_setup where tenant_id = v_tenant) x) end);
  perform set_config('role', 'none', true);
  return v;
end; $$;

create function pg_temp.home_now(p_user uuid, p_branch uuid, p_is_refresh boolean default false) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.home_page(p_branch, p_is_refresh);
  perform set_config('role', 'none', true);
  -- The stages of a workspace come in no order; the screen looks them up by id.
  if jsonb_typeof(v -> 'workspaces') = 'array' then
    v := jsonb_set(v, '{workspaces}', (select coalesce(jsonb_agg(jsonb_set(w, '{stages}',
      (select coalesce(jsonb_agg(s order by s ->> 'id'), '[]') from jsonb_array_elements(w -> 'stages') s)) order by o), '[]')
      from jsonb_array_elements(v -> 'workspaces') with ordinality t(w, o)));
  end if;
  return v;
end; $$;

-- ======================================================================== the same answers, person by person, place by place
create temp table people as
select sp.id, sp.username, sp.tenant_id from public.staff_profiles sp where sp.tenant_id in (:tenant_a, :tenant_b) and sp.disabled_at is null and sp.user_id is not null;
create temp table places as
select null::uuid as id, 'everywhere' as name union all select b.id, b.name || ' ' || left(b.id::text, 4) from public.branches b where b.tenant_id in (:tenant_a, :tenant_b);
create temp table answers as
select p.id as person, p.username, p.tenant_id, l.id as place, l.name,
       pg_temp.frame_before(p.id, l.id) as frame_before, pg_temp.frame_now(p.id, l.id) as frame_now,
       pg_temp.home_before(p.id, l.id) as home_before, pg_temp.home_now(p.id, l.id) as home_now
from people p cross join places l;

select is(a.frame_now -> k, a.frame_before -> k, format('frame: %s of %s, %s', k, a.username, a.name))
from answers a cross join lateral jsonb_object_keys(a.frame_before) k order by a.username, a.name, k;
select is(array(select jsonb_object_keys(a.frame_now) order by 1), array(select jsonb_object_keys(a.frame_before) order by 1), 'frame: and nothing besides') from answers a limit 1;
-- A location that is not the person's gives Home nothing back from the Today board; the page then asks for all of them.
select is(a.home_now -> k, a.home_before -> k, format('home: %s of %s, %s', k, a.username, a.name))
from answers a cross join lateral jsonb_object_keys(a.home_before) k order by a.username, a.name, k;
select is(array(select jsonb_object_keys(a.home_now) order by 1), array(select jsonb_object_keys(a.home_before) order by 1), 'home: and nothing besides') from answers a limit 1;

-- The comparison above says something: there is a lot to see for some, and little for others.
select ok(count(distinct home_now -> 'workspaces') > 3 and count(distinct home_now -> 'order_days') > 3 and count(distinct frame_now -> 'pending') > 2
          and count(distinct frame_now -> 'complaints') > 2 and count(distinct frame_now -> 'my_leads') >= 1, 'people see different numbers') from answers;
select ok((frame_now ->> 'my_leads')::int >= 2 and jsonb_array_length(home_now -> 'order_days') = 8 and (home_now #>> '{order_days,7,count}')::int > 0
          and jsonb_array_length(home_now #> '{workspaces,0,jobs}') > 10, 'the Owner sees leads, days and open orders') from answers where person = :a_owner and place is null;
select is(home_now -> 'workspaces', 'null'::jsonb, 'someone without the right to the orders gets no workspace') from answers where person = :a_field2 and place is null;
select is(home_now -> 'order_days', 'null'::jsonb, 'and no count of them') from answers where person = :a_field2 and place is null;
select is(count(*)::int, 0, 'only a Super Admin gets the set-up') from answers a
where jsonb_typeof(home_now -> 'setup') = 'object' and not exists (select 1 from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.id = a.person and r.base_key = 'owner');

-- ======================================================================== the same person after every right is taken away
update public.role_permissions set is_granted = false where role_id = (select role_id from public.staff_profiles where id = :a_reception);
select is(pg_temp.frame_now(:a_reception, null) -> k, pg_temp.frame_before(:a_reception, null) -> k, 'without a right, the frame: ' || k)
from jsonb_object_keys((select frame_before from answers limit 1)) k order by k;
select is(pg_temp.home_now(:a_reception, l.id) -> k, pg_temp.home_before(:a_reception, l.id) -> k, format('without a right, Home: %s, %s', k, l.name))
from places l cross join jsonb_object_keys((select home_before from answers limit 1)) k order by l.name, k;
select ok(pg_temp.frame_now(:a_reception, null) @> '{"complaints": 0}'
          and pg_temp.home_now(:a_reception, null) @> '{"workspaces": null, "order_days": null, "cancel_categories": null, "setup": null}',
          'and no order, no complaint and no reason to cancel with');

-- ======================================================================== nothing of another company
select is(count(*)::int, 0, 'no id of the other company is in anyone''s answer')
from answers a join (
  select tenant_id, id from public.jobs union all select tenant_id, id from public.workspaces union all select tenant_id, id from public.branches
  union all select tenant_id, id from public.quick_entry_buttons union all select tenant_id, id from public.job_cancel_categories) o on o.tenant_id <> a.tenant_id
where a.place is null and position(o.id::text in a.frame_now::text || a.home_now::text) > 0;

-- ======================================================================== the live refresh counts today only
select is(pg_temp.home_now(:a_owner, null, true) -> 'order_days', jsonb_build_array(a.home_now #> '{order_days,7}'), 'a refresh counts today again, and only today')
from answers a where a.person = :a_owner and a.place is null;
select is(pg_temp.home_now(:a_owner, null, true) -> 'workspaces', a.home_now -> 'workspaces', 'with the same orders')
from answers a where a.person = :a_owner and a.place is null;
select ok(pg_temp.home_now(:b_owner, null, true) @> '{"cancel_categories": null, "locations": null, "setup": null}', 'and without what the open page has already');

-- ======================================================================== who may ask at all
select is(pg_temp.frame_now(:super_admin, null), null, 'someone without a company has no frame');
select is(pg_temp.home_now(:super_admin, null), null, 'and no Home');
select ok(not has_function_privilege('anon', f, 'execute') and has_function_privilege('authenticated', f, 'execute'), f || ': only for people who are signed in')
from unnest(array['public.staff_frame(uuid)', 'public.home_page(uuid, boolean)']) f;
select ok(not p.prosecdef and p.provolatile = 's', p.proname || ': reads as the person, changes nothing')
from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('staff_frame', 'home_page');

select * from finish();
rollback;
