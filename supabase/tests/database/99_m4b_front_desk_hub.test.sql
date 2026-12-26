-- M4B, card TC-P22M4-04 (DL-5923, DL-5924): one front desk for every location. With the switch on, whoever may view
-- the queue handles the orders of every location; money, pay, approvals, corrections of finished orders,
-- complaints and the recycle bin stay with their own locations, and a location closed to a person stays closed.
begin;
\ir _fixtures.psql

select plan(84);

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
-- A save through a server door: 'ok', or the rule that refused.
create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid := pg_temp.session_of(p_user);
begin
  execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.46'::inet, p_action, p_args;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_,]+$' then v_hint else v_state end;
end;
$$;
-- A read or a write on a table, or a browser function, as a signed-in person.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  execute p_sql into v;
  reset role;
  return v;
end;
$$;
create function pg_temp.write_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_rows integer;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  begin
    execute p_sql;
    get diagnostics v_rows = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    reset role;
    return v_state;
  end;
  reset role;
  return v_rows::text;
end;
$$;
-- An order taken by the Super Admin, no longer a lead.
create function pg_temp.entry(p_branch uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  v_id := (public.jobs_action(pg_temp.session_of('d1c00000-0000-4000-8000-000000000001'), '198.51.100.46'::inet, 'create_first_entry',
    jsonb_build_object('entry', jsonb_build_object('branch_id', p_branch, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
      'mobile', p_mobile, 'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes',
      'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) #>> '{data,jobs,0,id}')::uuid;
  if (select is_pending_lead from public.jobs where id = v_id) then
    perform public.jobs_action(pg_temp.session_of('d1c00000-0000-4000-8000-000000000001'), '198.51.100.46'::inet, 'confirm_pending_lead', jsonb_build_object('job_id', v_id));
  end if;
  return v_id;
end;
$$;
create function pg_temp.finish(p_job uuid, p_ago interval default interval '1 hour') returns void language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed'),
    completed_at = now() - p_ago, completed_by = 'd1c00000-0000-4000-8000-000000000001' where j.id = p_job
$$;

-- A location of its own. The receptionist, the cashier and the manager work at the main location only.
\set a_far '''d1b00000-0000-4000-8000-000000000091'''
insert into public.branches (id, tenant_id, name, trade_name, type_label, address_line1, city, state_code, country_code, pin_code, phone, branch_code)
values (:a_far, :tenant_a, 'East Office', 'Demo Healthcare', 'Office', '6 Sample Street', 'Kochi', 'IN-KL', 'IN', '682002', '+914840000009', '091');
insert into public.branch_workspaces (tenant_id, branch_id, workspace_id) values (:tenant_a, :a_far, 'd1a00000-0000-4000-8000-000000000002');
create temp table o as select 'far' as what, pg_temp.entry(:a_far, '9811100111') as id
union all select 'far_done', pg_temp.entry(:a_far, '9811100112') union all select 'near', pg_temp.entry(:a_branch_parent, '9811100113')
union all select 'far2', pg_temp.entry(:a_far, '9811100114');
create function pg_temp.id_of(p text) returns uuid language sql as $$ select id from o where what = p $$;
grant select on o to authenticated;
select pg_temp.finish(pg_temp.id_of('far_done'));
select pg_temp.login_as(:a_owner);
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', pg_temp.id_of('far'), 'invoice_number', 'KL/91', 'amount', '64097.31', 'request_key', gen_random_uuid()));
insert into public.incentive_job_shares (tenant_id, job_id, staff_id, share_percent)
select :tenant_a, pg_temp.id_of('far'), :a_field1, 100;

create function pg_temp.sees(p_user uuid, p text) returns boolean language sql as $$
  select (pg_temp.read_as(p_user, format('select to_jsonb(count(*)) from public.jobs where id = %L', pg_temp.id_of(p))))::int = 1 $$;
create function pg_temp.edit(p_user uuid, p text) returns text language sql as $$
  select pg_temp.act('jobs_action', p_user, 'update_job_request', jsonb_build_object('job_id', pg_temp.id_of(p), 'patch', jsonb_build_object('needs_text', 'Three boxes'))) $$;
-- Every list of locations a person has, by what it is for.
create function pg_temp.lists(p_user uuid) returns jsonb language plpgsql as $$
declare v jsonb := '{}'; v_name text; v_ids uuid[];
begin
  perform pg_temp.login_as(p_user);
  foreach v_name in array array['money_branch_ids()', 'money_level2_branch_ids()', 'money_close_branch_ids()', 'money_dispatch_branch_ids()', 'earnings_branch_ids()',
    'leads_manage_branch_ids()', 'field_manager_branch_ids()', 'dashboard_branch_ids()', 'visible_branch_ids()', 'visible_branch_ids_for(''money'')',
    'visible_branch_ids_for(''leads'')', 'visible_branch_ids_for(''earnings'')', 'visible_branch_ids_for(''messages'')', 'visible_branch_ids_for(''insights'')',
    'branch_ids_with(''jobs.manage_complaints'')', 'branch_ids_with(''jobs.restore_recycle_bin'')', 'branch_ids_with(''jobs.edit_completed'')', 'home_branch_ids_for(''jobs'')'] loop
    execute 'select array(select x from unnest(app.' || v_name || ') x order by x)' into v_ids;
    v := v || jsonb_build_object(v_name, to_jsonb(v_ids));
  end loop;
  return v;
end;
$$;
create temp table before as select 'manager' as who, pg_temp.lists(:a_manager) as l union all select 'cashier', pg_temp.lists(:a_cashier)
union all select 'reception', pg_temp.lists(:a_reception);

-- ---------------------------------------------------------------- the switch off: nobody sees more than their own locations
select is(pg_temp.sees(:a_reception, 'near'), true, 'the front desk sees the orders of its own location');
select is(pg_temp.sees(:a_reception, 'far'), false, 'and not those of another');
select is(pg_temp.edit(:a_reception, 'far'), 'not_found', 'nor changes one');
select is(pg_temp.read_as(:a_reception, 'select public.my_access()') -> 'job_branch_ids', to_jsonb(array[:a_branch_parent]::uuid[]), 'the screens offer the own location');

-- ---------------------------------------------------------------- who may turn it on
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select sp.tenant_id, sp.role_id, 'access.manage_settings', 'full' from public.staff_profiles sp where sp.id = :a_manager on conflict do nothing;
select isnt(pg_temp.write_as(:a_reception, 'update public.tenant_settings set is_front_desk_hub_tenant_wide = true'), '1', 'the front desk cannot turn the switch on');
select is((select is_front_desk_hub_tenant_wide from public.tenant_settings where tenant_id = :tenant_a), false, 'so it is still off');
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_a;

-- ---------------------------------------------------------------- on: the orders of every location
select is(pg_temp.sees(:a_reception, 'far'), true, 'with the switch on the front desk sees the orders of the other location');
select is(pg_temp.sees(:a_cashier, 'far'), true, 'and so does a cashier who may view the queue');
select is(pg_temp.sees(:a_field2, 'far'), false, 'a driver, who may not view the queue, does not');
select is(pg_temp.edit(:a_reception, 'far'), 'ok', 'they change what the customer needs');
select isnt(pg_temp.read_as(:a_reception, format('select public.job_sheet(%L)', pg_temp.id_of('far'))), null, 'the order page opens');
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.branches where id = %L', :a_far)), '1'::jsonb, 'with the name of its location');
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*) > 0) from public.branch_workspaces where branch_id = %L', :a_far)), 'true'::jsonb, 'and what that location offers');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, 'select public.my_access()') -> 'job_branch_ids'), 3, 'the screens offer all three locations for orders');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, 'select public.my_access()') -> 'branch_ids'), 1, 'and the own location for everything else');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, 'select public.today_board(null)') -> 'stages' -> 'branches'), 3, 'the home page counts them all');
select isnt(pg_temp.read_as(:a_reception, format('select public.today_board(%L)', :a_far)) -> 'stages', null, 'and opens for the other one alone');
select is(pg_temp.act('jobs_action', :a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object('branch_id', :a_far,
  'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'mobile', '9811100119', 'customer_name', 'Binu Example', 'order_source', 'phone',
  'needs_text', 'One box', 'new_address', jsonb_build_object('address_text', '9 Sample Road', 'pin_code', '682020')))), 'ok', 'they take an order for the other location');
select is(pg_temp.act('jobs_action', :a_reception, 'cancel_job', jsonb_build_object('job_id', pg_temp.id_of('far2'), 'reason', 'not_reachable')), 'ok', 'and cancel one, as at their own location');

-- ---------------------------------------------------------------- what stays with the own locations
select is(pg_temp.lists(:a_manager), (select l from before where who = 'manager'), 'every money, pay, lead, complaint and report list of the manager is as it was');
select is(pg_temp.lists(:a_cashier), (select l from before where who = 'cashier'), 'and of the cashier');
select is(pg_temp.lists(:a_reception), (select l from before where who = 'reception'), 'and of the front desk');
select is(pg_temp.read_as(:a_cashier, format('select to_jsonb(count(*)) from public.invoice_rows where job_id = %L', pg_temp.id_of('far'))), '0'::jsonb, 'the cashier reads no bill of the other location');
select is(pg_temp.read_as(:a_owner, format('select to_jsonb(count(*)) from public.invoice_rows where job_id = %L', pg_temp.id_of('far'))), '1'::jsonb, 'which is there');
create function pg_temp.pay_as(p_user uuid, p text) returns text language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform pg_temp.money('add_invoice_row', jsonb_build_object('job_id', pg_temp.id_of(p), 'invoice_number', 'X-1', 'amount', '10', 'request_key', gen_random_uuid()));
  return 'ok';
exception when others then
  return 'refused';
end;
$$;
select is(pg_temp.pay_as(:a_cashier, 'near'), 'ok', 'the cashier adds a bill at the own location');
select is(pg_temp.pay_as(:a_cashier, 'far'), 'refused', 'and not at the other');
select is((select count(*)::int from public.invoice_rows where job_id = pg_temp.id_of('far')), 1, 'nothing was added');
select ok(position('64097' in coalesce(pg_temp.read_as(:a_cashier, format('select public.job_sheet(%L)', pg_temp.id_of('far')))::text, '')) = 0, 'the order page gives them no amount');
select ok(position('64097' in coalesce(pg_temp.read_as(:a_cashier, format('select public.money_job_panel(%L)', pg_temp.id_of('far')))::text, '')) = 0, 'nor does its money part');
select ok(position('64097' in coalesce(pg_temp.read_as(:a_cashier, format('select public.job_extras(%L, true)', pg_temp.id_of('far')))::text, '')) = 0, 'nor the rest of the page');
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.incentive_job_shares where job_id = %L', pg_temp.id_of('far'))), '0'::jsonb, 'they read no pay shares of the other location');

-- The same through the functions behind the order page, and in the lists that follow the queue.
update public.workspaces set team_split = 'set_percentages', is_lead_worker_used = false where id = 'd1a00000-0000-4000-8000-000000000002';
select is(pg_temp.read_as(:a_reception, format('select public.earnings_job(%L)', pg_temp.id_of('far'))) -> 'shares', 'null'::jsonb, 'nor through the page of the order');
select isnt(pg_temp.read_as(:a_reception, format('select public.earnings_job(%L)', pg_temp.id_of('near'))) -> 'shares', 'null'::jsonb, 'at the own location they do');
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, true, 7597.31, current_date, gen_random_uuid(), :a_owner from public.jobs j where j.id in (pg_temp.id_of('far'), pg_temp.id_of('near'));
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(array_agg(job_id)) from public.urgent_surcharges where job_id in (%L, %L)', pg_temp.id_of('far'), pg_temp.id_of('near'))), to_jsonb(array[pg_temp.id_of('near')]), 'they read the urgent charge of the own location alone');
select ok(position('7597' in coalesce((pg_temp.read_as(:a_reception, format('select public.offers_job_panel(%L)', pg_temp.id_of('far'))) - 'job_id')::text, '')) = 0, 'the order page of the other does not tell it');
select is((pg_temp.read_as(:a_reception, format('select public.offers_job_panel(%L)', pg_temp.id_of('near'))) ->> 'surcharge')::numeric, 7597.31::numeric, 'and that of the own location does');
insert into public.offline_changes (tenant_id, branch_id, job_id, client_change_id, change_kind, payload, outcome, created_by, changed_offline_at)
select :tenant_a, :a_far, pg_temp.id_of('far'), gen_random_uuid(), 'payment', '{"amount": "64097.31"}', 'applied', :a_owner, now();
select is(pg_temp.read_as(:a_reception, 'select to_jsonb(count(*)) from public.offline_changes where branch_id = ''d1b00000-0000-4000-8000-000000000091'''), '0'::jsonb, 'nor a payment that came in from a phone without signal');
insert into public.rating_links (tenant_id, branch_id, job_id, token_hash, expires_at, created_by)
select :tenant_a, j.branch_id, j.id, extensions.digest('hub-rating', 'sha256'), now() + interval '1 day', :a_owner from public.jobs j where j.id = pg_temp.id_of('far_done');
insert into public.ratings (tenant_id, branch_id, job_id, rating_link_id, workspace_type, service_stars, comment)
select :tenant_a, j.branch_id, j.id, (select l.id from public.rating_links l where l.job_id = j.id), 'service', 1, 'Came late' from public.jobs j where j.id in (pg_temp.id_of('far_done'));
select is(pg_temp.read_as(:a_manager, 'select to_jsonb(count(*)) from public.ratings where branch_id = ''d1b00000-0000-4000-8000-000000000091'''), '0'::jsonb, 'a manager reads no rating of the other location');
select is(pg_temp.read_as(:a_manager, format('select public.messaging_job_panel(%L)', pg_temp.id_of('far_done'))) -> 'rating', 'null'::jsonb, 'nor on the page of the order');
insert into public.follow_up_items (tenant_id, branch_id, kind, due_at, dedupe_key, customer_id, assigned_staff_id, created_by)
select :tenant_a, :a_far, 'win_back', now(), 'hub-test', j.customer_id, :a_field1, :a_owner from public.jobs j where j.id = pg_temp.id_of('far');
select is(pg_temp.read_as(:a_reception, 'select to_jsonb(count(*)) from public.follow_up_items where branch_id = ''d1b00000-0000-4000-8000-000000000091'''), '0'::jsonb, 'follow-up calls stay with the location too');
create function pg_temp.may_work_item(p_user uuid) returns boolean language plpgsql as $$
begin perform pg_temp.login_as(p_user); return (select app.leads_can_work_item(f) from public.follow_up_items f where f.branch_id = 'd1b00000-0000-4000-8000-000000000091'); end; $$;
select is(pg_temp.may_work_item(:a_reception), false, 'and are not closed from here');
update public.follow_up_items set assigned_staff_id = null where branch_id = :a_far;
select is(pg_temp.may_work_item(:a_field2), false, 'a call nobody has is not everybody''s: the answer is no, never empty');

-- An order they took themselves for the other location is that location's: its bill stays closed.
create temp table own_far as select j.id from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile like '%9811100119';
grant select on own_far to authenticated;
insert into o select 'own_far', id from own_far;
select is((select count(*)::int from own_far), 1, 'the order they took for the other location');
select is(pg_temp.sees(:a_reception, 'own_far'), true, 'stays in view');
select is(pg_temp.act('money_action', :a_reception, 'set_payment_choice', jsonb_build_object('job_id', (select id from own_far), 'is_advance', true)), 'ok', 'how it is paid is said while taking it');
select is(pg_temp.act('money_action', :a_reception, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.id_of('far'), 'is_advance', true)), 'not_allowed', 'and not for an order somebody else took');
select pg_temp.login_as(:a_owner);
select public.jobs_action(pg_temp.session_of(:a_owner), '198.51.100.46'::inet, 'confirm_pending_lead', jsonb_build_object('job_id', j.id)) from public.jobs j join own_far f on f.id = j.id where j.is_pending_lead;
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from own_far), 'invoice_number', 'KL/92', 'amount', '777', 'request_key', gen_random_uuid()));
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.invoice_rows where job_id = %L', (select id from own_far))), '0'::jsonb, 'its bill does not');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', (select id from own_far))), null, 'nor the payment part of its page');
update public.role_permissions set scope = 'own' where permission_key = 'money.record_payment' and role_id = (select role_id from public.staff_profiles where id = :a_reception);
insert into public.incentive_job_shares (tenant_id, job_id, staff_id, share_percent) select :tenant_a, id, :a_field1, 100 from own_far;
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.incentive_job_shares where job_id = %L', (select id from own_far))), '0'::jsonb, 'nor how its team shares');
select is(pg_temp.pay_as(:a_reception, 'own_far'), 'refused', 'and the smaller right to record payments, for own work, does not add to it');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, (select id from own_far), :a_reception, 'assigned', :a_owner);
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.invoice_rows where job_id = %L', (select id from own_far))), '1'::jsonb, 'someone the other location sends out on it does see it');

-- Closing the location to them, switching it off or turning the front desk off again opens nothing.
update public.job_assignments set removed_at = now(), removed_by = :a_owner where job_id = (select id from own_far) and staff_id = :a_reception;
create function pg_temp.own_far_money() returns text language sql as $$
  select concat_ws(' ', pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', format('select to_jsonb(count(*)) from public.invoice_rows where job_id = %L', (select id from own_far)))::text,
    pg_temp.pay_as('d1c00000-0000-4000-8000-000000000003', 'own_far'),
    case when pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', format('select public.money_job_panel(%L)', (select id from own_far))) is null then 'closed' else 'open' end) $$;
select is(pg_temp.own_far_money(), '0 refused closed', 'the bill of an order taken for another location is closed');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_reception, :a_far, 'jobs');
select is(pg_temp.own_far_money(), '0 refused closed', 'also when that location is closed to them');
delete from public.staff_module_exclusions where staff_id = :a_reception and branch_id = :a_far;
update public.branches set is_active = false where id = :a_far;
select is(pg_temp.own_far_money(), '0 refused closed', 'when it is switched off');
update public.branches set is_active = true where id = :a_far;
update public.tenant_settings set is_front_desk_hub_tenant_wide = false where tenant_id = :tenant_a;
select is(pg_temp.own_far_money(), '0 refused closed', 'and when the single front desk is turned off again');
insert into public.staff_branches (tenant_id, staff_id, branch_id, is_active) values (:tenant_a, :a_reception, :a_far, false);
select is(split_part(pg_temp.own_far_money(), ' ', 1), '1', 'someone who worked there once keeps the orders they took, as before');
delete from public.staff_branches where staff_id = :a_reception and branch_id = :a_far;
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_a;

-- Goodwill points and the urgent charge, on the page and in the table.
insert into public.compensations (tenant_id, branch_id, job_id, customer_id, kind, points, late_minutes, status)
select j.tenant_id, j.branch_id, j.id, j.customer_id, 'points', 97776, 30, 'suggested' from public.jobs j where j.id in (pg_temp.id_of('far'), pg_temp.id_of('near'));
select is(pg_temp.read_as(:a_manager, format('select public.offers_job_panel(%L)', pg_temp.id_of('far'))) -> 'compensation', 'null'::jsonb, 'goodwill points of the other location are not on the page');
select is(pg_temp.read_as(:a_manager, format('select public.offers_job_panel(%L)', pg_temp.id_of('near'))) #> '{compensation,points}', '97776.00'::jsonb, 'those of the own location are');
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, true, 7597.31, current_date, gen_random_uuid(), :a_owner from public.jobs j where j.id = (select id from own_far);
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.urgent_surcharges where job_id = %L', (select id from own_far))), '0'::jsonb, 'nor the urgent charge of an order they took for it');

insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, address_id, first_on, ends_on, repeat_unit, needs_text, expected_amount, signed_by_staff_id, created_by)
select :tenant_a, :a_far, j.workspace_id, j.customer_id, j.address_id, current_date + 1, current_date + 90, 'day', 'Two boxes', 64097.31, :a_owner, :a_owner from public.jobs j where j.id = pg_temp.id_of('far');
select is(pg_temp.read_as(:a_reception, 'select to_jsonb(count(*)) from public.recurring_plans where branch_id = ''d1b00000-0000-4000-8000-000000000091'''), '0'::jsonb, 'nor do they read what a repeat plan there is worth');

update public.tenant_settings set cancellation_control = 'needs_approval' where tenant_id = :tenant_a;
select is(pg_temp.act('jobs_action', :a_manager, 'cancel_job', jsonb_build_object('job_id', pg_temp.id_of('far'), 'reason', 'not_reachable')), 'ok', 'a manager asks to cancel an order of the other location');
select is((select cancelled_at from public.jobs where id = pg_temp.id_of('far')), null, 'it waits, because approving stays with the own location');
select is(pg_temp.act('jobs_action', :a_manager, 'decide_cancellation', jsonb_build_object('job_id', pg_temp.id_of('far'), 'approve', true)), 'not_allowed', 'they cannot approve it there');
select is(pg_temp.act('jobs_action', :a_manager, 'cancel_job', jsonb_build_object('job_id', pg_temp.id_of('near'), 'reason', 'not_reachable')), 'ok', 'at the own location');
select isnt((select cancelled_at from public.jobs where id = pg_temp.id_of('near')), null, 'it is cancelled at once, as before');
select is(pg_temp.edit(:a_manager, 'far_done'), 'edit_closed', 'a manager does not correct a finished order of the other location');
select is(pg_temp.act('jobs_action', :a_owner, 'decide_cancellation', jsonb_build_object('job_id', pg_temp.id_of('far'), 'approve', false)), 'ok', 'the Super Admin decides everywhere');
create function pg_temp.complaint_right(p_user uuid, p_branch uuid) returns boolean language plpgsql as $$
begin perform pg_temp.login_as(p_user); return app.complaints_can_manage(p_branch); end; $$;
select is(pg_temp.complaint_right(:a_reception, :a_branch_parent), true, 'complaints of the own location stay theirs');
select is(pg_temp.complaint_right(:a_reception, :a_far), false, 'those of the other do not become theirs');
-- Messages the system sends on its own carry amounts whoever is signed in.
select is((select app.can_see_job_part(:a_far, pg_temp.id_of('far'), 'jobs') from (select pg_temp.login_as(:a_reception)) x), true, 'the parts of an order that are not money stay open');

-- ---------------------------------------------------------------- a location closed to a person stays closed
create function pg_temp.limits(p_user uuid, p_who uuid, p_list jsonb) returns text language sql as $$
  select pg_temp.act('admin_action', p_user, 'save_module_exclusions', jsonb_build_object('staff_id', p_who, 'exclusions', p_list)) $$;
select is(pg_temp.limits(:a_owner, :a_reception, jsonb_build_array(jsonb_build_object('branch_id', :a_far, 'area', 'jobs'))), 'ok', 'the Super Admin closes the orders of that location to the front desk person');
select is(pg_temp.sees(:a_reception, 'far'), false, 'who sees them no more');
select is(pg_temp.edit(:a_reception, 'far'), 'not_found', 'and cannot change them');
select is(pg_temp.sees(:a_reception, 'near'), true, 'the own location is not touched');
select is(pg_temp.sees(:a_cashier, 'far'), true, 'and a colleague still sees them');
select is(pg_temp.limits(:a_owner, :a_reception, jsonb_build_array(jsonb_build_object('branch_id', :a_far, 'area', 'money'))), 'exclusion_invalid', 'only Orders can be closed at a location that is not theirs');
select is(pg_temp.limits(:a_owner, :a_reception, jsonb_build_array(jsonb_build_object('branch_id', :b_branch, 'area', 'jobs'))), 'exclusion_invalid', 'and never at a location of another company');

-- ---------------------------------------------------------------- another company, and off again
select is(pg_temp.sees(:b_owner, 'far'), false, 'another company sees nothing of it');
select is(pg_temp.read_as(:b_owner, 'select public.my_access()') -> 'job_branch_ids', to_jsonb(array[:b_branch]::uuid[]), 'and its own switch is untouched');
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_b;
select is(pg_temp.read_as(:b_owner, 'select public.my_access()') -> 'job_branch_ids', to_jsonb(array[:b_branch]::uuid[]), 'the switch of that company reaches its own locations only');
update public.tenant_settings set is_front_desk_hub_tenant_wide = false where tenant_id = :tenant_a;
select is(pg_temp.sees(:a_cashier, 'far'), false, 'off again, everybody is back at their own location');
select is(pg_temp.limits(:a_owner, :a_reception, '[]'), 'ok', 'a save of that person''s limits while it is off');
select is((select is_active from public.staff_module_exclusions where staff_id = :a_reception and branch_id = :a_far and area = 'jobs'), true, 'does not lift a limit the screen did not show');
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_a;
update public.branches set is_active = false where id = :a_far;
select is(pg_temp.sees(:a_cashier, 'far'), false, 'a location that is switched off is not opened by the switch');



select * from finish();
rollback;
