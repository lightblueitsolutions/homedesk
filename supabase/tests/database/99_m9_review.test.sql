-- M9, the points of the first fresh review (docs/win-back-and-scorecards.md): do not contact hides the customer
-- everywhere, amounts of other locations and of a location with Money switched off, joined records, a caller who
-- moved away, and what can be worked out from a card.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
\ir _m9_make.psql
select no_plan();
select pg_temp.mkjob('PD-96' || lpad((row_number() over ())::text, 4, '0'), :a_branch_parent, c.id, 0, 'new') is not null
from public.customers c where c.tenant_id = :tenant_a and c.status = 'active' \g /dev/null
delete from app.win_back_runs;
select pg_temp.cust(n) from unnest(array['Score customer', 'Said no', 'Said no later', 'Went elsewhere', 'Merge me', 'Keep me', 'Moved caller', 'Two calls']) n \g /dev/null
select pg_temp.mkjob('WR-00000' || v.g, :a_branch_parent, pg_temp.cid(v.n), v.days, 'completed')
from (values (1, 'Said no', 80), (2, 'Said no later', 80), (3, 'Went elsewhere', 80), (4, 'Merge me', 80), (6, 'Moved caller', 80), (7, 'Two calls', 100)) v(g, n, days) \g /dev/null
select pg_temp.bill(pg_temp.job('WR-000003'), 900, 80) \g /dev/null
select pg_temp.made() \g /dev/null
insert into public.flag_types (id, tenant_id, name, tone, stops_contact) values ('d9f00000-0000-4000-8000-000000000001', :tenant_a, 'Asked not to be called', 'danger', true);
create function pg_temp.said(p_name text, p_outcome text, p_days int) returns void language sql as $$
  insert into public.lead_calls (tenant_id, branch_id, follow_up_item_id, outcome, reason, next_call_at, request_key, created_by, created_at)
  select f.tenant_id, f.branch_id, f.id, p_outcome, case when p_outcome = 'not_interested' then 'x' end, case when p_outcome = 'interested_later' then now() + interval '1 day' end,
         gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003', pg_temp.noon(p_days)
  from pg_temp.items(p_name) f where f.status = 'open' $$;
\set parent 'jsonb_build_object(''branch_id'', ''d1b00000-0000-4000-8000-000000000001'')'

-- ---------------------------------------------------------------- 1. do not contact, set after the call
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Said no')), 'outcome', 'not_interested', 'reason', 'Moved'), 'leads_action'), 'ok', 'a call is answered');
select ok(pg_temp.names(pg_temp.wb(:a_owner, '{"state": "done"}')) like '%Said no%', 'and stands among the finished ones');
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by)
select :tenant_a, pg_temp.cid(n), 'd9f00000-0000-4000-8000-000000000001', :a_manager from unnest(array['Said no', 'Said no later']) n;
select ok(pg_temp.names(pg_temp.wb(:a_owner, '{"state": "done"}')) not like '%Said no%', 'do not contact: not among the finished ones');
select ok(pg_temp.report(:a_owner, 'win_back')::text not like '%Said no%', 'nor in the report');
create temp table page as select n, pg_temp.read_as(:a_owner, format('select public.follow_up_item_detail(%L)', (select id from pg_temp.items(n)))) as v from unnest(array['Said no', 'Said no later']) n;
select is(v -> 'mobile', 'null'::jsonb, 'the page of the call gives no number: ' || n) from page;
select is(v ->> 'gone', 'no_contact', 'and says why: ' || n) from page;
update app.win_back_runs set finished_on = finished_on - 1;
select pg_temp.made() \g /dev/null
select is(pg_temp.read_as(:a_owner, format('select public.follow_up_item_detail(%L)', (select id from pg_temp.items('Said no later')))) -> 'mobile', 'null'::jsonb, 'also after the daily run has closed the call');

-- ---------------------------------------------------------------- 2. amounts of a location the reader may not see
select pg_temp.said('Went elsewhere', 'interested_later', 20) \g /dev/null
select pg_temp.mkjob('WR-000013', :a_branch_child, pg_temp.cid('Went elsewhere'), 5, 'completed') \g /dev/null
select pg_temp.bill(pg_temp.job('WR-000013'), 7777, 5) \g /dev/null
select pg_temp.grant_key(:a_cashier, 'insights.view_reports', true), pg_temp.grant_key(:a_cashier, 'insights.view_money_reports', true) \g /dev/null
create temp table small as select pg_temp.report(:a_cashier, 'win_back', '{}') as v;
select ok(v::text like '%Went elsewhere%', 'the call of the own location is a row') from small;
select ok(v::text not like '%7777%', 'what they spent at a location the reader may not see is not in it') from small;
-- An answer that a person gave stays as it was given, and orders count only where the reader may see them
-- (DL-6358): the row is the same as for a customer who did not order at all.
-- One cell: a row holds its values in the order of the columns.
create function pg_temp.cell(p jsonb, p_name text, p_key text) returns jsonb language sql as $$
  select coalesce((select r -> (c.n - 1)::int from jsonb_array_elements(p -> 'rows') r where r::text like '%' || p_name || '%' limit 1), 'null'::jsonb)
  from jsonb_array_elements(p -> 'columns') with ordinality c(x, n) where c.x ->> 'key' = p_key $$;
select is(pg_temp.cell(v, 'Went elsewhere', 'result') #>> '{}', 'interested_later', 'the row gives the answer of the call') from small;
select is(pg_temp.cell(v, 'Went elsewhere', 'came_back') #>> '{}', '0', 'and no order at a location the reader may see') from small;
select is(pg_temp.cell(v, 'Went elsewhere', 'came_back_on'), 'null'::jsonb, 'and gives no day') from small;
select is(coalesce((v -> 'totals' ->> 'came_back')::int, 0), 0, 'the total counts only what the reader may see') from small;
select is(pg_temp.cell(pg_temp.report(:a_owner, 'win_back', '{}'), 'Went elsewhere', 'came_back') #>> '{}', '1', 'the Owner sees that they came back');
select is(pg_temp.cell(v, 'Two calls', 'came_back') #>> '{}', '0', 'who did not come back reads the same') from small;
-- The page of the call, for a person who works it: closed, whatever closed it at the other location.
select ok(pg_temp.names(pg_temp.wb(:a_reception, '{}')) not like '%Went elsewhere%', 'nobody calls them for nothing');
create function pg_temp.item_page(p_user uuid, p_name text) returns jsonb language sql as $$
  select pg_temp.read_as(p_user, format('select public.follow_up_item_detail(%L)', (select id from pg_temp.items(p_name) limit 1))) $$;
-- What anybody could find out who reads the row itself or its entries in the activity log.
create function pg_temp.traces(p_name text) returns text language sql as $$
  select coalesce(string_agg(distinct x, ','), '') from (
    select i.outcome as x from pg_temp.items(p_name) i where i.outcome is not null
    union all
    select k from pg_temp.items(p_name) i join public.activity_log a on a.tenant_id = i.tenant_id and a.record_id = i.id
      cross join unnest(array['new_order', 'has_plan', 'replaced']) k where to_jsonb(a)::text like '%' || k || '%') y $$;
select is(pg_temp.item_page(:a_reception, 'Went elsewhere') ->> 'gone', 'closed', 'the page says closed, not that there is an order elsewhere');
select is(pg_temp.item_page(:a_owner, 'Went elsewhere') ->> 'gone', 'new_order', 'the Owner reads why');
savepoint daily;
update app.win_back_runs set finished_on = finished_on - 1;
select pg_temp.made() \g /dev/null
select is(pg_temp.item_page(:a_reception, 'Went elsewhere') ->> 'outcome', 'closed', 'also after the daily run has closed the call');
select is(pg_temp.item_page(:a_owner, 'Went elsewhere') ->> 'outcome', 'new_order', 'and the Owner still reads why');
select is(pg_temp.cell(pg_temp.report(:a_cashier, 'win_back', '{}'), 'Went elsewhere', 'result') #>> '{}', 'closed', 'the same in the report');
select is(pg_temp.cell(pg_temp.report(:a_cashier, 'win_back', '{}'), 'Went elsewhere', 'came_back'), 'null'::jsonb, 'where a closed call says nothing about coming back');
select is(pg_temp.cell(pg_temp.report(:a_owner, 'win_back', '{}'), 'Went elsewhere', 'result') #>> '{}', 'new_order', 'and the Owner reads why there too');
select is(pg_temp.traces('Went elsewhere'), 'closed', 'neither the row nor the activity log holds the reason');
rollback to savepoint daily;
-- Answered first, ordered elsewhere later: page and report say the same, and it is the answer.
savepoint answered;
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Two calls')), 'outcome', 'not_interested', 'reason', 'x'), 'leads_action'), 'ok', 'a call is answered');
select pg_temp.mkjob('WR-000031', :a_branch_child, pg_temp.cid('Two calls'), 0, 'completed') \g /dev/null
update public.jobs set completed_at = now() + interval '1 second' where job_number = 'WR-000031' and tenant_id = :tenant_a;
select is(pg_temp.item_page(:a_reception, 'Two calls') ->> 'outcome', 'not_interested', 'the page gives the answer');
select is(pg_temp.cell(pg_temp.report(:a_cashier, 'win_back', '{}'), 'Two calls', 'result') #>> '{}', 'not_interested', 'and so does the report');
select is(pg_temp.cell(pg_temp.report(:a_cashier, 'win_back', '{}'), 'Two calls', 'came_back') #>> '{}', '0', 'with no order the reader may see');
select is(pg_temp.cell(pg_temp.report(:a_owner, 'win_back', '{}'), 'Two calls', 'came_back') #>> '{}', '1', 'the Owner sees that they came back');
-- Then also here: the reader reads that order, whatever was ordered elsewhere before it.
select pg_temp.mkjob('WR-000032', :a_branch_parent, pg_temp.cid('Two calls'), 0, 'completed') \g /dev/null
update public.jobs set completed_at = now() + interval '2 seconds' where job_number = 'WR-000032' and tenant_id = :tenant_a;
select is(pg_temp.cell(pg_temp.report(:a_cashier, 'win_back', '{}'), 'Two calls', 'came_back') #>> '{}', '1', 'an order at a location the reader may see counts, also when it was not the first');
rollback to savepoint answered;
-- A recurring order: an old one here never tells that there is a new one elsewhere.
savepoint plans;
select pg_temp.said('Two calls', 'interested_later', 20) \g /dev/null
alter table public.recurring_plans disable trigger user;
create function pg_temp.plan(p_branch uuid, p_status text, p_ended timestamptz) returns void language sql as $$
  insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, began_on, needs_text, status, created_by, signed_by_staff_id, created_at, ended_at)
  select f.tenant_id, p_branch, j.workspace_id, f.customer_id, 'reminder', 7, 'day', current_date - 300, current_date + 60, current_date - 300, 'Weekly', p_status,
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003', case when p_ended is null then now() else now() - interval '300 days' end, p_ended
  from pg_temp.items('Two calls') f join public.jobs j on j.tenant_id = f.tenant_id and j.id = f.job_id $$;
select pg_temp.plan(:a_branch_parent, 'expired', now() - interval '200 days'), pg_temp.plan(:a_branch_child, 'awaiting_confirmation', null) \g /dev/null
alter table public.recurring_plans enable trigger user;
select is(pg_temp.item_page(:a_owner, 'Two calls') ->> 'gone', 'has_plan', 'the Owner reads that there is a recurring order');
select is(pg_temp.item_page(:a_reception, 'Two calls') ->> 'gone', 'closed', 'the reader of the old one does not');
update app.win_back_runs set finished_on = finished_on - 1;
select pg_temp.made() \g /dev/null
select is(pg_temp.item_page(:a_owner, 'Two calls') ->> 'outcome', 'has_plan', 'after the daily run the Owner reads it still');
select is(pg_temp.item_page(:a_reception, 'Two calls') ->> 'outcome', 'closed', 'and the reader of the old one still not');
select is(pg_temp.traces('Two calls'), 'closed', 'and nothing holds the reason');
-- The recurring order ends later: no reason any more, but an order they had after the call still counts as came back.
select pg_temp.mkjob('WR-000034', :a_branch_parent, pg_temp.cid('Two calls'), 0, 'completed') \g /dev/null
set constraints all immediate;
alter table public.jobs disable trigger user;
update public.jobs set created_at = now() + interval '1 hour', completed_at = now() + interval '2 hours' where job_number = 'WR-000034' and tenant_id = :tenant_a;
alter table public.jobs enable trigger user;
alter table public.recurring_plans disable trigger user;
update public.recurring_plans set status = 'expired', ended_at = now() + interval '3 hours', next_on = null where customer_id = pg_temp.cid('Two calls') and status = 'awaiting_confirmation';
alter table public.recurring_plans enable trigger user;
create temp table ended as select pg_temp.report(:a_owner, 'win_back', '{}') as r;
select is(pg_temp.cell(r, 'Two calls', 'result') #>> '{}', 'closed', 'no reason after the recurring order ended') from ended;
select is(pg_temp.cell(r, 'Two calls', 'came_back') #>> '{}', '1', 'and they came back all the same') from ended;
select isnt(pg_temp.cell(r, 'Two calls', 'came_back_on'), 'null'::jsonb, 'with the day') from ended;
rollback to savepoint plans;
-- Listed again with a later order: only who may see that order reads so.
savepoint again_listed;
select pg_temp.cust('Listed twice') \g /dev/null
select pg_temp.mkjob('WR-000041', :a_branch_parent, pg_temp.cid('Listed twice'), 100, 'completed'), pg_temp.mkjob('WR-000042', :a_branch_child, pg_temp.cid('Listed twice'), 30, 'completed') \g /dev/null
set constraints all immediate;
alter table public.jobs disable trigger user;
update public.jobs set workspace_id = :ws_ls, stage_id = pg_temp.stage(:ws_ls, 'completed') where job_number = 'WR-000042';
alter table public.jobs enable trigger user;
update public.tenant_settings set is_win_back_per_workspace = true where tenant_id = :tenant_a;
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
create temp table first_call as select id from pg_temp.items('Listed twice');
select is((select count(*) from first_call), 1::bigint, 'one call, for the workspace that went quiet');
update public.tenant_settings set is_win_back_per_workspace = false where tenant_id = :tenant_a;
select pg_temp.made(now() + interval '31 days') \g /dev/null
select is(pg_temp.read_as(r, format('select public.follow_up_item_detail(%L)', (select id from first_call))) ->> 'outcome', o, 'listed again with a later order: ' || o)
from (values (:a_owner::uuid, 'replaced'), (:a_reception::uuid, 'closed')) v(r, o);
select is(pg_temp.traces('Listed twice'), 'closed', 'and nothing holds the reason');
rollback to savepoint again_listed;
select ok(pg_temp.report(:a_owner, 'win_back', '{}')::text like '%7777%', 'the Owner sees the amount');

-- ---------------------------------------------------------------- 3. Money switched off at one location
select pg_temp.grant_key(:a_manager, 'insights.view_money_reports', true) \g /dev/null
select pg_temp.did('SR-000001', :a_branch_parent, 3, :a_reception, :a_field1) \g /dev/null
select pg_temp.bill(pg_temp.job('SR-000001'), 1234, 3) \g /dev/null
\set recp 'jsonb_build_object(''staff_id'', ''d1c00000-0000-4000-8000-000000000003'', ''on'', pg_temp.d(3))'
select ok(pg_temp.card(:a_manager, :recp) ? 'sales', 'sales of others show with the right');
select ok(pg_temp.report(:a_manager, 'win_back', :parent)::text like '%900.00%', 'and what customers spent');
select pg_temp.off(:a_manager, :a_branch_parent, 'money') \g /dev/null
select ok(not (pg_temp.card(:a_manager, :recp) ? 'sales'), 'Money off there: no sales of others');
select is(pg_temp.behind(:a_manager, :recp || jsonb_build_object('measure', 'sale', 'branch_id', :a_branch_parent)), null, 'nor the orders with their amounts');
select is(pg_temp.read_as(:a_manager, format('select public.scorecard_team(%L::jsonb)', :parent)) ->> 'sees_money', 'false', 'nor on the list of everybody');
select is(coalesce((pg_temp.report(:a_manager, 'scorecard', :parent) -> 'totals' ->> 'sales')::numeric, 0), 0::numeric, 'nor in the scorecard report');
select is(coalesce((pg_temp.report(:a_manager, 'scorecard', :parent) -> 'totals' ->> 'overdue_days')::numeric, 0), 0::numeric, 'nor days of overdue cash');
select ok(pg_temp.report(:a_manager, 'win_back', :parent)::text not like '%900.00%', 'nor what customers spent there in the win-back report');
insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on) values (:tenant_a, 'cash_overdue', :a_field1, :a_manager, pg_temp.d(3)) on conflict do nothing;
select pg_temp.pay(pg_temp.job('SR-000001'), 'final', 'cash', 100, 4, :a_field1) \g /dev/null
select ok(pg_temp.card(:a_field1, jsonb_build_object('on', pg_temp.d(3))) ? 'overdue_days', 'a person sees their own overdue days');
select pg_temp.off(:a_field1, :a_branch_parent, 'money') \g /dev/null
select ok(not (pg_temp.card(:a_field1, jsonb_build_object('on', pg_temp.d(3))) ? 'overdue_days'), 'unless Money is off for them there');

-- ---------------------------------------------------------------- 4. two records become one
select pg_temp.said('Merge me', 'not_interested', 1) \g /dev/null
update public.follow_up_items set status = 'done', outcome = 'not_interested', done_at = now(), done_by = :a_reception where id = (select id from pg_temp.items('Merge me'));
select pg_temp.login_as(:a_owner) \g /dev/null
set local role authenticated;
select public.merge_customers(pg_temp.cid('Keep me'), pg_temp.cid('Merge me'), 'The same person') is not null as merged \g /dev/null
reset role;
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select count(*) from pg_temp.items('Keep me')), 0::bigint, 'an answered lapse does not come back under the record that stays');
select pg_temp.mkjob('WR-000014', :a_branch_parent, pg_temp.cid('Keep me'), 0, 'completed') \g /dev/null
select is((select count(*) from (select id, tenant_id from pg_temp.items('Merge me')) f cross join lateral app.win_back_return(f.tenant_id, f.id, pg_temp.cid('Keep me'), null)), 1::bigint, 'and the order of the record that stays counts for the call that was made');

-- joined the other way round: the newer order was on the record that stays
savepoint joined;
select pg_temp.cust(n) from unnest(array['Older half', 'Newer half', 'Open half', 'Answered half']) n \g /dev/null
select pg_temp.mkjob('WR-00002' || v.g, :a_branch_parent, pg_temp.cid(v.n), v.days, 'completed') from (values (1, 'Older half', 80), (2, 'Newer half', 5), (3, 'Open half', 90), (4, 'Answered half', 80)) v(g, n, days) \g /dev/null
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
update public.follow_up_items set status = 'done', outcome = 'not_interested', done_at = now(), done_by = :a_reception where id = (select id from pg_temp.items('Answered half'));
-- What the change before this one does with the open calls of a joined record.
alter table public.follow_up_items disable trigger user;
update public.follow_up_items set customer_id = pg_temp.cid('Newer half') where id = (select id from pg_temp.items('Older half'));
alter table public.follow_up_items enable trigger user;
select pg_temp.login_as(:a_owner) \g /dev/null
set local role authenticated;
select public.merge_customers(pg_temp.cid('Newer half'), pg_temp.cid('Older half'), 'The same person'), public.merge_customers(pg_temp.cid('Open half'), pg_temp.cid('Answered half'), 'The same person') \g /dev/null
reset role;
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Newer half%', 'an order after the lapse, on the other record: not lapsed any more');
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Open half%', 'nor when the later lapse of the other record was answered');
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select count(*) from pg_temp.items('Open half') where status = 'open') + (select count(*) from pg_temp.items('Newer half') where status = 'open'), 0::bigint, 'and the daily run closes both, without a new call');
rollback to savepoint joined;
-- the last order is taken up again: an order in progress
savepoint again;
select ok(pg_temp.names(pg_temp.wb(:a_owner)) like '%Moved caller%', 'on the list');
set constraints all immediate;
alter table public.jobs disable trigger user;
update public.jobs set completed_at = null, completed_by = null, stage_id = pg_temp.stage(:ws_pd, 'new') where job_number = 'WR-000006';
alter table public.jobs enable trigger user;
select ok(pg_temp.names(pg_temp.wb(:a_owner)) not like '%Moved caller%', 'the last order is open again: not lapsed');
rollback to savepoint again;

-- ---------------------------------------------------------------- 5. a caller who may no longer work there
select is((select assigned_staff_id from pg_temp.items('Moved caller')), :a_reception::uuid, 'the desk should call');
select ok(pg_temp.names(pg_temp.wb(:a_reception)) like '%Moved caller%', 'and sees the call');
savepoint moved;
select pg_temp.off(:a_reception, :a_branch_parent, 'leads'), pg_temp.off(:a_reception, :a_branch_parent, 'jobs') \g /dev/null
select ok(pg_temp.names(pg_temp.wb(:a_reception)) not like '%Moved caller%', 'without the location: not on the list, also as the named caller');
select is(pg_temp.read_as(:a_reception, format('select public.follow_up_item_detail(%L)', (select id from pg_temp.items('Moved caller')))), null, 'nor by its address');
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', (select id from pg_temp.items('Moved caller')), 'outcome', 'no_answer'), 'leads_action'), 'item_not_found', 'nor to answer');
savepoint again;
select pg_temp.mkjob('WR-000016', :a_branch_child, pg_temp.cid('Moved caller'), 0, 'new') \g /dev/null
select is(pg_temp.act(:a_reception, 'convert_item', jsonb_build_object('item_id', (select id from pg_temp.items('Moved caller')), 'job_id', pg_temp.job('WR-000016')), 'leads_action'), 'item_not_found', 'nor to close with an order');
rollback to savepoint again;
create function pg_temp.reads(p_item uuid) returns boolean language sql as $$ select exists (select 1 from public.follow_up_items f where f.id = p_item) $$;
create temp table moved as select (select id from pg_temp.items('Moved caller')) as id;
select is(pg_temp.read_as(:a_owner, format('select to_jsonb(pg_temp.reads(%L))', (select id from moved))), 'true'::jsonb, 'the Owner reads the row');
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(pg_temp.reads(%L))', (select id from moved))), 'false'::jsonb, 'who moved away does not');
delete from app.win_back_runs;
select pg_temp.made() \g /dev/null
select is((select assigned_staff_id from pg_temp.items('Moved caller')), null, 'the next run names nobody');
rollback to savepoint moved;

-- ---------------------------------------------------------------- 6. one order, one call
select pg_temp.said('Two calls', 'interested_later', 30) \g /dev/null
insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, workspace_id, job_id, due_at, dedupe_key)
select :tenant_a, :a_branch_parent, 'win_back', pg_temp.cid('Two calls'), :ws_pd, pg_temp.job('WR-000007'), now(), 'lapse:' || pg_temp.cid('Two calls') || ':' || :ws_pd || ':' || pg_temp.d(100);
insert into public.lead_calls (tenant_id, branch_id, follow_up_item_id, outcome, next_call_at, request_key, created_by, created_at)
select f.tenant_id, f.branch_id, f.id, 'interested_later', now() + interval '1 day', gen_random_uuid(), :a_reception, pg_temp.noon(10) from pg_temp.items('Two calls') f where f.workspace_id is not null;
select pg_temp.mkjob('WR-000017', :a_branch_parent, pg_temp.cid('Two calls'), 2, 'completed') \g /dev/null
select is((select string_agg(coalesce(f.workspace_id::text, 'all'), ',') from (select * from pg_temp.items('Two calls')) f cross join lateral app.win_back_return(f.tenant_id, f.id, f.customer_id, f.workspace_id)),
  :ws_pd::text, 'an order after two calls counts for the last call before it, once');

-- ---------------------------------------------------------------- 7. what can be worked out from a card
-- Three days ago, or on the first days of a month the first of it.
select set_config('m9.few', least(3, extract(day from :today)::int - 1)::text, true) \g /dev/null
select pg_temp.did('SR-0001' || g, :a_branch_parent, current_setting('m9.few')::int, :a_cashier, :a_field2) from generate_series(10, 16) g \g /dev/null
select pg_temp.rate(pg_temp.job('SR-0001' || g), case when g = 16 then 1 else 4 end, null, current_setting('m9.few')::int) from generate_series(10, 16) g \g /dev/null
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
-- This month: no rating yet, and nothing that says how many there are.
create temp table own as select pg_temp.card(:a_field2, '{}') as c;
select is(c -> 'driver_average', 'null'::jsonb, 'no average while the month runs') from own;
select is(c -> 'score', 'null'::jsonb, 'no score') from own;
select is(c -> 'score_place', 'null'::jsonb, 'no place by score') from own;
select is((c ->> 'driver_ratings')::int + (c ->> 'ratings')::int, 0, 'and not how many') from own;
select ok((c ->> 'ratings_later')::boolean, 'it says that they come later') from own;
select pg_temp.did('SR-0003' || g, :a_branch_parent, 40, :a_cashier, :a_field2) from generate_series(10, 16) g \g /dev/null
select pg_temp.rate(pg_temp.job('SR-0003' || g), 4, null, 40) from generate_series(10, 16) g \g /dev/null
select is((pg_temp.card(:a_field2, jsonb_build_object('period', k, 'on', pg_temp.d(40))) ->> 'ratings_later')::boolean, true, 'nor for a ' || k || ' that is over') from unnest(array['day', 'week']) k;
-- A month that is over: the averages, and never how many.
select set_config('m9.o', (:today - (date_trunc('month', :today)::date - 10))::text, true) \g /dev/null
select pg_temp.did('SR-0002' || g, :a_branch_parent, current_setting('m9.o')::int, :a_cashier, :a_field2) from generate_series(10, 16) g \g /dev/null
select pg_temp.rate(pg_temp.job('SR-0002' || g), case when g = 16 then 1 else 4 end, null, current_setting('m9.o')::int) from generate_series(10, 16) g \g /dev/null
\set over 'jsonb_build_object(''on'', pg_temp.d(current_setting(''m9.o'')::int))'
drop table own;
create temp table own as select pg_temp.card(:a_field2, :over) as c;
select ok((c ->> 'driver_average')::numeric > 0, 'a month that is over has its average') from own;
select is((c ->> 'driver_ratings')::int, 5, 'a person who may not see ratings reads "5 or more", not how many') from own;
select is((c ->> 'ratings')::int, 5, 'for both averages') from own;
select is((c ->> 'score')::numeric, round((c ->> 'score')::numeric), 'the score is a whole number') from own;
select ok((pg_temp.card(:a_owner, :over || jsonb_build_object('staff_id', :a_field2)) ->> 'driver_ratings')::int >= 7, 'who may see ratings reads how many');
select is(pg_temp.act(:a_owner, 'save_settings', '{"delivery_weight": 50, "leaderboard": true}', 'scorecard_action'), 'ok', 'leaderboard on');
create temp table lb as select r, pg_temp.read_as(r, format('select public.leaderboard(%L::jsonb)', :over || jsonb_build_object('branch_id', :a_branch_parent))) as v from unnest(array[:a_field1, :a_owner]::uuid[]) r;
select ok(not (v -> 'boards' ? 'score'), 'no board of scores for who may not see ratings: a rating could be worked out from it') from lb where r = :a_field1;
select ok((v #>> '{boards,score,0,value}')::int > 0, 'who may see ratings has it') from lb where r = :a_owner;
select ok((v #>> '{boards,finished,0,value}')::int > 0, 'the other boards are there for everybody') from lb where r = :a_field1;
-- a rating alone is not work
select pg_temp.rate(pg_temp.job('SR-000001'), 5, null, 1) \g /dev/null
select is(pg_temp.card(:a_field1, jsonb_build_object('period', 'day', 'on', pg_temp.d(1))), null, 'a day with nothing but a rating has no card');

-- ---------------------------------------------------------------- 8. nonsense in the address
select is(pg_temp.read_as(:a_owner, 'select public.scorecard(''{"staff_id": "x"}'')'), null, 'a broken id answers nothing: card');
select is(pg_temp.read_as(:a_owner, 'select public.scorecard_team(''{"branch_id": "x"}'')'), null, 'team');
select is(pg_temp.read_as(:a_owner, 'select public.scorecard_orders(''{"branch_id": "x", "measure": "sale"}'')'), null, 'orders');
select is(pg_temp.read_as(:a_owner, 'select public.leaderboard(''{"branch_id": "x"}'')'), null, 'leaderboard');
select is((pg_temp.read_as(:a_owner, 'select public.win_back_list(''{"branch_id": "x"}'')') ->> 'total')::int, 0, 'win-back list');
select is((pg_temp.read_as(:a_owner, 'select public.win_back_list(''{"offset": "x"}'')') ->> 'total')::int, 0, 'also a broken page');

-- ---------------------------------------------------------------- 9. the pieces answer nobody who has no business there
select pg_temp.login_as(:a_field1) \g /dev/null
set local role authenticated;
select is((select count(*) from app.win_back_standing(null)), 0::bigint, 'which calls stand: nothing for who works none');
select is(app.win_back_facts((select id from pg_temp.items('Two calls') limit 1)), null, 'the facts of a call neither');
reset role;
select ok(not has_function_privilege('authenticated', 'app.win_back_history(uuid[])', 'execute'), 'what customers ordered and spent stays inside');

select * from finish();
rollback;
