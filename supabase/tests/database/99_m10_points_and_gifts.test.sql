-- M10: the reminder before points end (Phase 3 section 4.2, DL-6418) and the vouchers a customer was given
-- (sections 7 and 8.3, DL-6419).
begin;
\ir _fixtures.psql

select no_plan();
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_session uuid := gen_random_uuid(); v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.points_action(v_session, '198.51.100.88'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), v_state);
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

select app.tenant_today(:tenant_a) as today \gset
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;
create temp table c (k text primary key, id uuid);
grant select on c to authenticated;
with made as (
  insert into public.customers (tenant_id, name, mobile, source) values
    (:tenant_a, 'Points First', '+919811106401', 'phone'), (:tenant_a, 'Points Later', '+919811106402', 'phone'),
    (:tenant_a, 'Points Safe', '+919811106403', 'phone'), (:tenant_a, 'Points Silent', null, 'phone'),
    (:tenant_a, 'Points Spent', '+919811106405', 'phone')
  returning id, name)
insert into c select split_part(name, ' ', 2), id from made;
create function pg_temp.pts(p_k text, p_points numeric, p_on date) returns uuid language sql as $$
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date, request_key)
  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', id, 'correction_plus', p_points, p_on, 'Test', app.tenant_today('d1000000-0000-4000-8000-000000000000'), gen_random_uuid()
  from c where k = p_k returning id $$;
select pg_temp.pts('First', 1200, :'today'::date), pg_temp.pts('First', 50.50, :'today'::date + 7), pg_temp.pts('First', 900, :'today'::date + 8),
       pg_temp.pts('Later', 40, :'today'::date + 3), pg_temp.pts('Safe', 70, :'today'::date + 8), pg_temp.pts('Safe', 70, null),
       pg_temp.pts('Silent', 10, :'today'::date + 5);
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, reason, business_date, request_key)
select :tenant_a, :a_branch_parent, (select id from c where k = 'Spent'), 'correction_minus', 30, pg_temp.pts('Spent', 30, :'today'::date + 2), 'Test', :'today'::date, gen_random_uuid();

-- ================================================================ who is about to lose points
create temp table list as select pg_temp.read_as(:a_reception, 'select public.points_expiring()') as l;
create function pg_temp.of(p_name text) returns jsonb language sql as $$
  select x from list, jsonb_array_elements(l -> 'customers') x where x ->> 'name' = p_name $$;
select is((select string_agg(x ->> 'name', ', ' order by n) from list, jsonb_array_elements(l -> 'customers') with ordinality t(x, n) where x ->> 'name' like 'Points %'),
  'Points First, Points Later, Points Silent', 'everybody who loses points in 7 days, the first to lose them first');
select is((select (l ->> 'total')::integer - jsonb_array_length(l -> 'customers') from list), 0, 'with how many there are');
select is((pg_temp.of('Points First') ->> 'points')::numeric, 1250.50, 'what ends today and on the seventh day counts, the eighth day does not');
select is(pg_temp.of('Points First') ->> 'on', :'today', 'with the first day');
select is(pg_temp.of('Points First') ->> 'number', '919811106401', 'and the number for WhatsApp');
select is(pg_temp.of('Points First') -> 'text', 'null'::jsonb, 'without a template the screen uses its own words');
select is(pg_temp.of('Points Silent') -> 'number', 'null'::jsonb, 'a customer without a mobile number is there, with nothing to send');
select is(pg_temp.read_as(:a_field1, 'select public.points_expiring()'), null, 'a field person gets no list');
select is(pg_temp.read_as(:b_owner, 'select public.points_expiring()') -> 'customers' @> '[{"name": "Points First"}]', false, 'nor does another company get these');
select ok(not has_function_privilege('anon', 'public.points_expiring()', 'execute'), 'nor somebody who is not signed in');

-- ================================================================ the company's own words
select throws_ok(format($$insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text) values (%L, %L, 'P0', 'points_expiring', 'Order {job number}')$$, :tenant_a, :ws_pd),
  '23514', null, 'a placeholder of an order is refused in this message');
select throws_ok(format($$insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text) values (%L, %L, 'P0', 'custom', 'You have {points}')$$, :tenant_a, :ws_pd),
  '23514', null, 'and its own placeholders are refused in the others');
insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
values (:tenant_a, :ws_ls, 'Points end', 'points_expiring', 'Hello {customer name}, {points} points end on {expiry date}. {branch trade name}');
select throws_ok($$update public.message_templates set when_used = 'custom' where name = 'Points end'$$, '23514', null,
  'also when only the kind of the message changes');
update list set l = pg_temp.read_as(:a_reception, 'select public.points_expiring()');
select is(pg_temp.of('Points First') ->> 'text',
  'Hello Points First, 1,250.50 points end on ' || app.fmt_date(:'today'::date, app.regional_for(:tenant_a)) || '. '
    || (select trade_name from public.branches where tenant_id = :tenant_a and is_active order by created_at, id limit 1),
  'the template is filled in');
select alike(pg_temp.of('Points Later') ->> 'text', '%, 40 points end on %', 'whole points without decimals');
select is((select count(*)::integer from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.messaging_job_panel(%L)', (select id from public.jobs where job_number = 'PD-900002'))) -> 'templates') x
           where x ->> 'when_used' = 'points_expiring'), 0, 'an order does not offer this message');

-- A customer entered without a name is called by the company's own word, as in every other message.
savepoint unnamed;
with made as (insert into public.customers (tenant_id, name, mobile, source, is_name_pending) values (:tenant_a, 'New Customer', '+919811106409', 'phone', true) returning id)
insert into c select 'Unnamed', id from made;
select pg_temp.pts('Unnamed', 15, :'today'::date + 1);
update list set l = pg_temp.read_as(:a_reception, 'select public.points_expiring()');
select alike(pg_temp.of('New Customer') ->> 'text', 'Hello ' || app.customer_word(:tenant_a) || ', 15 points end on %', 'without a name: the company''s own word');
rollback to savepoint unnamed;

-- ================================================================ do not contact (DL-6428)
savepoint quiet;
with t as (insert into public.flag_types (tenant_id, name, stops_contact) values (:tenant_a, 'Leave alone', true) returning id)
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) select :tenant_a, (select id from c where k = 'First'), t.id, :a_owner from t;
update list set l = pg_temp.read_as(:a_reception, 'select public.points_expiring()');
select is((select string_agg(x ->> 'name', ', ' order by n) from list, jsonb_array_elements(l -> 'customers') with ordinality t(x, n) where x ->> 'name' like 'Points %'),
  'Points Later, Points Silent', 'who asked not to be contacted is not on the list of reminders');
select is((select (l ->> 'total')::integer - jsonb_array_length(l -> 'customers') from list), 0, 'nor counted');
create temp table q as select pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', (select id from c where k = 'First'))) -> 'expiring' as e;
select is(concat_ws(' ', e ->> 'points', e ->> 'no_contact', coalesce(e ->> 'number', '-'), coalesce(e ->> 'text', '-')), '1250.50 true - -', 'the customer''s page still says what ends, with no message to send') from q;
select is(pg_temp.door(:a_reception, 'note_reminder', jsonb_build_object('customer_id', (select id from c where k = 'First'))), 'no_contact', 'and no reminder is noted');
update public.customer_flags set removed_at = now(), removed_by = :a_owner, remove_reason = 'Said yes again' where customer_id = (select id from c where k = 'First') and removed_at is null;
select is((pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', (select id from c where k = 'First'))) -> 'expiring' ->> 'no_contact')::boolean, false, 'until the flag is taken off');
rollback to savepoint quiet;

-- ================================================================ a reminder is noted
select is(pg_temp.of('Points First') -> 'reminded_at', 'null'::jsonb, 'nobody was reminded yet');
select is(pg_temp.door(:a_reception, 'note_reminder', jsonb_build_object('customer_id', (select id from c where k = 'First'))), 'ok', 'a person opens the reminder');
update list set l = pg_temp.read_as(:a_owner, 'select public.points_expiring()');
select ok((pg_temp.of('Points First') ->> 'reminded_at') is not null and (pg_temp.of('Points First') ->> 'reminded_by') is not null, 'everybody then sees when and by whom');
select is((select new_values ->> 'points' from public.activity_log where action = 'loyalty.points.reminded'), '1250.50', 'it is in the activity log');
select is(pg_temp.door(:a_reception, 'note_reminder', jsonb_build_object('customer_id', (select id from c where k = 'Safe'))), 'nothing_expires', 'not when nothing ends');
select is(pg_temp.door(:a_field1, 'note_reminder', jsonb_build_object('customer_id', (select id from c where k = 'First'))), 'not_allowed', 'not by a field person');
select isnt(pg_temp.door(:b_owner, 'note_reminder', jsonb_build_object('customer_id', (select id from c where k = 'First'))), 'ok', 'not by another company');
select is(pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', (select id from c where k = 'First'))) -> 'expiring' ->> 'points', '1250.50', 'the customer''s page says the same');
select is(pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', (select id from c where k = 'Safe'))) -> 'expiring', 'null'::jsonb, 'and nothing when nothing ends');

-- ================================================================ vouchers that were given
create temp table v (k text primary key, id uuid);
with made as (
  insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, code, valid_from, valid_to, per_customer_limit, apply_role_ids, is_active, audience)
  select :tenant_a, n, 'flat_off', 50, array[:ws_pd]::uuid[], (select array_agg(id) from public.branches where tenant_id = :tenant_a), case when code is null then 'staff_picks' else 'code' end, code,
         now() - interval '10 days', ends, lim, (select array_agg(id) from public.roles where tenant_id = :tenant_a), act, aud
  from (values ('Late 50', 'LATE50', now() + interval '20 days', 1, true, 'everyone'), ('Twice', null, now() + interval '10 days', null, true, 'everyone'),
               ('Gone', null, now() - interval '1 minute', null, true, 'everyone'), ('Off', null, now() + interval '9 days', null, false, 'everyone'),
               ('Vip', null, now() + interval '9 days', null, true, 'vip')) x(n, code, ends, lim, act, aud)
  returning id, name)
insert into v select name, id from made;
create temp table o (n integer primary key, id uuid);
grant select on o to authenticated;
with made as (
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, needs_text, requested_on, stage_id, completed_at, created_by, first_entry_by)
  select :tenant_a, :a_branch_parent, case when n = 6 then :ws_ls::uuid else :ws_pd::uuid end, 'PD-98800' || n, (select id from c where k = 'Later'), 'phone', 'Gift', :'today'::date,
         (select s.id from public.workspace_stages s where s.workspace_id = case when n = 6 then :ws_ls::uuid else :ws_pd::uuid end and s.tag = case when n >= 5 then 'new' else 'completed' end limit 1),
         case when n < 5 then now() - interval '2 days' end, :a_reception, :a_reception
  from generate_series(1, 6) n returning id, job_number)
insert into o select right(job_number, 1)::integer, id from made;
insert into public.compensations (tenant_id, branch_id, job_id, customer_id, kind, voucher_id, late_minutes, status, decided_at)
select :tenant_a, :a_branch_parent, o.id, (select id from c where k = 'Later'), 'voucher', v.id, 10, st, case when st <> 'suggested' then now() - interval '1 day' end
from (values (1, 'Late 50', 'given'), (2, 'Twice', 'given'), (3, 'Twice', 'given'), (4, 'Twice', 'suggested')) g(n, k, st)
join o on o.n = g.n join v on v.k = g.k;
create function pg_temp.gifts(p_sql text) returns text language sql as $$
  select coalesce(string_agg((x ->> 'name') || coalesce(' ' || (x ->> 'code'), '') || ' ' || (x ->> 'reason') || ' ' || (x ->> 'job_number'), ', ' order by n), '')
  from jsonb_array_elements(pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', p_sql)) with ordinality t(x, n) $$;
create function pg_temp.on_page() returns text language sql as $$ select pg_temp.gifts(format('select public.customer_gifts(%L)', (select id from c where k = 'Later'))) $$;
create function pg_temp.on_order(p_n integer) returns text language sql as $$ select pg_temp.gifts(format('select public.vouchers_for_job(%L) -> ''gifts''', (select id from o where n = p_n))) $$;
select alike(pg_temp.on_page(), 'Twice late PD-98800_, Twice late PD-98800_, Late 50 LATE50 late PD-988001', 'what the customer was given, with the code; a suggestion is not a gift yet');
savepoint quiet;
with t as (insert into public.flag_types (tenant_id, name, stops_contact) values (:tenant_a, 'Leave alone', true) returning id)
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) select :tenant_a, (select id from c where k = 'Later'), t.id, :a_owner from t;
select is((select string_agg(distinct x ->> 'no_contact', ',') from jsonb_array_elements(pg_temp.read_as(:a_reception, format('select public.customer_gifts(%L)', (select id from c where k = 'Later')))) x), 'true', 'a gift says when the customer is not to be told');
rollback to savepoint quiet;
select is((select string_agg(distinct x ->> 'no_contact', ',') from jsonb_array_elements(pg_temp.read_as(:a_reception, format('select public.customer_gifts(%L)', (select id from c where k = 'Later')))) x), 'false', 'and when nothing stands in the way');
select alike(pg_temp.on_order(5), 'Twice late%Late 50 LATE50 late PD-988001', 'the next order says so');
select is(pg_temp.on_order(6), '', 'not an order of work the voucher is not for');
select is(pg_temp.on_order(1), 'Late 50 LATE50 late PD-988001', 'the finished order says what it gave');
-- One of the two is used: one is left. The voucher with one use for each customer is gone after it.
select set_config('app.voucher_writer', 'on', true);
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by)
select :tenant_a, :a_branch_parent, v.id, (select id from o where n = 5), (select id from c where k = 'Later'), 'use', 50, gen_random_uuid(), :a_reception from v where k = 'Twice';
select set_config('app.voucher_writer', '', true);
select alike(pg_temp.on_page(), 'Twice late PD-98800_, Late 50 LATE50 late PD-988001', 'one use takes one away');
update public.vouchers set is_active = false where id = (select id from v where k = 'Twice');
select is(pg_temp.on_page(), 'Late 50 LATE50 late PD-988001', 'a voucher that is switched off is not promised');
select is(pg_temp.read_as(:a_field1, format('select public.customer_gifts(%L)', (select id from c where k = 'Later'))), null, 'a field person does not see it');
select is(pg_temp.read_as(:b_owner, format('select public.customer_gifts(%L)', (select id from c where k = 'Later'))), null, 'nor another company');
select ok(not has_function_privilege('anon', 'public.customer_gifts(uuid)', 'execute'), 'nor somebody who is not signed in');

-- The welcome reward, as long as its sale counts.
insert into public.referrals (tenant_id, branch_id, new_customer_id, referrer_customer_id, first_job_id)
values (:tenant_a, :a_branch_parent, (select id from c where k = 'Later'), (select id from c where k = 'First'), (select id from o where n = 2));
update public.loyalty_settings set new_customer_reward = 'voucher', new_customer_voucher_id = (select id from v where k = 'Late 50') where tenant_id = :tenant_a;
delete from o where n = 0;
update public.compensations set status = status where false;
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, id, id, 'invoice', 'INV-G2', 400, :'today'::date, gen_random_uuid(), :a_reception from o where n = 2;
update public.referrals set status = 'rewarded', rewarded_at = now(), rewarded_job_id = (select id from o where n = 2) where new_customer_id = (select id from c where k = 'Later') and status = 'waiting';
select is(pg_temp.on_page(), 'Late 50 LATE50 late PD-988001, Late 50 LATE50 referral PD-988002', 'the welcome reward is there too');

-- With Loyalty off nothing of it shows.
update public.tenant_module_overrides set override_state = 'off' where tenant_id = :tenant_a and module_key = 'loyalty';
insert into public.tenant_module_overrides (tenant_id, module_key, override_state) values (:tenant_a, 'loyalty', 'off') on conflict do nothing;
select is(pg_temp.read_as(:a_owner, 'select public.points_expiring()'), null, 'with Loyalty off there is no list');
select is(pg_temp.read_as(:a_owner, format('select public.customer_gifts(%L)', (select id from c where k = 'Later'))), null, 'and no gift');

select * from finish();
rollback;
