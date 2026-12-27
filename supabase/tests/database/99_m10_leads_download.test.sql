-- M10: every lead as a list that can be downloaded (Phase 2 section 4.5 rule 3, DL-6422, card
-- TC-P22M10-03). The people who see "All leads" of a location, only that location's leads, with the
-- right to download; one reading, one record in the audit trail, as every other report file.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();
\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
create function pg_temp.all_time(p_user uuid) returns jsonb language sql as $$
  select pg_temp.read_as(p_user, format('select public.report_run(%L, %L, 1, 200)', 'leads_list', '{"period": "all", "branch_id": "d1b00000-0000-4000-8000-000000000001"}')) $$;
create function pg_temp.role_key(p_user uuid, p_key text, p_on boolean) returns void language plpgsql as $$
begin
  delete from public.role_permissions rp using public.staff_profiles s where s.id = p_user and rp.role_id = s.role_id and rp.permission_key = p_key;
  if p_on then
    insert into public.role_permissions (tenant_id, role_id, permission_key, scope) select s.tenant_id, s.role_id, p_key, 'full' from public.staff_profiles s where s.id = p_user;
  end if;
end;
$$;

create temp table o as select pg_temp.run(:a_owner, 'leads_list', :parent) as v;
select is((v ->> 'count')::int, 3, 'one row for each lead entered in the days asked for, at this location') from o;
select is(pg_temp.cell(v, 'lead', 'M5 lead two', 'phone'), '+919700009502', 'with the number') from o;
select is(pg_temp.cell(v, 'lead', 'M5 lead two', 'lead_status'), 'follow_up', 'where it stands') from o;
select is(pg_temp.cell(v, 'lead', 'M5 lead three', 'source'), 'walk_in_enquiry', 'where it came from') from o;
select is(pg_temp.cell(v, 'lead', 'M5 lead one', 'order'), 'PD-950002', 'and the order it became') from o;
select is(pg_temp.cell(v, 'lead', 'M5 lead three', 'person'), (select full_name from public.staff_profiles where id = :a_reception), 'and who looks after it') from o;
select is((pg_temp.all_time(:a_owner) ->> 'count')::bigint, (select count(*) from public.leads where tenant_id = :tenant_a and branch_id = :a_branch_parent), 'all time: every lead of the location');
select is(pg_temp.total(pg_temp.run(:a_owner, 'leads', :parent), 'new_leads'), (select (v ->> 'count')::numeric from o), 'as many as the report by source counts');

-- ======================================================================== who
select isnt(pg_temp.run(:a_manager, 'leads_list', :parent), null, 'the branch manager, who sees All leads, sees the list');
select is(pg_temp.run(:a_reception, 'leads_list', :parent), null, 'a person who sees only their own leads does not');
select is(pg_temp.run(:a_field1, 'leads_list', :parent), null, 'nor field staff');
select is(pg_temp.run(:b_owner, 'leads_list', :parent), null, 'nor another company');
select ok(not (pg_temp.read_as(:a_manager, 'select public.report_options(''leads_list'')') ->> 'can_export')::boolean, 'without "Export data" there is no download');
select pg_temp.role_key(:a_manager, 'insights.export_data', true);
select ok((pg_temp.read_as(:a_manager, 'select public.report_options(''leads_list'')') ->> 'can_export')::boolean, 'with it there is');
-- The number of a lead goes with the right to see all leads, not with the right to see customers.
select pg_temp.role_key(:a_manager, 'customers.view', false);
select pg_temp.role_key(:a_manager, 'jobs.view_queue', false);
select is(pg_temp.cell(pg_temp.run(:a_manager, 'leads_list', :parent), 'lead', 'M5 lead two', 'phone'), '+919700009502', 'the number is there, as on the page All leads');
select is(pg_temp.col(pg_temp.run(:a_owner, 'balance_due', :parent), 'phone') is not null, true, 'the phone of a customer keeps its own rule');

-- The switch "Hide phone numbers" is read by this one function in every report.
select pg_temp.login_as(:a_owner);
select ok(app.report_plan('leads_list', :parent) ->> 'rows_sql' like '%app.report_phone(v.mobile, $12)%', 'when the company hides phone numbers, the list does too');

-- A number typed in the words of a lead is hidden with it (DL-6424).
select is((select count(*)::int from regexp_matches(app.report_plan('leads_list', :parent) ->> 'rows_sql', 'app\.report_typed\(v\.(name|campaign_name|area_text|closed_reason|notes), \$12\)', 'g')), 5, 'in the name, the campaign, the area, the reason and the note as well');
select is(app.report_typed(x.said, true), x.shown, 'hidden: ' || x.said) from (values
  ('call +919810535335 after 6', 'call •••• after 6'), ('98105 35335 / 0484-2345678', '••••'), ('(0484) 234 5678', '(••••'), ('98105/35335', '••••'), ('98105,35335', '••••'),
  ('98105_35335', '••••'), ('98105 – 35335', '••••'), ('98105   35335', '••••'), (E'98105\u00A035335', '••••'), (E'98105\n35335', '••••'), (E'98105\u200B35335', '••••'), ('९८१०५३५३३५', '••••'),
  ('9876-54-3210', '••••'), ('98.10.53.53.35', '••••'), ('PIN 682001 98105 35335', 'PIN ••••'), ('26-12-2026 98105 35335', '26-12-2026 ••••'), ('050 123 4567', '••••'),
  ('+44 20 7946 0958', '••••'), ('987,654,3210', '••••'), ('2026-12-26 18:04 ph-9810535335', '2026-12-26 18:04 ph-••••')) x(said, shown);
select is(app.report_typed(x, true), x, 'not a phone number: ' || x) from unnest(array['House 12, 682030, 26-12-2026, 4 rooms 25000', '26-12-2026 10:30', '26.12.2026 10 am', '26/12/26 1030',
  '10000-20000', 'Rs 50000 – 75000', '1,50,000 to 2,00,000', 'Rs 1,50,000 / 2,00,000', '682001 500 sq ft', '12.5 x 30.25 ft', '2026-12-26 2027-01-15', 'no digits', '']) x;
select is(app.report_typed('call +919810535335', false), 'call +919810535335', 'and shown where the company does not hide numbers');

-- ======================================================================== the file
create temp table f as select public.keyed_action('reports_action', (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.80', 'download',
  '{"key": "leads_list", "format": "xlsx", "filters": {"period": "all"}}', gen_random_uuid()::text) as v
from (select pg_temp.login_as(:a_owner)) x;
select isnt((select e.id from public.export_jobs e where e.tenant_id = :tenant_a and e.report_key = 'leads_list'), null, 'asking makes a record like every other file') from f;
select ok((select has_customers from app.report_file_runs r join public.export_jobs e on e.id = r.export_id where e.report_key = 'leads_list'), 'the file ends when a customer is removed');
select ok(exists (select 1 from public.activity_log l where l.tenant_id = :tenant_a and l.new_values::text like '%leads_list%'), 'and it is in the audit trail');

select * from finish();
rollback;
