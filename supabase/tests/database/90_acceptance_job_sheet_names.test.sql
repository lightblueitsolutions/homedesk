-- Phase 1 acceptance fix (T12, DL-170, card TC-P1M5-20): the job sheet names the people on the job
-- and who made each stage change for every staff member who may open the job, not only for those
-- allowed to read staff profiles. It still never names anyone from another company.
begin;
\ir _fixtures.psql

select no_plan();

\set job '''d1e00000-0000-4000-8000-000000000002'''

create function pg_temp.sheet_as(p_user uuid, p_job uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.job_sheet(p_job);
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- The manager put Field One on the job and moved it on (written as the test runner).
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, :job, :a_field1, 'assigned', :a_manager);
insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by)
select j.tenant_id, j.id, j.branch_id, 'moved', j.stage_id, j.stage_id, :a_manager
from public.jobs j where j.id = :job;

select is((select x ->> 'name' from jsonb_array_elements(pg_temp.sheet_as(:a_reception, :job) -> 'team') x
           where x ->> 'staff_id' = :a_field1),
  'Demo Field One', 'the receptionist sees who is assigned to the job');
select ok((select bool_or(x ->> 'by' = 'Demo Manager')
           from jsonb_array_elements(pg_temp.sheet_as(:a_reception, :job) -> 'history') x),
  'the receptionist sees the manager''s stage change under the manager''s name, not "System"');
select ok((select bool_or(x ->> 'by' = 'Demo Manager')
           from jsonb_array_elements(pg_temp.sheet_as(:a_field1, :job) -> 'history') x),
  'the field person on the job sees who moved it');
select is((select x ->> 'name' from jsonb_array_elements(pg_temp.sheet_as(:a_owner, :job) -> 'team') x
           where x ->> 'staff_id' = :a_field1),
  'Demo Field One', 'the Owner still sees the name as before');

-- The other company cannot open the job at all, so no name leaks across.
select is(pg_temp.sheet_as(:b_owner, :job), null, 'company B''s Owner gets nothing for company A''s job');

-- The function still runs with the reader's own rights (row level security applies to the rest).
select is((select prosecdef from pg_proc where oid = 'public.job_sheet(uuid)'::regprocedure), false,
  'job_sheet stays security invoker');

select * from finish();
rollback;
