-- M6, bill matching at the largest size allowed: 20,000 lines against 20,000 bills. The save must end well
-- inside the 8 seconds a signed-in request may take; the result page reads one page in under half a second.
begin;
\ir _fixtures.psql
select no_plan();

insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, 'd1a00000-0000-4000-8000-000000000001', 'PD-' || (800000 + g), 'd1d00000-0000-4000-8000-000000000001', 'phone',
       current_date - 400, 'Load test job', (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new' limit 1),
       :a_reception, :a_reception
from generate_series(1, 20000) g;
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, 'invoice', 'L ' || substr(j.job_number, 4), 100, current_date - 400 - (substr(j.job_number, 4)::int % 28), gen_random_uuid(), :a_reception
from public.jobs j where j.needs_text = 'Load test job';

-- Every tenth amount differs and every tenth number is one HomeDesk does not have.
create temp table big as
select jsonb_agg(jsonb_build_array(g + 1, case when g % 10 = 1 then 'NEW' else 'l' end || (800000 + g), case when g % 10 = 2 then '101' else '100' end, null)) as rows
from generate_series(1, 20000) g;
create temp table took (what text, ms numeric, id uuid);

do $$
declare v_session uuid; t0 timestamptz; v jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  t0 := clock_timestamp();
  select public.keyed_action('reconciliation_action', v_session, '198.51.100.60', 'compare', jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from', current_date - 430, 'to', current_date - 400, 'file_name', 'big.csv',
    'column_map', '{"number": "A", "amount": "B"}'::jsonb, 'rows', big.rows), '0c000000-0000-4000-8000-0000000000a7') into v from big;
  insert into took values ('compare', extract(epoch from clock_timestamp() - t0) * 1000, (v ->> 'id')::uuid);
end $$;
select is((select format('%s %s %s %s', matched_count, amount_differs_count, billing_only_count, homedesk_only_count) from public.reconciliation_uploads where id = (select id from took where what = 'compare')),
  '16000 2000 2000 2000', 'all 20,000 lines are compared');
select cmp_ok((select ms from took where what = 'compare'), '<', 4000::numeric, 'in under 4 seconds');
select diag('compare 20,000 lines: ' || (select round(ms) from took where what = 'compare') || ' ms');

-- The worst file: the wrong dates are chosen, so every line is looked up on the other days, and every
-- tenth bill has a correction. In the checks on GitHub the database once took a slow way, 46 seconds: it
-- walked all bills, and all orders, again for every line, because it did not yet know how many there are.
-- Both ways are closed (DL-6004), whatever the database believes about the size of its tables.
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, corrects_row_id, amount, reason, business_date, request_key, created_by)
select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', r.id, -1, 'Load test', r.business_date, gen_random_uuid(), :a_reception
from public.invoice_rows r where r.tenant_id = :tenant_a and r.row_kind = 'invoice' and r.invoice_number like 'L 8%0';
do $$
declare v_session uuid; t0 timestamptz; v jsonb; v_try record;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  for v_try in select * from (values ('wrong dates', 390, 380, '0c000000-0000-4000-8000-0000000000a8'), ('corrected', 430, 400, '0c000000-0000-4000-8000-0000000000a9')) t(what, d_from, d_to, k) loop
    t0 := clock_timestamp();
    select public.keyed_action('reconciliation_action', v_session, '198.51.100.60', 'compare', jsonb_build_object(
      'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from', current_date - v_try.d_from, 'to', current_date - v_try.d_to, 'file_name', 'big.csv',
      'column_map', '{"number": "A", "amount": "B"}'::jsonb, 'rows', big.rows), v_try.k) into v from big;
    insert into took values (v_try.what, extract(epoch from clock_timestamp() - t0) * 1000, (v ->> 'id')::uuid);
  end loop;
end $$;
select is((select count(*)::int from public.reconciliation_rows where upload_id = (select id from took where what = 'wrong dates') and hint = 'other_date'), 18000,
  'with the wrong dates every known bill is named with its own day');
select cmp_ok((select ms from took where what = 'wrong dates'), '<', 4000::numeric, 'also in under 4 seconds');
select is((select amount_differs_count from public.reconciliation_uploads where id = (select id from took where what = 'corrected')), 4000, 'the corrections count');
select cmp_ok((select ms from took where what = 'corrected'), '<', 4000::numeric, 'and take no longer');
select ok(exists (select 1 from pg_proc where oid = 'app.reconciliation_compare(jsonb)'::regprocedure and proconfig @> array['enable_nestloop=off']),
  'the way that walks all bills for every line is closed');
select is((select count(*)::int from public.reconciliation_rows where job_id is not null and upload_id in (select id from took)), 0, 'and no line is checked against the orders one by one');
select diag((select string_agg(what || ' ' || round(ms) || ' ms', ', ') from took));

create temp table page (ms numeric, n int);
do $$
declare t0 timestamptz; v_n int; v_id uuid := (select id from took where what = 'compare'); i int;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    select count(*) into v_n from (select * from public.reconciliation_rows where upload_id = v_id and result = 'matched' order by file_row_number, id limit 100 offset 15000) x;
    perform set_config('role', 'none', true);
    insert into page values (extract(epoch from clock_timestamp() - t0) * 1000, v_n);
    perform set_config('role', 'authenticated', true);
  end loop;
  perform set_config('role', 'none', true);
end $$;
select is((select max(n) from page), 100, 'a late page of the result');
select cmp_ok((select min(ms) from page), '<', 500::numeric, 'opens in under half a second');
select * from finish();
rollback;
