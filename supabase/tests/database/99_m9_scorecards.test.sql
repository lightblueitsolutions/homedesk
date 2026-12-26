-- M9, scorecards and leaderboard (docs/win-back-and-scorecards.md sections 4 and 5; DL-6320 to DL-6331): how each
-- number is made, fewer than five ratings, who sees whose card, the orders behind a number, and a leaderboard
-- that answers nothing while it is off.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
\ir _m9_make.psql
select no_plan();
select pg_temp.cust('Score customer') \g /dev/null

-- A week of its own, far from the fixture's rows: day D is a Wednesday at least six weeks ago.
select set_config('m9.d', (:today - (date_trunc('week', :today - 42)::date + 2))::text, true) \g /dev/null
\set d 'current_setting(''m9.d'')::int'
\set week 'jsonb_build_object(''period'', ''week'', ''on'', pg_temp.d(current_setting(''m9.d'')::int))'
-- field1 drives four orders, field2 two; field2 works on one of them and on a service visit
select pg_temp.did('SC-00000' || g, :a_branch_parent, :d, :a_reception, :a_field1, case when g = 1 then array[:a_field2::uuid] else '{}' end, :a_manager, g = 4) from generate_series(1, 4) g \g /dev/null
select pg_temp.did('SC-000005', :a_branch_parent, :d, :a_cashier, :a_field2), pg_temp.did('SC-000006', :a_branch_parent, :d, :a_cashier, :a_field2),
       pg_temp.did('SC-000007', :a_branch_parent, :d, :a_reception, null, array[:a_field2::uuid]),
       pg_temp.did('SC-000008', :a_branch_parent, :d, :a_reception, :a_field1, p_state => 'cancelled'),
       pg_temp.did('SC-000009', :a_branch_child, :d, :a_reception, :a_field2) \g /dev/null
-- just outside the week, on both sides
select pg_temp.did('SC-000010', :a_branch_parent, :d + 3, :a_reception, :a_field1), pg_temp.did('SC-000011', :a_branch_parent, :d - 5, :a_reception, :a_field1) \g /dev/null
select pg_temp.bill(pg_temp.job('SC-000001'), 100, :d), pg_temp.bill(pg_temp.job('SC-000005'), 40, :d), pg_temp.bill(pg_temp.job('SC-000010'), 7000, :d + 3) \g /dev/null

-- ---------------------------------------------------------------- 1. the numbers
create temp table c1 as select pg_temp.card(:a_field1, :week) as c;
select is((c ->> 'deliveries')::int, 4, 'delivered: completed orders they drove, in the week') from c1;
select is((c ->> 'finished')::int, 4, 'finished: the same four') from c1;
select is((pg_temp.card(:a_field2, :week) ->> 'finished')::int, 4, 'finished: two driven, two worked on, each once');
select is((pg_temp.card(:a_field2, :week) ->> 'deliveries')::int, 2, 'and two delivered');
select is((pg_temp.card(:a_field2, :week, :a_branch_child) ->> 'deliveries')::int, 1, 'another location is another card');
create temp table c3 as select pg_temp.card(:a_reception, :week) as c;
select is((c ->> 'taken')::int, 5, 'orders taken: entered in the week, without the cancelled one') from c3;
select is((c ->> 'sales')::numeric, 100.00, 'sales credited: recorded sales of the orders they took') from c3;
select is((pg_temp.card(:a_manager, :week) ->> 'sent')::int, 4, 'sent out');
select is((pg_temp.card(:a_manager, :week) ->> 'sent_on_time')::int, 3, 'on time: no late alert before it left');
select is((pg_temp.card(:a_field1, jsonb_build_object('period', 'day', 'on', pg_temp.d(:d + 3))) ->> 'deliveries')::int, 1, 'per day');
select is((pg_temp.card(:a_field1, jsonb_build_object('period', 'month', 'on', pg_temp.d(:d))) ->> 'deliveries')::int,
  (select count(*)::int from public.jobs where driver_staff_id = :a_field1 and completed_at is not null and cancelled_at is null and branch_id = :a_branch_parent
     and date_trunc('month', completed_at at time zone 'Asia/Kolkata') = date_trunc('month', pg_temp.d(:d))), 'per month');
select is(pg_temp.card(:a_verifier, :week), null, 'nobody without work has a card');
select ok(pg_temp.read_as(:a_owner, 'select public.scorecard(''{"period": "year"}'')') is null, 'day, week or month and nothing else');

-- leads: only while the order stands
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, status, converted_at, converted_job_id, created_by)
select :tenant_a, :a_branch_parent, :a_reception, '+91970000990' || g, 'Lead ' || g, 'import', 'converted', pg_temp.noon(:d), pg_temp.job(v.num), :a_reception
from (values (1, 'SC-000005'), (2, 'SC-000008')) v(g, num);
select is((pg_temp.card(:a_reception, :week) ->> 'leads')::int, 1, 'a lead counts only while its order is not cancelled');

-- cash overdue: days with an alert, at the location where they last collected before it
select set_config('m9.pay', pg_temp.pay(pg_temp.job('SC-000001'), 'final', 'cash', 100, :d, :a_field1)::text, true) \g /dev/null
insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on)
select :tenant_a, 'cash_overdue', :a_field1, r, pg_temp.d(x) from unnest(array[:a_field1, :a_manager]::uuid[]) r, unnest(array[:d, :d - 1, :d - 6]) x on conflict do nothing;
select is((pg_temp.card(:a_field1, :week) ->> 'overdue_days')::int, 2, 'two days in the week, however many people were told');

-- ---------------------------------------------------------------- 2. ratings and the score
select pg_temp.rate(pg_temp.job('SC-00000' || g), 4, null, :d) from generate_series(1, 4) g \g /dev/null
-- Read as the Owner: people themselves see these for a month that is over (99_m9_review).
create temp table four as select pg_temp.card(:a_owner, :week || jsonb_build_object('staff_id', :a_field1)) as c;
select is(c ->> 'driver_ratings', '4', 'four ratings') from four;
select is(c -> 'driver_average', 'null'::jsonb, 'four: no average') from four;
select is(c -> 'score', 'null'::jsonb, 'no score') from four;
select is(c -> 'score_place', 'null'::jsonb, 'and no place') from four;
select pg_temp.rate(pg_temp.job('SC-000010'), 2, null, :d) \g /dev/null
create temp table five as select pg_temp.card(:a_owner, :week || jsonb_build_object('staff_id', :a_field1)) as c;
select is((c ->> 'driver_average')::numeric, 3.6, 'with the fifth there is an average') from five;
select is((c ->> 'score')::numeric, 86.0, 'score: most deliveries is 100, 3.6 of 5 is 72, half and half') from five;
select is((c ->> 'score_place')::int, 1, 'and a place') from five;
select is((c ->> 'score_of')::int, 1, 'among those with a score') from five;
select is((c ->> 'finished_place')::int, 1, 'the same number of orders is the same place') from five;
select is((pg_temp.card(:a_field2, :week) ->> 'finished_place')::int, 1, 'for both');
select is((c ->> 'finished_of')::int, 2, 'of two') from five;
-- five service ratings for the person who did the work, none of them the driver's
select pg_temp.did('SC-0001' || g, :a_branch_parent, :d, :a_cashier, :a_field1, array[:a_field2::uuid]) from generate_series(21, 25) g \g /dev/null
select pg_temp.rate(pg_temp.job('SC-0001' || g), null, case when g = 21 then 1 else 5 end, :d) from generate_series(21, 25) g \g /dev/null
select is((pg_temp.card(:a_owner, :week || jsonb_build_object('staff_id', :a_field2)) ->> 'average')::numeric, 4.2, 'average rating: the stars for the work');
select is((pg_temp.card(:a_owner, :week || jsonb_build_object('staff_id', :a_field1)) ->> 'average')::numeric, 3.6, 'and for a driver the stars for the driver');

-- the weights
select is(pg_temp.act(:a_manager, 'save_settings', '{"delivery_weight": 80, "leaderboard": false}', 'scorecard_action'), 'not_allowed', 'only the Owner sets the weights');
select is(pg_temp.act(:a_owner, 'save_settings', '{"delivery_weight": 101, "leaderboard": false}', 'scorecard_action'), 'weight_invalid', '0 to 100');
select is(pg_temp.act(:a_owner, 'save_settings', '{"delivery_weight": 25, "leaderboard": false}', 'scorecard_action'), 'ok', 'saved');
select is((select row(driver_delivery_weight_percent, driver_review_weight_percent)::text from public.scorecard_settings where tenant_id = :tenant_a), '(25,75)', 'they always add up to 100');
select is((pg_temp.card(:a_owner, :week || jsonb_build_object('staff_id', :a_field1)) ->> 'score')::numeric, 79.0, 'and the score follows');
select is((select row(driver_delivery_weight_percent, driver_review_weight_percent)::text from public.scorecard_settings where tenant_id = :tenant_b), '(50,50)', 'another company keeps its own');

-- ---------------------------------------------------------------- 3. who sees whose card
\set f1week 'jsonb_build_object(''period'', ''week'', ''on'', pg_temp.d(current_setting(''m9.d'')::int), ''staff_id'', ''d1c00000-0000-4000-8000-000000000006'')'
select ok(pg_temp.card(:a_owner, :f1week) is not null, 'the Owner sees a card of the team');
select ok(pg_temp.card(:a_manager, :f1week) is not null, 'the manager of the location too');
select is(pg_temp.read_as(:a_field2, format('select public.scorecard(%L::jsonb)', :f1week)), null, 'a colleague does not');
select is(pg_temp.read_as(:a_reception, format('select public.scorecard(%L::jsonb)', :f1week)), null, 'nor the desk');
select is(pg_temp.read_as(:b_owner, format('select public.scorecard(%L::jsonb)', :f1week)), null, 'nor another company');
select is(pg_temp.read_as(:a_field2, format('select public.scorecard_team(%L::jsonb)', :week)), null, 'no team list for staff');
create temp table team as select pg_temp.read_as(:a_owner, format('select public.scorecard_team(%L::jsonb)', :week || jsonb_build_object('branch_id', :a_branch_parent))) as v;
select is((select count(*) from team, jsonb_array_elements(v -> 'rows') r where r ->> 'staff_id' = :a_verifier), 0::bigint, 'people without work are left out');
select is((select (r ->> 'score')::numeric from team, jsonb_array_elements(v -> 'rows') r where r ->> 'staff_id' = :a_field1), 79.0, 'the list and the card say the same');
select pg_temp.off(:a_manager, :a_branch_parent, 'insights') \g /dev/null
select ok(pg_temp.card(:a_manager, :f1week) is null, 'reports switched off there for the manager: no card of others');
select ok(pg_temp.card(:a_manager, :week) is not null, 'their own stays');
delete from public.staff_module_exclusions where staff_id = :a_manager and area = 'insights';
select pg_temp.grant_key(:a_manager, 'insights.view_money_reports', false) \g /dev/null
\set recweek 'jsonb_build_object(''period'', ''week'', ''on'', pg_temp.d(current_setting(''m9.d'')::int), ''staff_id'', ''d1c00000-0000-4000-8000-000000000003'')'
select ok(not (pg_temp.card(:a_manager, :recweek) ? 'sales'), 'sales of others need View money reports');
select ok(not (pg_temp.card(:a_manager, :f1week) ? 'overdue_days'), 'overdue cash of others too');
select ok(pg_temp.card(:a_reception, :week) ? 'sales', 'their own sales show');
select pg_temp.off(:a_reception, :a_branch_parent, 'money') \g /dev/null
select ok(not (pg_temp.card(:a_reception, :week) ? 'sales'), 'unless Money is switched off for them there');
delete from public.rating_viewers where tenant_id = :tenant_a and staff_id = :a_manager;
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
create temp table blind as select pg_temp.card(:a_manager, :f1week) as c;
select ok(not (c ? 'driver_average' or c ? 'score' or c ? 'average' or c ? 'driver_ratings' or c ? 'score_place'), 'no ratings for this manager: no rating and no score') from blind;
select is((c ->> 'deliveries')::int, 9, 'the rest stays') from blind;
select ok(pg_temp.card(:a_field1, :week) ? 'score', 'and people still see their own');

-- ---------------------------------------------------------------- 4. the orders behind a number
select is((pg_temp.behind(:a_owner, :f1week || jsonb_build_object('measure', 'delivery', 'branch_id', :a_branch_parent)) ->> 'total')::int, 9, 'as many orders as the number says');
select is((pg_temp.behind(:a_field1, :week || jsonb_build_object('measure', 'delivery', 'branch_id', :a_branch_parent)) ->> 'hidden')::int, 0, 'a driver may open the orders they drove');
create temp table late as select pg_temp.behind(:a_owner, :week || jsonb_build_object('measure', 'sent', 'staff_id', :a_manager, 'branch_id', :a_branch_parent)) as v;
select is((select count(*) from late, jsonb_array_elements(v -> 'rows') r where (r ->> 'late')::boolean), 1::bigint, 'the late one is marked');
select is(pg_temp.behind(:a_field2, :f1week || jsonb_build_object('measure', 'delivery', 'branch_id', :a_branch_parent)), null, 'a colleague gets nothing');
select is(pg_temp.behind(:a_field1, :week || jsonb_build_object('measure', 'driver_rating', 'branch_id', :a_branch_parent)), null, 'which customer gave which stars stays with those who may see ratings');
select ok(pg_temp.behind(:a_owner, :f1week || jsonb_build_object('measure', 'driver_rating', 'branch_id', :a_branch_parent)) is not null, 'the Owner may');
select is(pg_temp.behind(:a_manager, :recweek || jsonb_build_object('measure', 'sale', 'branch_id', :a_branch_parent)), null, 'sales behind the number follow the same right');
select is((select sum((r ->> 'amount')::numeric) from jsonb_array_elements(pg_temp.behind(:a_owner, :recweek || jsonb_build_object('measure', 'sale', 'branch_id', :a_branch_parent)) -> 'rows') r), 100.00, 'and add up to it');
select pg_temp.grant_key(:a_verifier, 'insights.view_reports', true), pg_temp.grant_key(:a_verifier, 'jobs.view_queue', false) \g /dev/null
create temp table part as select pg_temp.behind(:a_verifier, :f1week || jsonb_build_object('measure', 'delivery', 'branch_id', :a_branch_parent)) as v;
select is(jsonb_array_length(v -> 'rows') + (v ->> 'hidden')::int, 9, 'a reader without the order board sees how many there are') from part;
select is(jsonb_array_length(v -> 'rows'), 0, 'and opens none') from part;

-- ---------------------------------------------------------------- 5. the leaderboard
\set board 'jsonb_build_object(''period'', ''week'', ''on'', pg_temp.d(current_setting(''m9.d'')::int), ''branch_id'', ''d1b00000-0000-4000-8000-000000000001'')'
select is(pg_temp.read_as(:a_owner, format('select public.leaderboard(%L::jsonb)', :board)), null, 'off: nothing, also for the Owner');
select is(pg_temp.read_as(:a_field1, format('select public.leaderboard(%L::jsonb)', :board)), null, 'and for staff');
select is((pg_temp.card(:a_field2, :week) ->> 'finished_place')::int, 1, 'but your own card still says your own place');
select is(pg_temp.act(:a_owner, 'save_settings', '{"delivery_weight": 50, "leaderboard": true}', 'scorecard_action'), 'ok', 'the Owner switches it on');
create temp table lb as select pg_temp.read_as(:a_field2, format('select public.leaderboard(%L::jsonb)', :board)) as v;
select is((select string_agg((r ->> 'place') || ' ' || (r ->> 'value'), ', ' order by n) from lb, jsonb_array_elements(v #> '{boards,finished}') with ordinality x(r, n)), '1 9, 1 9', 'orders finished: nine each, the same place');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.leaderboard(%L::jsonb)', :board)) #> '{boards,score}') r), 1::bigint, 'driver score, for who may see ratings: only with five ratings');
select is((select string_agg(distinct k, ' ' order by k) from lb, jsonb_each(v -> 'boards') b, jsonb_array_elements(b.value) r, jsonb_object_keys(r) k), 'is_me name place value', 'a name, a place and a number: no money, no customers, no ids');
select is((select string_agg(k, ' ' order by k) from lb, jsonb_object_keys(v -> 'boards') k), 'finished leads taken', 'three boards for staff, none about money or ratings');
select is((select count(*) from lb, jsonb_array_elements(v #> '{boards,finished}') r where (r ->> 'is_me')::boolean), 1::bigint, 'your own name is marked');
select is(pg_temp.read_as(:a_field1, format('select public.leaderboard(%L::jsonb)', :board || jsonb_build_object('branch_id', :b_branch))), null, 'not of another company');
select is((select jsonb_array_length(v -> 'branches') from lb), cardinality(array(select branch_id from public.staff_branches where staff_id = :a_field2 and is_active)), 'only the person''s own locations');
select pg_temp.did('SC-0002' || g, :a_branch_parent, :d, :a_reception, null, array[p.id]) from generate_series(10, 16) g
cross join lateral (select sp.id from public.staff_profiles sp where sp.tenant_id = :tenant_a order by sp.id offset g - 10 limit 1) p \g /dev/null
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_field2, format('select public.leaderboard(%L::jsonb)', :board)) #> '{boards,finished}') r), 5::bigint, 'five names at most');
set constraints all immediate;
alter table public.staff_profiles disable trigger user;
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_field1;
alter table public.staff_profiles enable trigger user;
select ok(not (pg_temp.read_as(:a_field2, format('select public.leaderboard(%L::jsonb)', :board)) -> 'boards')::text like '%' || (select full_name from public.staff_profiles where id = :a_field1) || '%', 'who left is not on it');

-- ---------------------------------------------------------------- 6. the report, and the plan
create temp table rep as select pg_temp.report(:a_owner, 'scorecard', jsonb_build_object('branch_id', :a_branch_parent, 'from', pg_temp.d(:d + 2), 'to', pg_temp.d(:d - 4))) as v;
select is((v -> 'totals' ->> 'deliveries')::int, 11, 'the report adds up the same deliveries') from rep;
select is((v -> 'totals' ->> 'sales')::numeric, 140.00, 'and the same sales') from rep;
select ok(not (pg_temp.report(:a_manager, 'scorecard', jsonb_build_object('branch_id', :a_branch_parent)) -> 'totals' ? 'sales'), 'money columns need View money reports');
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_a, 'insights', 'off', 'test')
on conflict (tenant_id, module_key) do update set override_state = 'off';
select is(pg_temp.read_as(:a_field2, format('select public.scorecard(%L::jsonb)', :week)), null, 'no scorecards while Insights is not in the plan');
select is(pg_temp.read_as(:a_field2, format('select public.leaderboard(%L::jsonb)', :board)), null, 'and no leaderboard');

select * from finish();
rollback;
