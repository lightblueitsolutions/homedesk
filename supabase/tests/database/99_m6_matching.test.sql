-- M6, bill matching (Phase 2 section 11.4): the billing software's bills compared with HomeDesk's, by
-- number, inside one location and period. Every made-up bill is more than a year old, so nothing from
-- the seeds is in the period.
begin;
\ir _fixtures.psql
select no_plan();

\set ws '''d1a00000-0000-4000-8000-000000000001'''
\set customer '''d1d00000-0000-4000-8000-000000000001'''
create function pg_temp.day(p int) returns date language sql as $$
  select app.tenant_today('d1000000-0000-4000-8000-000000000000') - 400 - p $$;

-- One made-up order with one bill.
create function pg_temp.bill(p_order text, p_number text, p_amount numeric, p_day int, p_branch uuid default 'd1b00000-0000-4000-8000-000000000001',
                             p_cancelled boolean default false) returns uuid
language plpgsql as $$
declare v_job uuid; v_row uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                           stage_id, cancelled_at, cancelled_by, cancel_reason, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', p_branch, 'd1a00000-0000-4000-8000-000000000001', p_order,
          'd1d00000-0000-4000-8000-000000000001', 'phone', pg_temp.day(p_day), 'Matching test',
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001'
             and tag = case when p_cancelled then 'cancelled' else 'new' end limit 1),
          case when p_cancelled then now() end, case when p_cancelled then 'd1c00000-0000-4000-8000-000000000002'::uuid end,
          case when p_cancelled then 'customer_cancelled' end,
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v_job;
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
  values ('d1000000-0000-4000-8000-000000000000', p_branch, v_job, v_job, 'invoice', p_number, p_amount, pg_temp.day(p_day),
          gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003')
  returning id into v_row;
  return v_row;
end;
$$;
-- A correction, made today: a later correction still belongs to the bill it corrects.
create function pg_temp.correct(p_row uuid, p_amount numeric) returns void language sql as $$
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason, business_date, request_key, created_by)
  select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', p_amount, r.id, 'Typed wrong',
         app.tenant_today(r.tenant_id), gen_random_uuid(), r.created_by from public.invoice_rows r where r.id = p_row $$;

select pg_temp.correct(pg_temp.bill('PD-960001', 'INV 101', 1000, 5), -100);
select pg_temp.bill('PD-960002', 'INV-102', 700, 5);
select pg_temp.bill('PD-960003', 'INV-103', 500, 5);
select pg_temp.bill('PD-960004', 'inv-103', 250, 4);
select pg_temp.bill('PD-960005', 'INV-104', 300, 4);
select pg_temp.correct(pg_temp.bill('PD-960006', 'INV-105', 400, 4), -400);
select pg_temp.bill('PD-960007', '0012', 60, 3);
select pg_temp.bill('PD-960008', 'INV-106', 80, 3, p_cancelled => true);
select pg_temp.bill('PD-960009', 'INV-107', 90, 30);
select pg_temp.bill('PD-960010', 'INV-108', 110, 3, :a_branch_child);
select pg_temp.bill('PD-960011', 'INV-109', 120, 3);
select pg_temp.bill('PD-960012', 'INV-110', 130, 3);

-- The server-only door: the answer, or {"error": rule key}.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.reconciliation_action(v_session, '198.51.100.60'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    v := jsonb_build_object('error', coalesce(nullif(v_hint, ''), v_state));
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v;
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.args(p_rows jsonb, p_extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from', pg_temp.day(20), 'to', pg_temp.day(1),
                            'file_name', 'bills.csv', 'column_map', '{"number": "Bill No", "amount": "Net", "date": "Bill Date"}'::jsonb,
                            'rows', p_rows) || p_extra $$;

create temp table before_after (moment text, table_name text, fingerprint text);
create function pg_temp.fingerprint(p_moment text) returns void language plpgsql as $$
declare t text;
begin
  for t in select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
             and c.relname not in ('reconciliation_uploads', 'reconciliation_rows', 'activity_log') loop
    execute format('insert into before_after select %L, %L, md5(coalesce(string_agg(x::text, ''|'' order by x::text), '''')) from public.%I x', p_moment, t, t);
  end loop;
end $$;

-- ---------------------------------------------------------------- 1. the comparison
create temp table file_rows as select jsonb_build_array(
  jsonb_build_array(2, ' inv101 ', '900', pg_temp.day(5)),
  jsonb_build_array(3, 'INV-102', '710.00', pg_temp.day(5)),
  jsonb_build_array(4, 'INV-103', '750', pg_temp.day(4)),
  jsonb_build_array(5, 'INV-107', '90', pg_temp.day(3)),
  jsonb_build_array(6, 'INV-108', '110', pg_temp.day(3)),
  jsonb_build_array(7, '12', '60', pg_temp.day(3)),
  jsonb_build_array(8, 'INV-109', '120', pg_temp.day(3)),
  jsonb_build_array(9, 'inv-109', '125', pg_temp.day(3)),
  jsonb_build_array(10, 'INV-110', null, pg_temp.day(3)),
  jsonb_build_array(11, null, '5000', pg_temp.day(3)),
  jsonb_build_array(12, 'INV-999', '-50', pg_temp.day(3)),
  jsonb_build_array(13, 'INV-888', '10', pg_temp.day(60)),
  jsonb_build_array(14, '=1+1', '5', pg_temp.day(3))) as rows;

select pg_temp.fingerprint('before');
create temp table run as select pg_temp.door(:a_cashier, 'compare', pg_temp.args(rows)) as answer from file_rows;
select pg_temp.fingerprint('after');
select ok((select answer ? 'id' from run), 'a cashier compares a file: ' || (select answer::text from run));
create temp table up as select u.* from public.reconciliation_uploads u, run where u.id = (run.answer ->> 'id')::uuid;
create function pg_temp.line(p_result text) returns text language sql as $$
  select string_agg(coalesce(invoice_number, '(none)') || '=' || coalesce(billing_amount::text, '-') || '/' || coalesce(homedesk_amount::text, '-'), ' ' order by coalesce(file_row_number, 0), invoice_number)
  from public.reconciliation_rows where upload_id = (select id from up) and result = p_result $$;

select is(pg_temp.line('matched'), 'inv101=900.00/900.00 INV-103=750.00/750.00',
  'spaces and letter case do not matter, a later correction counts, and one number on two orders is added up');
select is(pg_temp.line('amount_differs'), 'INV-102=710.00/700.00', 'a different amount is named with both amounts');
select is(pg_temp.line('billing_only'), 'INV-107=90.00/- INV-108=110.00/- 12=60.00/- INV-999=-50.00/- =1+1=5.00/-', 'bills HomeDesk does not have here');
select is(pg_temp.line('homedesk_only'), '0012=-/60.00 INV-104=-/300.00 INV-106=-/80.00', 'bills the file does not have');
select is(pg_temp.line('duplicate'), 'INV-109=245.00/120.00', 'the same number twice in the file is one problem, not a guess');
select is((select file_lines from public.reconciliation_rows where upload_id = (select id from up) and result = 'duplicate'), array[8, 9], 'with both lines of the file');
select is(pg_temp.line('unreadable'), 'INV-110=-/130.00 (none)=5000.00/-', 'a line without a number or a readable amount is shown, never skipped');
select is((select problem from public.reconciliation_rows where upload_id = (select id from up) and result = 'unreadable' and file_row_number = 10), 'amount_unreadable', 'and says why: the amount');
select is((select problem from public.reconciliation_rows where upload_id = (select id from up) and result = 'unreadable' and file_row_number = 11), 'number_missing', 'and says why: no number');

select is((select jsonb_agg(o ->> 'number' order by o ->> 'number') from public.reconciliation_rows r, jsonb_array_elements(r.orders) o
           where r.upload_id = (select id from up) and r.invoice_number = 'INV-103'), '["PD-960003", "PD-960004"]', 'the orders behind one number are listed');
select is((select orders -> 0 ->> 'cancelled' from public.reconciliation_rows where upload_id = (select id from up) and homedesk_number = 'INV-106'), 'true', 'a cancelled order is marked');
select is((select homedesk_number from public.reconciliation_rows where upload_id = (select id from up) and invoice_number = 'inv101'), 'INV 101', 'both ways of writing the number are kept');
select is((select hint || ' ' || hint_value from public.reconciliation_rows where upload_id = (select id from up) and invoice_number = 'INV-107'),
  'other_date ' || pg_temp.day(30), 'a bill HomeDesk has on another date says so');
select is((select hint || coalesce(hint_value, '') from public.reconciliation_rows where upload_id = (select id from up) and invoice_number = '12'),
  'leading_zeros0012', '12 and 0012 are not the same bill, and the page says how close they are');

select is((select format('%s %s %s %s %s %s', matched_count, amount_differs_count, billing_only_count, homedesk_only_count, duplicate_count, unreadable_count) from up),
  '2 1 5 3 1 2', 'the counts');
select is((select format('%s %s/%s %s %s %s', matched_total, differs_billing_total, differs_homedesk_total, billing_only_total, homedesk_only_total, duplicate_total) from up),
  '1650.00 710.00/700.00 215.00 440.00 245.00', 'the totals');
select is((select format('%s %s %s', row_count, outside_count, withdrawn_count) from up), '13 1 1',
  'lines outside the dates, and bills corrected to nothing, are left out and counted');
select is((select count(*)::int from public.reconciliation_rows where upload_id = (select id from up)), 14, 'every result is one row');
select is((select matched_count + amount_differs_count + billing_only_count + homedesk_only_count + duplicate_count + unreadable_count from up), 14, 'the counts add up to the rows');

-- ---------------------------------------------------------------- 2. it changes nothing
select is_empty($$select b.table_name from before_after b join before_after a using (table_name)
  where b.moment = 'before' and a.moment = 'after' and a.fingerprint <> b.fingerprint$$, 'matching changes no order, bill, payment or any other record');
select cmp_ok((select count(*)::int from before_after where moment = 'after'), '>', 130, 'and that was every table');
select ok(exists (select 1 from public.activity_log where action like 'insights.reconciliation_upload%' and record_id = (select id from up) and actor_user_id = :a_cashier),
  'the audit trail says who matched');

-- ---------------------------------------------------------------- 3. who may
select is(pg_temp.door(:a_reception, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ->> 'error', 'not_allowed', 'the front desk may not');
select is(pg_temp.door(:a_field1, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ->> 'error', 'not_allowed', 'field staff may not');
select is(pg_temp.door(:b_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ->> 'error', 'not_allowed', 'another company may not use this location');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', jsonb_build_object('branch_id', :b_branch))) ->> 'error', 'not_allowed', 'nor this company another one''s');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', '{"branch_id": null}')) ->> 'error', 'not_allowed', 'a location is always chosen');
select ok(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ? 'id', 'the Owner may');
select ok(pg_temp.door(:a_manager, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ? 'id', 'a branch manager may');
select ok(not has_function_privilege('authenticated', 'public.reconciliation_action(uuid, inet, text, jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.reconciliation_action(uuid, inet, text, jsonb)', 'execute'), 'only the server may call it');

-- A location the person does not work at.
update public.staff_profiles set updated_at = now() where id = :a_cashier;
select is((select app.branch_ids_with('insights.reconciliation_upload') from (select pg_temp.login_as(:a_cashier)) x) @> array[:a_branch_child::uuid], false, 'the cashier does not work at the second location');
select is(pg_temp.door(:a_cashier, 'compare', pg_temp.args('[[2, "INV-108", "110", null]]', jsonb_build_object('branch_id', :a_branch_child))) ->> 'error', 'not_allowed', 'so may not match there');
select is(pg_temp.door(:a_cashier, 'compare', pg_temp.args('[[2, "INV-108", "110", null]]')) ? 'id', true, 'but may match at the first');
create temp table child as select pg_temp.door(:a_cashier, 'compare', pg_temp.args(r)) ->> 'id' as cashier, pg_temp.door(:a_owner, 'compare', pg_temp.args(r)) ->> 'id' as owner
from (select jsonb_build_array(jsonb_build_array(2, 'INV-108', '110', pg_temp.day(3))) as r) x;
select is((select result || coalesce(hint, '') from public.reconciliation_rows where upload_id = (select cashier::uuid from child) and result = 'billing_only'), 'billing_only', 'and is not told what another location has');
select is((select hint from public.reconciliation_rows where upload_id = (select owner::uuid from child) and result = 'billing_only'), 'other_location', 'the Owner, who sees both, is told');

-- Reading back.
select is(pg_temp.read_as(:a_manager, format('select to_jsonb(count(*)) from public.reconciliation_rows where upload_id = %L', (select id from up)))::int, 14, 'a colleague with the right at that location sees the result');
select is(pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.reconciliation_uploads where id = %L', (select id from up)))::int, 0, 'the front desk does not');
select is(pg_temp.read_as(:b_owner, format('select to_jsonb(count(*)) from public.reconciliation_rows where upload_id = %L', (select id from up)))::int, 0, 'another company does not');
create temp table taken as select * from public.role_permissions where permission_key = 'insights.reconciliation_upload' and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
delete from public.role_permissions where permission_key = 'insights.reconciliation_upload' and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
select is(pg_temp.read_as(:a_cashier, format('select to_jsonb(count(*)) from public.reconciliation_uploads where id = %L', (select id from up)))::int, 0, 'who lost the right no longer sees their own old results');
insert into public.role_permissions select * from taken;

-- ---------------------------------------------------------------- 4. the columns are remembered
create function pg_temp.columns_of(p_user uuid, p_branch uuid) returns text language sql as
$$ select e ->> 'columns' from jsonb_array_elements(pg_temp.read_as(p_user, 'select public.reconciliation_places()')::jsonb) e where e ->> 'id' = p_branch::text $$;
select is(pg_temp.columns_of(:a_manager, :a_branch_parent), '{"date": "Bill Date", "amount": "Net", "number": "Bill No"}', 'the last match of this location');
select is(pg_temp.columns_of(:a_owner, :a_branch_child), '{"date": "Bill Date", "amount": "Net", "number": "Bill No"}', 'a location without one starts from the company''s last');
select ok(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', jsonb_build_object('branch_id', :a_branch_child, 'column_map', '{"number": "No", "amount": "Total"}'::jsonb))) ? 'id', 'the second location uses other columns');
select is(pg_temp.columns_of(:a_owner, :a_branch_child), '{"amount": "Total", "number": "No"}', 'and keeps them');
select is(pg_temp.columns_of(:a_owner, :a_branch_parent), '{"date": "Bill Date", "amount": "Net", "number": "Bill No"}', 'the first location keeps its own');
select is((select count(*)::int from jsonb_array_elements(pg_temp.read_as(:a_cashier, 'select public.reconciliation_places()')::jsonb)), 1, 'a Cashier is offered only their own location');
select is(pg_temp.read_as(:a_reception, 'select public.reconciliation_places()'), '[]', 'who may not match is offered none');
select is(pg_temp.columns_of(:b_owner, :a_branch_parent), null, 'nor another company');

-- ---------------------------------------------------------------- 4b. earlier results
create function pg_temp.earlier(p_user uuid, p_call text) returns jsonb language sql as
$$ select pg_temp.read_as(p_user, 'select public.reconciliation_history(' || p_call || ')')::jsonb $$;
select is((pg_temp.earlier(:a_owner, '') ->> 'total')::int, (select count(*)::int from public.reconciliation_uploads where tenant_id = :tenant_a), 'the Owner sees every result of the company');
select is(pg_temp.earlier(:a_owner, '') -> 'items' -> 0 ->> 'id', (select id::text from public.reconciliation_uploads where tenant_id = :tenant_a order by created_at desc, id limit 1), 'the newest first');
select is(jsonb_array_length(pg_temp.earlier(:a_owner, 'null, 2, 1') -> 'items'), 2, 'a page at a time');
select is((pg_temp.earlier(:a_owner, 'null, 2, 1') ->> 'total')::int, (pg_temp.earlier(:a_owner, '') ->> 'total')::int, 'with the whole number of them');
select ok((select count(*) > 1 and bool_and(e ->> 'branch_id' = :a_branch_parent) from jsonb_array_elements(pg_temp.earlier(:a_cashier, '') -> 'items') e), 'a Cashier sees only their location''s');
select is((select count(*)::int from jsonb_array_elements(pg_temp.earlier(:a_cashier, '') -> 'items') e where e ->> 'made_by' is null or e ->> 'branch_name' is null), 0, 'each with who made it and where');
select is((select pg_temp.earlier(:a_owner, quote_literal(id)) -> 'items' -> 0 ->> 'file_name' from public.reconciliation_uploads where tenant_id = :tenant_a and branch_id = :a_branch_child limit 1),
          (select file_name from public.reconciliation_uploads where tenant_id = :tenant_a and branch_id = :a_branch_child limit 1), 'one result by its own address');
select is((select pg_temp.earlier(:a_cashier, quote_literal(id)) from public.reconciliation_uploads where tenant_id = :tenant_a and branch_id = :a_branch_child limit 1), '{"total": 0, "items": []}', 'not one of another location');
select is((select string_agg(distinct e ->> 'branch_name', ',') from jsonb_array_elements(pg_temp.earlier(:b_owner, '') -> 'items') e), 'Test Branch', 'the other company sees its own and nothing else');
select is(pg_temp.earlier(:a_reception, ''), '{"total": 0, "items": []}', 'nor without the right');

-- ---------------------------------------------------------------- 5. what is refused, and what the server does not trust
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[]')) ->> 'error', 'file_empty', 'an empty file');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('{"a": 1}')) ->> 'error', 'value_invalid', 'rows that are not a list');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[7]')) ->> 'error', 'value_invalid', 'a row that is not a row');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[["x", "X", "1", null]]')) ->> 'error', 'value_invalid', 'a line number that is not one');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args((select jsonb_agg(jsonb_build_array(i, 'N' || i, '1', null)) from generate_series(1, 20001) i))) ->> 'error', 'too_many_rows', 'more than 20,000 lines');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', jsonb_build_object('from', pg_temp.day(1), 'to', pg_temp.day(2)))) ->> 'error', 'dates_invalid', 'dates the wrong way round');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', '{"from": "2026-02-31"}')) ->> 'error', 'dates_invalid', 'a day that does not exist');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', jsonb_build_object('from', pg_temp.day(400)))) ->> 'error', 'period_too_long', 'more than a year');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', '{"file_name": " "}')) ->> 'error', 'value_invalid', 'no file name');
select is(pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "X", "1", null]]', '{"column_map": {"number": "A"}}')) ->> 'error', 'value_invalid', 'no amount column');
select is(pg_temp.door(:a_owner, 'nonsense', '{}') ->> 'error', 'value_invalid', 'an unknown step');
create temp table odd as select pg_temp.door(:a_owner, 'compare', pg_temp.args(jsonb_build_array(
  jsonb_build_array(2, repeat('9', 61), '1', pg_temp.day(3)), jsonb_build_array(3, 'A1', '1.234', pg_temp.day(3)), jsonb_build_array(4, 'A2', '1e5', pg_temp.day(3)),
  jsonb_build_array(5, 'A3', '99999999999999', pg_temp.day(3)), jsonb_build_array(6, 'A4', '5', '2026-02-31'), jsonb_build_array(7, 'A5', '5', null), jsonb_build_array(8, E'A\n6', '5', pg_temp.day(3))))) as answer;
select is((select string_agg(problem, ' ' order by file_row_number) from public.reconciliation_rows where upload_id = (select (answer ->> 'id')::uuid from odd) and result = 'unreadable'),
  'number_unreadable amount_unreadable amount_unreadable amount_unreadable date_unreadable date_unreadable number_unreadable', 'the server checks every line again');
create temp table dateless as select pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "INV-102", "700", null]]', '{"column_map": {"number": "A", "amount": "B"}}')) as answer;
select is((select matched_count || ' ' || unreadable_count from public.reconciliation_uploads where id = (select (answer ->> 'id')::uuid from dateless)), '1 0', 'without a date column, every line is compared');

create temp table torn as select pg_temp.door(:a_owner, 'compare', pg_temp.args('[[2, "INV-109", "120", null], [3, "INV-109", "", null], [4, "0012", "5", null], [5, "12", "5", null]]', '{"column_map": {"number": "A", "amount": "B"}}')) as answer;
select is((select concat(result, ' ', problem, ' ', coalesce(billing_amount::text, 'none')) from public.reconciliation_rows where upload_id = (select (answer ->> 'id')::uuid from torn) and invoice_number = 'INV-109'),
  'duplicate amount_unreadable none', 'a repeated number with an unreadable amount says so and has no half sum');
select is((select hint || hint_value from public.reconciliation_rows where upload_id = (select (answer ->> 'id')::uuid from torn) and invoice_number = '12'),
  'leading_zeros0012', 'the hint about zeros also names a bill that matched another line');

-- ---------------------------------------------------------------- 5b. Insights switched off for one person at one location
insert into public.reconciliation_uploads (tenant_id, file_name, column_map, compared_from, compared_to, row_count, request_key, created_by)
values (:tenant_a, 'whole company.csv', '{"number": "A", "amount": "B"}', pg_temp.day(9), pg_temp.day(8), 0, gen_random_uuid(), :a_owner);
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, role_id, 'access.all_branches', 'full' from public.staff_profiles where id = :a_manager on conflict do nothing;
create function pg_temp.sees(p_user uuid) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  select concat_ws(' ',
    (select count(*) > 0 from public.reconciliation_uploads where branch_id = 'd1b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from public.reconciliation_rows r join public.reconciliation_uploads u on u.id = r.upload_id where u.branch_id = 'd1b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from public.reconciliation_uploads where branch_id is null),
    (select count(*) from jsonb_array_elements(public.reconciliation_places()) p where p ->> 'id' = 'd1b00000-0000-4000-8000-000000000001')) into v;
  reset role;
  return v;
end;
$$;
select is(pg_temp.sees(:a_manager), 't t t 1', 'with nothing switched off: the location, its lines, the whole company, and a place to match for');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_parent, 'insights'), (:tenant_a, :a_cashier, :a_branch_parent, 'insights');
select is(pg_temp.sees(:a_manager), 'f f f 0', 'Insights off there: none of it, nor a result over every location');
select is(pg_temp.sees(:a_cashier), 'f f f 0', 'the same for a Cashier');
select is(pg_temp.door(:a_cashier, 'compare', pg_temp.args('[[2, "X", "1", null]]')) ->> 'error', 'not_allowed', 'and matching is refused');
update public.staff_module_exclusions set is_active = false where staff_id in (:a_manager, :a_cashier);

-- ---------------------------------------------------------------- 6. pressed twice
create temp table twice (id text);
do $$
declare v_session uuid;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  for i in 1..2 loop
    insert into twice select public.keyed_action('reconciliation_action', v_session, '198.51.100.60', 'compare', pg_temp.args('[[2, "TWICE", "1", null]]'), '0c000000-0000-4000-8000-0000000000a6') ->> 'id';
  end loop;
end $$;
select is((select count(distinct id) || '/' || count(id) from twice), '1/2', 'the same press sent twice is one result');
select is((select count(*)::int from public.reconciliation_rows where invoice_number = 'TWICE'), 1, 'saved once');

-- ---------------------------------------------------------------- 7. the promise: 100 bills, 3 missing here, 2 with other amounts
select pg_temp.bill('PD-97' || lpad(i::text, 4, '0'), 'H' || i, 100 + i, 200) from generate_series(1, 97) i;
create temp table hundred as select pg_temp.door(:a_owner, 'compare', pg_temp.args(
  (select jsonb_agg(jsonb_build_array(i + 1, 'H' || i, (100 + i + case when i in (10, 20) then 1 else 0 end)::text, pg_temp.day(200))) from generate_series(1, 100) i),
  jsonb_build_object('from', pg_temp.day(205), 'to', pg_temp.day(195)))) as answer;
select is((select string_agg(result || ' ' || invoice_number, ', ' order by result, file_row_number) from public.reconciliation_rows
           where upload_id = (select (answer ->> 'id')::uuid from hundred) and result <> 'matched'),
  'amount_differs H10, amount_differs H20, billing_only H98, billing_only H99, billing_only H100', 'exactly those five are named');
select is((select matched_count from public.reconciliation_uploads where id = (select (answer ->> 'id')::uuid from hundred)), 95, 'and 95 match');

select * from finish();
rollback;
