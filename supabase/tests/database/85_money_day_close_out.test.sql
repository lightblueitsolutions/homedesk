-- Day-end close names every order that is still out with staff, not only those already started
-- (DL-5411).
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.checklist(p_user uuid, p_branch uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.money_day_close_preview(p_branch) -> 'checklist';
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.numbers(p jsonb) returns text language sql as $$
  select coalesce(string_agg(x ->> 'job_number', ',' order by x ->> 'job_number'), '') from jsonb_array_elements(p) x;
$$;
-- Puts an order at a stage of its own workspace, with or without a person.
create function pg_temp.put(p_job uuid, p_tag text, p_staff uuid) returns void language sql as $$
  update public.jobs j set stage_id = app.jobs_tag_stage(j.tenant_id, j.workspace_id, p_tag), stage_changed_at = now(),
    is_pending_lead = false, driver_staff_id = p_staff
  where j.id = p_job;
$$;

create temp table o as
  select j.id, j.job_number, row_number() over (order by j.job_number) as n
  from public.jobs j
  where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent and j.completed_at is null and j.cancelled_at is null;
select ok((select count(*) from o) >= 3, 'the branch has at least three open orders to work with');
select pg_temp.put(id, 'new', null) from o;
-- A product leaves only with its bill (DL-5701), so each has one before it is sent out.
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, coalesce(j.trip_id, j.id), 'invoice', 'OUT-' || o.n, 100, current_date, gen_random_uuid(), :a_owner
from o join public.jobs j on j.id = o.id
where not exists (select 1 from public.invoice_rows r where r.job_id = j.id);

select is(pg_temp.checklist(:a_cashier, :a_branch_parent) -> 'out_with_staff', '[]'::jsonb, 'nothing is out');

-- The defect: two orders sent out, none started.
select pg_temp.put(id, 'dispatched', :a_field1) from o where n in (1, 2);
create temp table c as select pg_temp.checklist(:a_cashier, :a_branch_parent) as v;
select is((select pg_temp.numbers(v -> 'out_with_staff') from c),
  (select string_agg(job_number, ',' order by job_number) from o where n in (1, 2)), 'both orders that were sent out are named');
select is((select v -> 'out_with_staff' -> 0 ->> 'person_name' from c),
  (select full_name from public.staff_profiles where id = :a_field1), 'with the person who has them');
select is((select v -> 'in_progress' from c), '[]'::jsonb, 'the old part still means started orders only');

-- Started, held, ready, finished.
select pg_temp.put(id, 'in_progress', :a_field1) from o where n = 1;
select pg_temp.put(id, 'ready', :a_field1) from o where n = 3;
select is(pg_temp.numbers(pg_temp.checklist(:a_cashier, :a_branch_parent) -> 'out_with_staff'),
  (select string_agg(job_number, ',' order by job_number) from o where n in (1, 2)), 'a started order is still out; a ready one is not');
update public.jobs set cancelled_at = now(), cancel_reason = 'other', cancel_reason_text = 'Test', cancelled_by = :a_owner where id = (select id from o where n = 2);
select is(pg_temp.numbers(pg_temp.checklist(:a_cashier, :a_branch_parent) -> 'out_with_staff'),
  (select job_number from o where n = 1), 'a cancelled order is not out');

-- Only the branch asked about, and only for people who may close the day.
select is(pg_temp.numbers(pg_temp.checklist(:a_owner, :a_branch_child) -> 'out_with_staff'), (
  select coalesce(string_agg(j.job_number, ',' order by j.job_number), '') from public.jobs j
  join public.workspace_stages s on s.id = j.stage_id
  where j.branch_id = :a_branch_child and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    and s.tag in ('dispatched', 'in_progress')), 'another branch lists only its own orders');
select is(pg_temp.checklist(:a_field1, :a_branch_parent), null, 'a person who may not close the day reads nothing');

select * from finish();
rollback;
