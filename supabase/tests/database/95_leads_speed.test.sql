-- Leads: speed at realistic counts. A 5,000-row import finishes in under 15 seconds (the largest
-- file the import takes, Phase 2 section 4.5); with 20,000 leads in one company, My leads, All
-- leads, a search and the Follow-up list answer in under half a second, and a call is saved in
-- under 100 ms. Functions are in 94.
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.ms_as(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  perform set_config('role', 'none', true);
  return round(v_best, 1);
end;
$$;

-- leads_action as the server calls it, timed once (an import or a call happens once).
create function pg_temp.act_ms(p_user uuid, p_action text, p_args jsonb, out ms numeric, out result jsonb)
language plpgsql as $$
declare t0 timestamptz; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  t0 := clock_timestamp();
  result := public.leads_action(v_session, '198.51.100.95'::inet, p_action, p_args) -> 'data';
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
  perform set_config('role', 'none', true);
end;
$$;

-- ======================================================================== the load
-- 20,000 leads of the Central Clinic: half the receptionist's, half the manager's, a quarter
-- closed, next calls spread over the last and next 30 days.
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, status, unanswered_attempts,
                          next_call_at, closed_reason, created_by, created_at)
select :tenant_a, :a_branch_parent,
       case when g % 2 = 0 then :a_reception::uuid else :a_manager::uuid end,
       (9000000000 + g)::text, 'Speed lead ' || g, 'import',
       case when g % 4 = 0 then 'closed_not_interested' when g % 4 = 1 then 'follow_up' else 'new' end, 0,
       case when g % 4 = 0 then null else now() + make_interval(mins => (g % 86400) - 43200) end,
       case when g % 4 = 0 then 'Speed test' end,
       :a_owner, now() - make_interval(mins => g)
from generate_series(1, 20000) g;
analyze public.leads;

-- ======================================================================== import of 5,000 rows
create temp table imp as
select * from pg_temp.act_ms(:a_manager, 'import_leads', jsonb_build_object(
  'branch_id', :a_branch_parent, 'owner_staff_ids', jsonb_build_array(:a_reception, :a_manager),
  'file_name', 'speed.csv',
  'rows', (select jsonb_agg(jsonb_build_object('row', g + 1, 'mobile', (9100000000 + g)::text, 'name', 'Imported ' || g,
                                               'area_text', 'Area ' || (g % 40), 'pin_code', '6820' || lpad((g % 99)::text, 2, '0')))
           from generate_series(1, 5000) g)));

select diag('import of 5,000 rows: ' || ms || ' ms') from imp;
select is((select (result ->> 'created')::integer from imp), 5000, 'all 5,000 rows become leads');
select cmp_ok((select ms from imp), '<', 15000::numeric, 'a 5,000-row import finishes in under 15 seconds');

-- ======================================================================== reads
create temp table speed (what text, ms numeric);
insert into speed
select 'My leads (receptionist)', pg_temp.ms_as(:a_reception, $q$select public.leads_list('{"view":"mine"}')$q$)
union all select 'All leads (manager)', pg_temp.ms_as(:a_manager, $q$select public.leads_list('{"view":"all"}')$q$)
union all select 'All leads, closed', pg_temp.ms_as(:a_manager, $q$select public.leads_list('{"view":"all","status":"closed"}')$q$)
union all select 'All leads, search by mobile', pg_temp.ms_as(:a_manager, $q$select public.leads_list('{"view":"all","q":"9000012"}')$q$)
union all select 'All leads, overdue', pg_temp.ms_as(:a_owner, $q$select public.leads_list('{"view":"all","due":"overdue"}')$q$)
union all select 'Follow-up list (receptionist)', pg_temp.ms_as(:a_reception, $q$select public.follow_up_list('{}')$q$)
union all select 'Follow-up list (Owner)', pg_temp.ms_as(:a_owner, $q$select public.follow_up_list('{}')$q$)
union all select 'Call screen', pg_temp.ms_as(:a_reception,
  format('select public.lead_detail(%L)', (select id from public.leads where mobile = '+919000000002')));

select diag(what || ': ' || ms || ' ms') from speed order by what;
select is((select string_agg(what || ' ' || ms || ' ms', '; ') from speed where ms >= 500), null,
  'with 25,000 leads every leads screen answers in under half a second');

create temp table c as
select * from pg_temp.act_ms(:a_reception, 'record_call', jsonb_build_object(
  'lead_id', (select id from public.leads where mobile = '+919000000002'), 'outcome', 'no_answer', 'request_key', gen_random_uuid()));
select diag('one call saved: ' || ms || ' ms') from c;
select cmp_ok((select ms from c), '<', 100::numeric, 'a call is saved in under 100 ms');

select * from finish();
rollback;
