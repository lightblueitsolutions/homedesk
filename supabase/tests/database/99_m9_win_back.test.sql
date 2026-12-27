-- M9, the win-back list (docs/win-back-and-scorecards.md sections 1 to 3; DL-6300 to DL-6311): once for each
-- lapse, never somebody who said no, gone at the first new order, and who may see it.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
\ir _m9_make.psql
select no_plan();

-- The fixture's own customers stay out of the way: every one of them has an order in progress.
select pg_temp.mkjob('PD-96' || lpad((row_number() over ())::text, 4, '0'), :a_branch_parent, c.id, 0, 'new') is not null
from public.customers c where c.tenant_id = :tenant_a and c.status = 'active' \g /dev/null
delete from app.win_back_runs;

create temp table made_up as
select v.name, pg_temp.cust(v.name) as id from (values ('Sixty one'), ('Sixty'), ('Fifty nine'), ('Busy'), ('Planned'), ('No calls'), ('Never'), ('Undone'), ('Child place')) v(name);
select pg_temp.mkjob('WB-000001', :a_branch_parent, pg_temp.cid('Sixty one'), 61, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000000', :a_branch_parent, pg_temp.cid('Sixty one'), 90, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000002', :a_branch_parent, pg_temp.cid('Sixty'), 60, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000003', :a_branch_parent, pg_temp.cid('Fifty nine'), 59, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000004', :a_branch_parent, pg_temp.cid('Busy'), 80, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000005', :a_branch_parent, pg_temp.cid('Busy'), 1, 'new') \g /dev/null
select pg_temp.mkjob('WB-000006', :a_branch_parent, pg_temp.cid('Planned'), 80, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000007', :a_branch_parent, pg_temp.cid('No calls'), 80, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000008', :a_branch_parent, pg_temp.cid('Never'), 80, 'cancelled') \g /dev/null
select pg_temp.mkjob('WB-000009', :a_branch_child, pg_temp.cid('Child place'), 70, 'completed') \g /dev/null
select pg_temp.bill(pg_temp.job('WB-000001'), 400, 61), pg_temp.bill(pg_temp.job('WB-000000'), 100, 90), pg_temp.bill(pg_temp.job('WB-000009'), 900, 70) \g /dev/null

insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, needs_text, signed_by_staff_id, status, confirmed_at, next_on, created_by)
select :tenant_a, :a_branch_parent, :ws_pd, pg_temp.cid('Planned'), 'reminder', 90, 'day', :today + 5, :today + 200, 'every quarter', :a_reception, 'active', now(), :today + 5, :a_reception;
insert into public.flag_types (id, tenant_id, name, tone, stops_contact) values ('d9f00000-0000-4000-8000-000000000001', :tenant_a, 'Asked not to be called', 'danger', true),
  ('d9f00000-0000-4000-8000-000000000002', :tenant_a, 'Second floor', 'info', false);
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, pg_temp.cid('No calls'), 'd9f00000-0000-4000-8000-000000000001', :a_manager),
  (:tenant_a, pg_temp.cid('Sixty one'), 'd9f00000-0000-4000-8000-000000000002', :a_manager);

-- ---------------------------------------------------------------- 1. made once for each lapse
select is(pg_temp.made(), 3, 'the first run lists the customers whose 60 days have passed');
select is(pg_temp.made(), 0, 'a second run on the same day does nothing');
update app.win_back_runs set finished_on = finished_on - 1;
select is(pg_temp.made(), 0, 'and the list made twice still has each customer once');
select is((select count(*) from pg_temp.items('Sixty one')), 1::bigint, '61 days ago: once');
select is((select count(*) from pg_temp.items('Sixty')), 1::bigint, 'on the sixtieth day too');
select is((select count(*) from pg_temp.items('Fifty nine')), 0::bigint, 'not one day before it');
select is((select count(*) from pg_temp.items('Busy')), 0::bigint, 'an order in progress: not lapsed');
select is((select count(*) from pg_temp.items('Planned')), 0::bigint, 'a running recurring order: not lapsed');
select is((select count(*) from pg_temp.items('No calls')), 0::bigint, 'do not contact: never');
select is((select count(*) from pg_temp.items('Never')), 0::bigint, 'nobody who never had a finished order');
select is((select job_id from pg_temp.items('Sixty one')), pg_temp.job('WB-000001'), 'it names the last finished order');
select is((select branch_id from pg_temp.items('Child place')), :a_branch_child::uuid, 'at the location of that order');
select is((select count(*) from public.follow_up_items where kind = 'win_back' and tenant_id = :tenant_b and created_by is null), 0::bigint, 'nothing at the other company');
select is((select assigned_staff_id from pg_temp.items('Sixty one')), :a_reception::uuid, 'the person who took the last order should call');

-- the next day the 59 days have become 60
select is(pg_temp.made(now() + interval '1 day'), 1, 'the day after, one more customer has lapsed');
select is((select count(*) from pg_temp.items('Fifty nine')), 1::bigint, 'the right one');

-- ---------------------------------------------------------------- 2. who sees it
select is(pg_temp.names(pg_temp.wb(:a_owner)), 'Fifty nine, Sixty, Sixty one, Child place', 'the Owner sees every location, the newest lapse first');
select is(pg_temp.names(pg_temp.wb(:a_owner, jsonb_build_object('branch_id', :a_branch_child))), 'Child place', 'one location when asked');
select is(pg_temp.names(pg_temp.wb(:a_field1)), '', 'field staff see nothing');
select is(pg_temp.names(pg_temp.wb(:b_owner)), '', 'nor does another company');
select ok(pg_temp.names(pg_temp.wb(:a_reception)) like '%Sixty one%', 'the desk sees the calls of its own location');
create temp table theirs as select pg_temp.row_of(pg_temp.wb(:a_owner), 'Sixty one') as r;
select is((r ->> 'orders')::int, 2, 'how many orders') from theirs;
select is((r ->> 'spent')::numeric, 500.00, 'what they spent') from theirs;
select is(r ->> 'last_order', 'WB-000001', 'the last order') from theirs;
select is((r ->> 'days')::int, 61, 'how long ago') from theirs;
select ok(r ->> 'caller' is not null, 'who should call') from theirs;
select pg_temp.off(:a_reception, :a_branch_parent, 'money') \g /dev/null
select is(pg_temp.row_of(pg_temp.wb(:a_reception), 'Sixty one') -> 'spent', 'null'::jsonb, 'no amount for a person without Money there');
select is((pg_temp.row_of(pg_temp.wb(:a_reception), 'Sixty one') ->> 'orders')::int, 2, 'the rest stays');
select pg_temp.off(:a_verifier, :a_branch_parent, 'jobs') \g /dev/null
select ok(pg_temp.names(pg_temp.wb(:a_verifier)) not like '%Sixty%', 'orders switched off there for a person: no list of that location');

-- on the Follow-up list only once somebody has called
select ok(not pg_temp.read_as(:a_owner, 'select public.follow_up_list(''{}'')')::text like '%Sixty one%', 'a lapse nobody has called is not among the calls of today');

-- ---------------------------------------------------------------- 3. the call
select set_config('m9.item', (select id::text from pg_temp.items('Sixty one')), true) \g /dev/null
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', current_setting('m9.item'), 'outcome', 'no_answer', 'next_call_at', now() + interval '1 second'), 'leads_action'), 'ok', 'no answer is saved');
select ok(pg_temp.read_as(:a_owner, 'select public.follow_up_list(''{}'')')::text like '%Sixty one%', 'and with a time it is among the calls of that day');
select is(pg_temp.names(pg_temp.wb(:a_owner, '{"state": "again"}')), 'Sixty one', 'on the list it stands under call again');
select is(pg_temp.act(:a_field1, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'outcome', 'not_interested', 'reason', 'x'), 'leads_action'), 'item_not_found', 'field staff cannot record a call');
update public.follow_up_items set assigned_staff_id = null where id = (select id from pg_temp.items('Sixty'));
select is(pg_temp.act(:a_field1, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'outcome', 'not_interested', 'reason', 'x'), 'leads_action'), 'item_not_found', 'also when the call is given to nobody');
select is(pg_temp.act(:a_manager, 'assign_item', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'staff_id', :a_reception), 'leads_action'), 'ok', 'a manager says who should call');
select is((select assigned_staff_id from pg_temp.items('Sixty')), :a_reception::uuid, 'it is theirs now');
select is(pg_temp.act(:a_manager, 'assign_item', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'staff_id', :a_field1), 'leads_action'), 'owner_invalid', 'only a person who works leads there');
select is(pg_temp.act(:a_reception, 'assign_item', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'staff_id', null), 'leads_action'), 'not_allowed', 'the desk does not hand out calls');
select is(pg_temp.act(:a_manager, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Sixty')), 'outcome', 'not_interested', 'reason', 'Moved away'), 'leads_action'), 'ok', 'not interested ends the call');
update app.win_back_runs set finished_on = finished_on - 1;
select is(pg_temp.made(now() + interval '40 days'), 0, 'and it does not come back for the same lapse, a month later');

-- ---------------------------------------------------------------- 4. it leaves by itself
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, pg_temp.cid('Fifty nine'), 'd9f00000-0000-4000-8000-000000000001', :a_manager);
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Fifty nine%', 'a do-not-contact flag set later takes the customer off at once');
select is(pg_temp.act(:a_manager, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Fifty nine')), 'outcome', 'no_answer'), 'leads_action'), 'no_contact', 'and an open page can no longer record a call');
select is((pg_temp.read_as(:a_owner, format('select public.follow_up_item_detail(%L)', (select id from pg_temp.items('Fifty nine')))) ->> 'can_call')::boolean, false, 'the page says so too');

select pg_temp.mkjob('WB-000010', :a_branch_parent, pg_temp.cid('Sixty one'), 0, 'new') \g /dev/null
select pg_temp.just_now('WB-000010') \g /dev/null
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Sixty one%', 'a new order takes the customer off at once');
select ok(not pg_temp.read_as(:a_owner, 'select public.follow_up_list(''{}'')')::text like '%Sixty one%', 'from the calls of today too');
select is(pg_temp.act(:a_reception, 'convert_item', jsonb_build_object('item_id', current_setting('m9.item'), 'job_id', pg_temp.job('WB-000010')), 'leads_action'), 'ok', 'the order entered from the call is still linked to it');
select is((select status || ' ' || outcome from pg_temp.items('Sixty one')), 'done interested_convert', 'ordered');

select pg_temp.mkjob('WB-000011', :a_branch_child, pg_temp.cid('Child place'), 0, 'new') \g /dev/null
select pg_temp.just_now('WB-000011') \g /dev/null
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select status || ' ' || outcome || ' ' || coalesce(done_by::text, 'nobody') from pg_temp.items('Child place')), 'cancelled closed nobody', 'the daily run closes it, and keeps the reason out of the row (DL-6358)');
select is((select status || ' ' || outcome from pg_temp.items('Fifty nine')), 'cancelled no_contact', 'the same for do not contact');

-- a new lapse after the new order is a new call
update public.jobs set stage_id = pg_temp.stage(:ws_pd, 'completed'), completed_at = now(), completed_by = :a_reception where job_number in ('WB-000011');
select is(pg_temp.made(now() + interval '61 days'), 1, 'two months after the new order the customer has lapsed again');
select is((select count(*) from pg_temp.items('Child place')), 2::bigint, 'a second lapse is a second call');

-- ---------------------------------------------------------------- 5. one list for each workspace
select pg_temp.cust('Two kinds') \g /dev/null
select pg_temp.mkjob('WB-000020', :a_branch_parent, pg_temp.cid('Two kinds'), 100, 'completed') \g /dev/null
select pg_temp.mkjob('WB-000021', :a_branch_parent, pg_temp.cid('Two kinds'), 30, 'completed') \g /dev/null
set constraints all immediate;
alter table public.jobs disable trigger user;
update public.jobs set workspace_id = :ws_ls, stage_id = pg_temp.stage(:ws_ls, 'completed') where job_number = 'WB-000021';
alter table public.jobs enable trigger user;
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select count(*) from pg_temp.items('Two kinds')), 0::bigint, 'one list: an order in any workspace counts');
select is(pg_temp.act(:a_manager, 'save_win_back', '{"lapse_days": 60, "per_workspace": true}', 'leads_action'), 'not_allowed', 'only the Owner changes the rule');
select is(pg_temp.act(:a_owner, 'save_win_back', '{"lapse_days": 6, "per_workspace": true}', 'leads_action'), 'lapse_days_invalid', 'seven days at least');
select is(pg_temp.act(:a_owner, 'save_win_back', '{"lapse_days": 731, "per_workspace": true}', 'leads_action'), 'lapse_days_invalid', '730 at most');
select is(pg_temp.act(:a_owner, 'save_win_back', '{"lapse_days": 60, "per_workspace": true}', 'leads_action'), 'ok', 'the Owner does');
delete from app.win_back_runs;
select is(pg_temp.made(), 1, 'a list for each workspace: the one that is quiet');
select is((select workspace_id from pg_temp.items('Two kinds')), :ws_pd::uuid, 'and it says which');
select is((select count(*) from pg_temp.items('Sixty')), 1::bigint, 'nobody is listed again because the list changed');
-- back to one list, a month later: one call for this customer, never two
select is(pg_temp.act(:a_owner, 'save_win_back', '{"lapse_days": 60, "per_workspace": false}', 'leads_action'), 'ok', 'back to one list');
select is(pg_temp.made(now() + interval '31 days') > 0, true, 'the other workspace has gone quiet as well');
select is((select count(*) from pg_temp.items('Two kinds') where status = 'open'), 1::bigint, 'one open call for one customer');
-- a longer limit does not hide who is on the list, or lose them later
select pg_temp.cust('Seventy') \g /dev/null
select pg_temp.mkjob('WB-000030', :a_branch_parent, pg_temp.cid('Seventy'), 70, 'completed') \g /dev/null
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is(pg_temp.act(:a_owner, 'save_win_back', '{"lapse_days": 90, "per_workspace": false}', 'leads_action'), 'ok', 'a longer limit');
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select count(*) from pg_temp.items('Seventy') where status = 'open'), 1::bigint, 'a call that is on the list stays');

-- ---------------------------------------------------------------- 6. closed, removed, paused
select pg_temp.cust('Closed place', :a_branch_parent) \g /dev/null
select pg_temp.mkjob('WB-000040', :a_branch_child, pg_temp.cid('Closed place'), 100, 'completed') \g /dev/null
savepoint closed;
set constraints all immediate;
alter table public.branches disable trigger user;
update public.branches set is_active = false where id = :a_branch_child;
alter table public.branches enable trigger user;
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select branch_id from pg_temp.items('Closed place')), :a_branch_parent::uuid, 'the last location is closed: the customer''s own location calls');
rollback to savepoint closed;
savepoint gone;
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
set constraints all immediate;
alter table public.customers disable trigger user;
update public.customers set status = 'anonymised', name = 'Removed', mobile = null, anonymised_at = now(), anonymised_by = :a_owner where name = 'Seventy';
alter table public.customers enable trigger user;
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Removed%', 'a removed customer is on no list');
rollback to savepoint gone;
savepoint off_plan;
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_a, 'leads', 'off', 'test')
on conflict (tenant_id, module_key) do update set override_state = 'off';
delete from app.win_back_runs;
select is(pg_temp.made(), 0, 'no list while Leads and follow-ups is not in the plan');
select is((pg_temp.wb(:a_owner) ->> 'total')::int, 0, 'and the calls that were on it do not show');
rollback to savepoint off_plan;

-- ---------------------------------------------------------------- 7. pieces, and one bad company
delete from app.win_back_runs;
select pg_temp.cust('Many ' || g) from generate_series(1, 7) g \g /dev/null
select pg_temp.mkjob('WB-000005' || g, :a_branch_parent, pg_temp.cid('Many ' || g), 120, 'completed') from generate_series(1, 7) g \g /dev/null
select is(app.run_win_back(now(), 3), 3, 'a long list is made in pieces');
select is((select finished_on from app.win_back_runs where tenant_id = :tenant_a), null, 'and is not finished yet');
select is(app.run_win_back(now(), 3), 3, 'the next minute goes on');
select ok(app.run_win_back(now(), 3) >= 1, 'until all are there');
select is((select count(*) from public.follow_up_items f join public.customers c on c.id = f.customer_id where f.kind = 'win_back' and c.name like 'Many %'), 7::bigint, 'each once');
select is((select finished_on from app.win_back_runs where tenant_id = :tenant_a), app.tenant_today(:tenant_a), 'then it waits for the next day');
select ok((select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = 'run_every_minute') ~ 'app\.run_win_back\(', 'the one every-minute job runs it');
select ok(not has_function_privilege('authenticated', 'app.run_win_back(timestamptz, integer)', 'execute'), 'and nobody signed in can start it');

-- ---------------------------------------------------------------- 8. who came back (report 19)
insert into public.lead_calls (tenant_id, branch_id, follow_up_item_id, outcome, next_call_at, request_key, created_by, created_at)
select :tenant_a, f.branch_id, f.id, 'interested_later', now() + interval '1 day', gen_random_uuid(), :a_reception, pg_temp.noon(v.days)
from (values ('Many 1', 70), ('Many 2', 70), ('Many 3', 20), ('Many 3', 10)) v(name, days) cross join lateral pg_temp.items(v.name) f;
-- 1 came back 60 days after the call, 2 after 61, 3 inside it, and once more; 4 without a call
select pg_temp.mkjob('WB-000061', :a_branch_parent, pg_temp.cid('Many 1'), 10, 'completed'), pg_temp.mkjob('WB-000062', :a_branch_parent, pg_temp.cid('Many 2'), 9, 'completed'),
       pg_temp.mkjob('WB-000063', :a_branch_parent, pg_temp.cid('Many 3'), 5, 'completed'), pg_temp.mkjob('WB-000064', :a_branch_parent, pg_temp.cid('Many 3'), 3, 'completed'),
       pg_temp.mkjob('WB-000065', :a_branch_parent, pg_temp.cid('Many 4'), 3, 'completed') \g /dev/null
select pg_temp.bill(pg_temp.job('WB-000061'), 10, 10), pg_temp.bill(pg_temp.job('WB-000062'), 100, 9), pg_temp.bill(pg_temp.job('WB-000063'), 1000, 5), pg_temp.bill(pg_temp.job('WB-000064'), 10000, 3), pg_temp.bill(pg_temp.job('WB-000065'), 100000, 3) \g /dev/null
create temp table rep as select pg_temp.report(:a_owner, 'win_back', jsonb_build_object('branch_id', :a_branch_parent)) as v;
select is((v -> 'totals' ->> 'came_back')::int, 2, 'came back: within 60 days after a call, each once') from rep;
select is((v -> 'totals' ->> 'came_back_spent')::numeric, 1010.00, 'and what that first order was worth') from rep;
select is((v ->> 'count')::bigint, (select count(*) from public.follow_up_items where kind = 'win_back' and tenant_id = :tenant_a and branch_id = :a_branch_parent and created_at > now() - interval '29 days'
  and customer_id not in (select customer_id from public.customer_flags where flag_type_id = 'd9f00000-0000-4000-8000-000000000001' and removed_at is null)), 'every call of the period is a row, but none of a customer who said no') from rep;
select ok(pg_temp.report(:a_reception, 'win_back') is null, 'the report needs View reports');
select pg_temp.grant_key(:a_manager, 'insights.view_money_reports', false) \g /dev/null
select ok(not (pg_temp.report(:a_manager, 'win_back', jsonb_build_object('branch_id', :a_branch_parent)) -> 'totals' ? 'came_back_spent'), 'amounts need View money reports');

-- A company is removed with its win-back calls.
select isnt((select count(*) from public.follow_up_items where kind = 'win_back' and tenant_id = :tenant_a), 0::bigint, 'the company has win-back calls');
set constraints all immediate;
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_a), 'and they do not stop its removal');

select * from finish();
rollback;
