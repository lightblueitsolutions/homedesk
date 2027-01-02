-- First entry follow-up (Ibrahim, 23 Nov 2026; DL-320 to DL-327, cards TC-P1M7-01 to 05):
--   people under one mobile number, the location fixed at first entry, the company's cancel
--   categories, and each person's light or dark left menu.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set cust_anita '''d1d00000-0000-4000-8000-000000000001'''
\set addr_anita '''d1d10000-0000-4000-8000-000000000001'''
\set addr_rahul '''d1d10000-0000-4000-8000-000000000002'''
\set link '''https://maps.google.com/?q=9.981000,76.282000'''

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  begin
    perform public.jobs_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  return 'ok';
end;
$$;

-- The door's answer (the data part), for actions that return something.
create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  return public.jobs_action(v_session, '198.51.100.77'::inet, p_action, p_args) -> 'data';
end;
$$;

create function pg_temp.direct_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A first entry in Pharmacy delivery (Pending leads on) or the lab, with extra fields.
create function pg_temp.entry(p_ws uuid, p_mobile text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('entry',
    jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
                       'mobile', p_mobile, 'customer_name', 'Holder Person', 'order_source', 'phone',
                       'needs_text', 'First entry test', 'duplicate_reason', 'test',
                       'new_address', jsonb_build_object('address_text', '1 Entry Road', 'pin_code', '682020'))
    || p_extra)
$$;
create function pg_temp.last_job(p_mobile text) returns public.jobs
language sql as $$
  select j.* from public.jobs j join public.customers c on c.id = j.customer_id
  where c.mobile = app.normalise_phone(p_mobile, '+91') order by j.created_at desc, j.job_number desc limit 1
$$;
create function pg_temp.category(p_tenant uuid, p_name text) returns uuid
language sql as $$ select id from public.job_cancel_categories where tenant_id = p_tenant and name = p_name $$;

-- ======================================================================== people under one number
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  '{"location_kind": "typed"}')), 'ok', 'a new number: the name typed is the number holder');
select is((pg_temp.last_job('9822200001')).person_id, null, 'so the job names nobody else');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  '{"location_kind": "typed", "person_name": "Mother of Holder", "person_relation": "Mother"}')), 'ok',
  'the same number, ordering for someone else');
select is((select p.name || ',' || p.relation from public.customer_people p where p.id = (pg_temp.last_job('9822200001')).person_id),
  'Mother of Holder,Mother', 'that person is listed under the number and the job is for them');
select is((select count(*)::int from public.customers where mobile = '+919822200001'), 1, 'still one customer per number (Build Brief 3.6)');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  '{"location_kind": "typed", "person_name": "  mother of holder "}')), 'ok', 'the same name typed again');
select is((select count(*)::int from public.customer_people p join public.customers c on c.id = p.customer_id where c.mobile = '+919822200001'),
  1, 'is the same person, not a second one');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  '{"location_kind": "typed", "person_name": "Holder Person"}')), 'ok', 'the holder''s own name');
select is((pg_temp.last_job('9822200001')).person_id, null, 'is the number holder');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100002',
  jsonb_build_object('location_kind', 'typed', 'person_id',
    (select p.id from public.customer_people p join public.customers c on c.id = p.customer_id where c.mobile = '+919822200001')))),
  'person_invalid', 'a person from another number cannot be used');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  jsonb_build_object('location_kind', 'typed', 'person_id',
    (select id from public.customer_people where name = 'Fixture Person B')))),
  'person_invalid', 'nor a person of another company');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200001',
  jsonb_build_object('location_kind', 'typed', 'person_id',
    (select p.id from public.customer_people p join public.customers c on c.id = p.customer_id where c.mobile = '+919822200001')))),
  'ok', 'choosing a listed person');
select is(pg_temp.direct_as(:a_reception, format('update public.jobs set person_id = %L where id = %L',
  (select p.id from public.customer_people p join public.customers c on c.id = p.customer_id where c.mobile = '+919822200001'),
  (pg_temp.last_job('9811100002')).id)), '42501', 'staff have no direct write right on jobs');
select throws_ok(format('update public.jobs set person_id = %L where id = %L',
  (select p.id from public.customer_people p join public.customers c on c.id = p.customer_id where c.mobile = '+919822200001'),
  (select id from public.jobs where tenant_id = :tenant_a order by created_at limit 1)), '23514', null,
  'even trusted code cannot point a job at another customer''s person');
select is(pg_temp.value_as(:a_reception, $q$select string_agg(name, ',' order by name) from public.customer_people$q$),
  'Fixture Person A,Mother of Holder', 'the front desk sees the people of customers they see');
select is(pg_temp.value_as(:b_owner, $q$select string_agg(name, ',' order by name) from public.customer_people$q$),
  'Fixture Person B', 'another company sees none of them');
select is(pg_temp.direct_as(:a_reception, $q$insert into public.customer_people (tenant_id, customer_id, name)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001', 'Direct')$q$), '42501',
  'people are added only through the first entry');
select is(pg_temp.value_as(:a_reception, format($q$select j ->> 'customer_name' from jsonb_array_elements(public.workspace_board(%L) -> 'jobs') j
  where j ->> 'id' = %L$q$, :ws_ls, (select j.id from public.jobs j where j.person_id is not null order by j.created_at limit 1))),
  'Mother of Holder', 'the board shows the person''s name');
select is(pg_temp.value_as(:a_reception, format($q$select j ->> 'customer_mobile' from jsonb_array_elements(public.workspace_board(%L) -> 'jobs') j
  where j ->> 'id' = %L$q$, :ws_ls, (select j.id from public.jobs j where j.person_id is not null order by j.created_at limit 1))),
  '+919822200001', 'and the number to dial');

-- ======================================================================== location at first entry
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200011',
  jsonb_build_object('location_kind', 'map_link', 'location_link', :link))), 'ok', 'a Google Maps link at first entry');
select is((select location_kind || ',' || location_link from pg_temp.last_job('9822200011')), 'map_link,' || :link,
  'is kept on the job');
select is((select a.map_link from public.customer_addresses a where a.id = (pg_temp.last_job('9822200011')).address_id), :link,
  'the new address keeps the link for next time');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200012',
  '{"location_kind": "map_link", "location_link": "https://example.com/maps?q=1,2"}')), 'location_link_invalid',
  'a link that is not Google Maps is refused');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200012',
  '{"location_kind": "map_link"}')), 'location_link_invalid', 'Google Maps chosen with no link is refused');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200012',
  '{"location_kind": "none"}')), 'location_required', 'a home visit must say how the location came');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200012',
  '{"location_kind": "somewhere"}')), 'location_required', 'an unknown kind is refused');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200012',
  '{"location_kind": "whatsapp"}')), 'ok', 'location to come on WhatsApp');
select is((select location_kind || ',' || coalesce(location_link, '-') from pg_temp.last_job('9822200012')), 'whatsapp,-',
  'is recorded with no link');
select is(pg_temp.door(:a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_ls), 'mobile', '9811100002', 'address_id', :addr_rahul,
  'order_source', 'phone', 'needs_text', 'Link on old address', 'duplicate_reason', 'test',
  'location_kind', 'map_link', 'location_link', :link))), 'ok', 'a saved address with no link gets one at first entry');
select is((select map_link from public.customer_addresses where id = :addr_rahul), :link, 'the address keeps it for next time');
select is(pg_temp.door(:a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_ls), 'mobile', '9811100001', 'address_id', :addr_anita,
  'order_source', 'phone', 'needs_text', 'Saved link', 'duplicate_reason', 'test', 'location_kind', 'map_link'))), 'ok',
  'a saved address with a link');
select is((select location_link from public.jobs where needs_text = 'Saved link'), 'https://maps.google.com/?q=9.966210,76.299310',
  'gives the job that link');

-- Fixed once the first entry is finished.
select throws_ok(format($q$update public.jobs set location_kind = 'map_link', location_link = %L where id = %L$q$,
  :link, (pg_temp.last_job('9822200012')).id), '23514', 'The location can only be given during the first entry.',
  'a saved (not pending) job''s location cannot be added afterwards, even by trusted code');
select throws_ok(format($q$update public.jobs set location_link = %L where id = %L$q$,
  'https://maps.google.com/?q=1.000000,2.000000', (pg_temp.last_job('9822200011')).id), '23514', null,
  'nor changed');
select is(pg_temp.door(:a_manager, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200012')).id,
  'kind', 'map_link', 'link', :link)), 'location_locked', 'the lead-location action refuses a job that is not a pending lead');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (pg_temp.last_job('9822200012')).id,
  'patch', jsonb_build_object('requested_window', 'Evening'))), 'ok', 'other details of the request can still change');
select is((pg_temp.last_job('9822200012')).location_kind, 'whatsapp', 'the location stays as given at first entry');

-- A pending lead's location can still be given until it is accepted.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9822200021', '{"location_kind": "whatsapp"}')),
  'ok', 'a pending lead in Pharmacy delivery, location to come on WhatsApp');
select ok((pg_temp.last_job('9822200021')).is_pending_lead, 'it waits as a pending lead');
select is(pg_temp.door(:a_field1, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200021')).id,
  'kind', 'map_link', 'link', :link)), 'not_found', 'someone who cannot see the lead cannot set it');
select is(pg_temp.door(:a_reception, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200021')).id,
  'kind', 'map_link', 'link', 'not a link')), 'location_link_invalid', 'a bad link is refused');
select is(pg_temp.door(:a_reception, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200021')).id,
  'kind', 'map_link', 'link', :link)), 'ok', 'during the call, the link is added');
select is((select location_kind || ',' || location_link from pg_temp.last_job('9822200021')), 'map_link,' || :link, 'it is on the job');
select is(pg_temp.door(:a_reception, 'confirm_pending_lead', jsonb_build_object('job_id', (pg_temp.last_job('9822200021')).id)),
  'ok', 'the lead is accepted');
select is(pg_temp.door(:a_reception, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200021')).id,
  'kind', 'whatsapp')), 'location_locked', 'after acceptance the location is fixed');
select is(pg_temp.door(:a_reception, 'create_quick_entry', jsonb_build_object('button_id',
  (select id from public.quick_entry_buttons where tenant_id = :tenant_a and workspace_id = :ws_pd limit 1),
  'branch_id', :a_branch_parent, 'mobile', '9822200022', 'customer_name', 'Quick One')),
  (select case when exists (select 1 from public.quick_entry_buttons where tenant_id = :tenant_a and workspace_id = :ws_pd)
          then 'ok' else '22023' end), 'Quick Entry still works without a location');

select ok(pg_get_functiondef('public.field_job(uuid)'::regprocedure) ~ 'v_job.location_link',
  'the field app reads the job''s own link from first entry, not the address''s later link');

-- Anonymise clears the people and the jobs' links.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200031',
  jsonb_build_object('location_kind', 'map_link', 'location_link', :link, 'person_name', 'Child Person'))), 'ok',
  'a job with a link, for a person under the number');
select pg_temp.end_open_work((select id from public.customers where mobile = '+919822200031'));
do $$ begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform public.anonymise_customer((select id from public.customers where mobile = '+919822200031'), 'Asked to be forgotten', 'REMOVE');
end $$;
select is((select count(*)::int from public.jobs j join public.customers c on c.id = j.customer_id
           where c.name like 'Removed%' and j.location_link is not null and c.status = 'anonymised'
             and j.needs_text = 'First entry test'), 0, 'anonymise clears the jobs'' location links');
select is((select string_agg(p.name, ',') from public.customer_people p where p.erased_at is not null), 'Removed',
  'and the names of the people under the number');

-- ======================================================================== cancel categories
select is((select count(*)::int from public.job_cancel_categories where tenant_id = :tenant_a and is_active), 8,
  'every company starts with eight cancel reasons');
select is((select count(*)::int from public.job_cancel_categories where tenant_id = :tenant_b), 8, 'the second company too');
select is(pg_temp.value_as(:a_reception, $q$select count(*)::text from public.job_cancel_categories$q$), '8',
  'staff read only their own company''s reasons');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9822200041', '{"location_kind": "typed"}')),
  'ok', 'a pending lead');
select is(pg_temp.door(:a_reception, 'cancel_job_category', jsonb_build_object('job_id', (pg_temp.last_job('9822200041')).id,
  'category_id', pg_temp.category(:tenant_a, 'Other'))), 'reason_text_required', '"Other" needs an explanation');
select is(pg_temp.door(:a_reception, 'cancel_job_category', jsonb_build_object('job_id', (pg_temp.last_job('9822200041')).id,
  'category_id', pg_temp.category(:tenant_b, 'Price too high'))), 'reason_required', 'another company''s reason is refused');
select is(pg_temp.door(:a_reception, 'cancel_job_category', jsonb_build_object('job_id', (pg_temp.last_job('9822200041')).id,
  'category_id', pg_temp.category(:tenant_a, 'Price too high'), 'reason_text', 'Wants a discount')), 'ok',
  'cancelled from the lead card with a reason and explanation');
select is((select cancel_reason || ',' || (select name from public.job_cancel_categories c where c.id = j.cancel_category_id)
                  || ',' || cancel_reason_text from pg_temp.last_job('9822200041') j),
  'category,Price too high,Wants a discount', 'the job keeps the category and the explanation');
select is((select h.reason_text from public.job_stage_history h where h.job_id = (pg_temp.last_job('9822200041')).id
           and h.event = 'cancelled'), 'Price too high: Wants a discount', 'and the history says it in words');
select is(pg_temp.door(:a_reception, 'save_cancel_category', '{"category": {"name": "Wrong number"}}'), 'not_allowed',
  'only the Owner changes the list');
select is(pg_temp.door(:a_owner, 'save_cancel_category', '{"category": {"name": "Wrong number", "is_text_required": true}}'),
  'ok', 'the Owner adds a reason');
select is(pg_temp.door(:a_owner, 'save_cancel_category', '{"category": {"name": " wrong NUMBER "}}'), 'category_name_taken',
  'no two reasons with the same name');
select is(pg_temp.door(:a_owner, 'save_cancel_category', jsonb_build_object('category', jsonb_build_object(
  'id', pg_temp.category(:tenant_a, 'Price too high'), 'name', 'Price too high', 'is_active', false))), 'ok',
  'a reason in use is switched off, never deleted');
select is(pg_temp.door(:a_owner, 'save_cancel_category', jsonb_build_object('category', jsonb_build_object(
  'id', pg_temp.category(:tenant_b, 'Duplicate entry'), 'name', 'Hacked'))), 'not_found',
  'another company''s reason cannot be changed');
select is((select name from public.job_cancel_categories where id = pg_temp.category(:tenant_b, 'Duplicate entry')),
  'Duplicate entry', 'it stays as it was');
select is(pg_temp.direct_as(:a_owner, $q$update public.job_cancel_categories set name = 'Direct' where tenant_id = 'd1000000-0000-4000-8000-000000000000'$q$),
  '42501', 'the list is changed only through the server');
update public.job_cancel_categories set is_active = false where tenant_id = :tenant_a and name <> 'Other';
select is(pg_temp.door(:a_owner, 'save_cancel_category', jsonb_build_object('category', jsonb_build_object(
  'id', pg_temp.category(:tenant_a, 'Other'), 'name', 'Other', 'is_active', false))), 'category_last_active',
  'at least one reason stays on');
update public.job_cancel_categories set is_active = true where tenant_id = :tenant_a;

-- With approval needed, the category waits with the request; a rejection clears it.
update public.tenant_settings set cancellation_control = 'needs_approval' where tenant_id = :tenant_a;
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200051', '{"location_kind": "typed"}')), 'ok',
  'a job in the lab');
select is(pg_temp.door_data(:a_reception, 'cancel_job_category', jsonb_build_object('job_id', (pg_temp.last_job('9822200051')).id,
  'category_id', pg_temp.category(:tenant_a, 'Not reachable'))) #>> '{}', 'requested', 'the front desk asks to cancel');
select is((select (select name from public.job_cancel_categories c where c.id = j.cancel_category_id) from pg_temp.last_job('9822200051') j),
  'Not reachable', 'the request carries the category');
select is(pg_temp.door(:a_manager, 'decide_cancellation', jsonb_build_object('job_id', (pg_temp.last_job('9822200051')).id,
  'approve', false)), 'ok', 'the manager rejects it');
select is((select coalesce(cancel_category_id::text, 'none') from pg_temp.last_job('9822200051')), 'none', 'the category is cleared');
select is(pg_temp.door_data(:a_reception, 'cancel_job_category', jsonb_build_object('job_id', (pg_temp.last_job('9822200051')).id,
  'category_id', pg_temp.category(:tenant_a, 'Not reachable'))) #>> '{}', 'requested', 'asked again');
select is(pg_temp.door(:a_manager, 'decide_cancellation', jsonb_build_object('job_id', (pg_temp.last_job('9822200051')).id,
  'approve', true)), 'ok', 'approved');
select is((select cancel_reason || ',' || (select name from public.job_cancel_categories c where c.id = j.cancel_category_id)
           from pg_temp.last_job('9822200051') j), 'category,Not reachable', 'cancelled with the category');
select is(pg_temp.door(:a_reception, 'cancel_job', jsonb_build_object('job_id',
  (select id from public.jobs where tenant_id = :tenant_a and cancelled_at is null and is_pending_lead limit 1),
  'reason', 'customer_cancelled')), 'ok', 'the fixed reasons still work (older screens, automatic cancels)');
select throws_ok($q$update public.jobs set cancel_reason = 'category' where cancelled_at is not null and cancel_category_id is null$q$,
  '23514', null, 'a category cancel always names its category');

-- ======================================================================== left menu colour
-- Everyone starts on the light menu (DL-2007); a person may pick dark for themselves.
select is((select count(*)::int from public.staff_profiles where rail_tone = 'dark'), 0, 'everyone starts on the light menu');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_rail_tone('dark')$q$), 'ok', 'a person picks the dark menu');
select is((select rail_tone from public.staff_profiles where id = :a_reception), 'dark', 'it is saved for them');
select is((select count(*)::int from public.staff_profiles where rail_tone = 'dark'), 1, 'and for nobody else');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_rail_tone('purple')$q$), '22023', 'only dark or light');
select is(pg_temp.direct_as(:a_reception, $q$update public.staff_profiles set rail_tone = 'dark' where id = 'd1c00000-0000-4000-8000-000000000001'$q$),
  'ok', 'a direct update of someone else''s profile');
select is((select rail_tone from public.staff_profiles where id = :a_owner), 'light', 'changes nothing');
select ok(not has_function_privilege('anon', 'public.set_my_rail_tone(text)', 'execute'), 'signed-out visitors cannot call it');

-- ======================================================================== review fixes
-- S1: a delivery or home visit lead cannot be switched to "location not given".
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9822200041', '{"location_kind": "whatsapp"}')),
  'ok', 'a pending delivery lead');
select is(pg_temp.door(:a_reception, 'set_lead_location', jsonb_build_object('job_id', (pg_temp.last_job('9822200041')).id,
  'kind', 'none')), 'location_required', 'cannot be switched to no location, as at first entry');
select is((pg_temp.last_job('9822200041')).location_kind, 'whatsapp', 'its location stays as given');

-- S2: the field app gets the job's link even when the job has no address.
select ok(pg_get_functiondef('public.field_job(uuid)'::regprocedure) ~ '''location_link'', v_job.location_link',
  'field_job returns the link at the top level too');

-- S3: merging a customer whose job names a person under the number.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200051', '{"location_kind": "typed"}')),
  'ok', 'a customer to keep');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200052',
  '{"location_kind": "typed", "person_name": "Grandmother Merge", "person_relation": "Grandmother"}')),
  'ok', 'a second record of the same family, ordering for the grandmother');
select is(pg_temp.direct_as(:a_manager, format($q$select public.merge_customers(%L, %L, 'Same family, old number')$q$,
  (pg_temp.last_job('9822200051')).customer_id, (pg_temp.last_job('9822200052')).customer_id)), 'ok',
  'the two records are merged');
select is((select count(*)::int from public.jobs j join public.customer_people p on p.id = j.person_id
           where p.name = 'Grandmother Merge' and j.customer_id = p.customer_id
             and p.customer_id = (select id from public.customers where mobile = '+919822200051')), 1,
  'the grandmother and her job both moved to the kept customer');

-- B1: names on the job sheet come from the staff directory (PR 28, DL-170).
select is(pg_temp.door(:a_manager, 'create_first_entry', pg_temp.entry(:ws_ls, '9822200061', '{"location_kind": "typed"}')),
  'ok', 'a job entered by the branch manager');
select is(pg_temp.value_as(:a_reception, format($q$select public.job_sheet(%L) #>> '{history,0,by}'$q$,
  (pg_temp.last_job('9822200061')).id)), (select full_name from public.staff_profiles where id = :a_manager),
  'a receptionist sees who made the change, not "System"');

-- ======================================================================== rights
select ok(not has_function_privilege('authenticated', 'public.set_lead_location(uuid, text, text)', 'execute')
          and not has_function_privilege('authenticated', 'public.cancel_job_category(uuid, uuid, text)', 'execute')
          and not has_function_privilege('authenticated', 'app.jobs_save_cancel_category(jsonb)', 'execute'),
  'the new job changes go only through the server door');

select * from finish();
rollback;
