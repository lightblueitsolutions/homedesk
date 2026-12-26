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
select is((select format('%s %s %s %s', matched_count, amount_differs_count, billing_only_count, homedesk_only_count) from public.reconciliation_uploads where id = (select id from took)),
  '16000 2000 2000 2000', 'all 20,000 lines are compared');
select cmp_ok((select ms from took), '<', 4000::numeric, 'in under 4 seconds');
select diag('compare 20,000 lines: ' || (select round(ms) from took) || ' ms');

create temp table page (ms numeric, n int);
do $$
declare t0 timestamptz; v_n int; v_id uuid := (select id from took); i int;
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
