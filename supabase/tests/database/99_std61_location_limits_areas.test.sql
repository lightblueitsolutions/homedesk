-- Standard 6.4 (limits per person and location), every area (DL-5240, card TC-P10M4-02).
-- For each area: with nothing switched off the person reaches the clinic; with that area switched
-- off at the clinic they do not, and the other location still answers. Also: a person who sees every
-- location gets no shortcut around a limit, the Owner is never limited, and a list of the only
-- places that may ask for a location without an area.
begin;
\ir _fixtures.psql

select plan(54);

\set r_wide '''d1e00000-0000-4000-8000-0000000006b1'''
\set r_all '''d1e00000-0000-4000-8000-0000000006b2'''
\set u_wide '''d1c00000-0000-4000-8000-0000000006c1'''
\set u_all '''d1c00000-0000-4000-8000-0000000006c2'''

-- One person at both locations, one who sees every location. Neither is the Owner.
insert into public.roles (id, tenant_id, name) values
  (:r_wide, :tenant_a, 'Two-site lead'), (:r_all, :tenant_a, 'Every-site lead');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, r, k, 'full'
from unnest(array[:r_wide::uuid, :r_all::uuid]) r,
     unnest(array['customers.view', 'jobs.view_queue', 'jobs.dispatch', 'jobs.restore_recycle_bin', 'money.view_all_cash',
                  'money.record_payment', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'insights.view_reports',
                  'messaging.send_announcements', 'messaging.view_ratings', 'field.manage_vehicles']) k;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values (:tenant_a, :r_all, 'access.all_branches', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:u_wide, :tenant_a, 'Two Site Lead', 'demo.twolead', '9000000691', :r_wide),
  (:u_all, :tenant_a, 'Every Site Lead', 'demo.everylead', '9000000692', :r_all);
insert into public.staff_branches (tenant_id, staff_id, branch_id)
select :tenant_a, u, b from unnest(array[:u_wide::uuid, :u_all::uuid]) u, unnest(array[:a_branch_parent::uuid, :a_branch_child::uuid]) b;
insert into auth.users (id, email) values (:u_wide, 'twolead@test.invalid'), (:u_all, 'everylead@test.invalid');
update public.staff_profiles set user_id = id where id in (:u_wide, :u_all);
update public.tenant_settings set rating_visibility = 'by_role' where tenant_id = :tenant_a;
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;

insert into public.vehicles (id, tenant_id, name, vehicle_number, created_by)
values ('d1f00000-0000-4000-8000-0000000006d1', :tenant_a, 'Limit van', 'KL 01 LIMIT 1', :a_owner);
insert into public.vehicle_branches (tenant_id, vehicle_id, branch_id) values
  (:tenant_a, 'd1f00000-0000-4000-8000-0000000006d1', :a_branch_parent);
insert into public.external_drivers (id, tenant_id, name, phone, vehicle_number, created_by)
values ('d1f00000-0000-4000-8000-0000000006e1', :tenant_a, 'Limit Driver', '9000000699', 'KL 01 LIMIT 2', :a_owner);
insert into public.external_driver_branches (tenant_id, driver_id, branch_id) values
  (:tenant_a, 'd1f00000-0000-4000-8000-0000000006e1', :a_branch_parent);

-- Asks as this person (with the database rules on); true / false / the refusal's name.
create function pg_temp.ask(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  -- "inside:" asks a check that only other functions use; everything else runs as the person.
  if p_sql not like 'inside:%' then
    perform set_config('role', 'authenticated', true);
  end if;
  begin
    execute replace(p_sql, 'inside:', '') into v;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    v := case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
-- The same through the server door (its actions are not callable by a person directly).
create function pg_temp.ask_door(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  begin
    execute p_sql into v;
    v := 'ok';
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    v := case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  return v;
end;
$$;
create function pg_temp.limit_to(p_user uuid, p_area text) returns void
language plpgsql as $$
begin
  update public.staff_module_exclusions set is_active = false where staff_id = p_user;
  if p_area is not null then
    insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
    values ('d1000000-0000-4000-8000-000000000000', p_user, 'd1b00000-0000-4000-8000-000000000001', p_area)
    on conflict (staff_id, branch_id, area) do update set is_active = true;
  end if;
end;
$$;

create temp table t as
select (select id from public.jobs where tenant_id = :tenant_a and branch_id = :a_branch_parent and completed_at is null
        order by job_number limit 1) as job;

-- ======================================================================== one row per check
-- Every question is about the clinic; "want" is the answer with nothing switched off, "off" the
-- answer once the area is switched off there.
create temp table checks (n serial, area text, label text, ask text, want text, off text);
insert into checks (area, label, ask, want, off)
select c.area, c.label, format(c.ask, :a_branch_parent, t.job), c.want, c.off
from t, (values
  ('money', 'cash of the location (second level)', 'inside:select app.money_is_level2(%1$L)', 'true', 'false'),
  ('jobs', 'message the customer of an order', 'inside:select app.msg_can_message(j) from public.jobs j where j.id = %2$L', 'true', 'false'),
  ('jobs', 'booked times', 'select count(*) > 0 from public.appointment_slots where branch_id = %1$L', 'true', 'false'),
  ('jobs', 'the recycle bin', 'select count(*) > 0 from public.recycle_bin where job_id is not null', 'true', 'false'),
  ('jobs', 'changes of a customer''s place', 'select count(*) > 0 from public.location_changes where branch_id = %1$L', 'true', 'false'),
  ('loyalty', 'points on an order', 'select public.points_for_job(%2$L) is not null', 'true', 'false'),
  ('insights', 'reports of the location', 'select cardinality(app.report_scope(%1$L)) = 1', 'true', 'false'),
  ('insights', 'reports of "every location"', 'select %1$L::uuid = any (app.report_scope(null))', 'true', 'false'),
  ('messages', 'ratings', 'select count(*) > 0 from public.ratings where branch_id = %1$L', 'true', 'false'),
  ('messages', 'the audience list of an announcement',
   'select exists (select 1 from jsonb_array_elements(public.announcements_audience() -> ''branches'') b where b ->> ''id'' = %1$L)', 'true', 'false')
) as c(area, label, ask, want, off);

select is(pg_temp.ask(:u_wide, c.ask), c.want, c.area || ': before, the clinic answers for ' || c.label) from checks c order by c.n;
create function pg_temp.limited(p_user uuid, p_area text, p_ask text) returns text
language plpgsql as $$
begin
  perform pg_temp.limit_to(p_user, p_area);
  return pg_temp.ask(p_user, p_ask);
end;
$$;
select is(pg_temp.limited(:u_wide, c.area, c.ask), c.off, c.area || ' off at the clinic: no ' || c.label) from checks c order by c.n;
select is(pg_temp.limited(:u_all, c.area, c.ask), c.off, 'also for someone who sees every location: no ' || c.label) from checks c order by c.n;

-- ======================================================================== the other location still answers
select pg_temp.limit_to(:u_wide, 'money');
select is(pg_temp.ask(:u_wide, format('inside:select app.money_is_level2(%L)', :a_branch_child)), 'true', 'money off at the clinic leaves the other location''s cash');
select isnt(pg_temp.ask(:u_wide, format('select count(*) from public.jobs where branch_id = %L', :a_branch_parent)), '0', 'and the clinic''s orders');
select is(pg_temp.ask_door(:u_wide, format($$select app.pay_later_record_settlement(jsonb_build_object('request_key', gen_random_uuid(), 'branch_id', %L))$$, :a_branch_parent)),
  'not_allowed', 'money off: no Pay Later repayment at the clinic');
select isnt(pg_temp.ask_door(:u_wide, format($$select app.pay_later_record_settlement(jsonb_build_object('request_key', gen_random_uuid(), 'branch_id', %L))$$, :a_branch_child)),
  'not_allowed', 'the other location gets past that check');

-- ======================================================================== announcements
select pg_temp.limit_to(:u_wide, 'messages'), pg_temp.limit_to(:u_all, 'messages');
create function pg_temp.send(p_branches uuid[]) returns text
language sql as $$
  select format('select app.ann_send(%L::jsonb)', jsonb_build_object('title', 'Limit test', 'message', 'Hello', 'must_acknowledge', false,
    'branch_ids', to_jsonb(p_branches), 'role_ids', '[]'::jsonb)) $$;
select is(pg_temp.ask_door(:u_wide, pg_temp.send(array[:a_branch_parent::uuid])), 'branch_not_allowed', 'messages off: nothing is sent to the clinic');
select is(pg_temp.ask_door(:u_wide, pg_temp.send(array[:a_branch_child::uuid])), 'ok', 'the other location still gets it');
select is(pg_temp.ask_door(:u_all, pg_temp.send('{}')), 'branch_not_allowed',
  'someone who sees every location cannot send to "everyone" around the limit');
select is(pg_temp.ask(:u_all, $$select public.announcements_audience() ->> 'all_branches'$$), 'false', 'and the screen asks them to pick locations');
select pg_temp.limit_to(:u_all, null);
select is(pg_temp.ask_door(:u_all, pg_temp.send('{}')), 'ok', 'without a limit they still can');

-- ======================================================================== vehicles and external drivers
\set veh '''select count(*) from public.vehicles where id = ''''d1f00000-0000-4000-8000-0000000006d1'''''''
\set drv '''select count(*) from public.external_drivers where id = ''''d1f00000-0000-4000-8000-0000000006e1'''''''
select pg_temp.limit_to(:u_wide, 'field'), pg_temp.limit_to(:u_all, 'field');
select is(pg_temp.ask(:u_wide, :veh), '1', 'field off but orders on: a dispatcher still sees the vehicle to send');
delete from public.role_permissions where role_id in (:r_wide, :r_all) and permission_key = 'jobs.dispatch';
select is(pg_temp.ask(:u_wide, :veh) || pg_temp.ask(:u_wide, :drv), '00', 'field off and no dispatch right: neither vehicle nor driver');
select is(pg_temp.ask(:u_all, :veh) || pg_temp.ask(:u_all, :drv), '00', 'the same for someone who sees every location');
select is(pg_temp.ask(:u_wide, $$with x as (update public.vehicles set is_active = is_active returning 1) select count(*) from x$$), '0',
  'and they change no vehicle of the clinic');
select pg_temp.limit_to(:u_wide, null), pg_temp.limit_to(:u_all, null);
select is(pg_temp.ask(:u_wide, :veh) || pg_temp.ask(:u_all, :drv), '11', 'switched back on, both are there');

-- ======================================================================== branch manager: staff pay, field work, dashboard
create temp table m as select pg_temp.ask(:a_manager, 'select app.field_manager_branch_ids()::text') as field_before,
                              pg_temp.ask(:a_manager, format('inside:select app.driver_pay_can_assign(%L, %L, null)', :tenant_a, :a_reception)) as pay_before;
select ok((select field_before like '%' || :a_branch_parent || '%' and pay_before = 'true' from m), 'before, the manager runs the clinic''s field work and driver pay');
select is(pg_temp.limited(:a_manager, 'field', format('select %L = any (app.field_manager_branch_ids())', :a_branch_parent)), 'false',
  'field off at the clinic: no field work of the clinic');
select is(pg_temp.limited(:a_manager, 'earnings', format('inside:select app.driver_pay_can_assign(%L, %L, null)', :tenant_a, :a_reception)), 'false',
  'staff pay off: the manager puts nobody of the clinic on a pay plan');
select pg_temp.limit_to(:a_manager, null);

-- ======================================================================== the Owner is never limited
select pg_temp.limit_to(:a_owner, 'money');
select is(pg_temp.ask(:a_owner, format('inside:select app.money_is_level2(%L)', :a_branch_parent)), 'true', 'a stored limit never applies to the Owner');
select is(pg_temp.ask(:a_owner, $$select app.is_area_limited('money')$$), 'false', 'nor counts as one');

-- ======================================================================== guard for later changes
select is((select string_agg(n.nspname || '.' || p.proname, ' ' order by n.nspname, p.proname)
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('app', 'public') and p.prosrc ~ '(can_see_branch|visible_branch_ids)\('),
  'app.admin_save_branch_format app.admin_save_module_exclusions app.admin_save_staff app.ann_is_for_me app.booking_branch_link '
  || 'app.booking_save_appointments app.can_see_branch app.can_see_branch_for app.can_see_staff app.far_branch_ids app.home_branch_ids_for app.hub_branch_ids '
  || 'app.is_hub_branch app.my_seeable_staff_ids app.named_branch_ids app.visible_branch_ids_for public.booking_settings public.my_access',
  'only staff, settings and "which locations are mine" ask without an area: a new check names its area (can_see_branch_for, visible_branch_ids_for)');
select is((select string_agg(policyname, ' ' order by policyname) from pg_policies
           where schemaname = 'public' and (coalesce(qual, '') || coalesce(with_check, '')) ~ '(can_see_branch|visible_branch_ids)\('),
  'activity_log_select announcements_select booking_links_select branch_managers_select '
  || 'staff_branches_insert staff_branches_select staff_branches_update staff_module_exclusions_select',
  'the same for the row rules');
-- M4B (DL-5923): the names of the locations whose orders a person handles. Names only, so only these.
select is((select string_agg(policyname, ' ' order by policyname) from pg_policies
           where schemaname = 'public' and (coalesce(qual, '') || coalesce(with_check, '')) ~ 'named_branch_ids\('),
  'branch_holidays_select branch_hours_select branch_workspaces_select branches_select',
  'the single front desk opens the names, hours and workspaces of a location by row rule, and nothing else');
select is((select string_agg(n.nspname || '.' || p.proname, ' ' order by n.nspname, p.proname)
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('app', 'public') and p.prosrc ~ 'named_branch_ids\('),
  'public.staff_directory public.today_board', 'and the names of its staff and its counts on the home page');
select ok((select p.prosrc like '%visible_branch_ids_for(''money'')%' and p.prosrc like '%visible_branch_ids_for(''messages'')%'
                  and p.prosrc like '%visible_branch_ids_for(''jobs'')%'
           from pg_proc p where p.oid = 'public.today_board(uuid)'::regprocedure),
  'Today''s sales, ratings and "Out now" each follow their own area');

select * from finish();
rollback;
