-- The demo loader fills "Last order" on the customer list (DL-5420).
begin;
\ir _fixtures.psql

select no_plan();
insert into public.demo_sandboxes (tenant_id, is_on, days_back, orders_per_day, pack)
values (:tenant_a, true, 2, 18, '{"first_names": ["Asha", "Ravi"], "last_names": ["Kumar", "Das"], "areas": ["Lake Road"]}')
on conflict (tenant_id) do update set is_on = true, days_back = 2, orders_per_day = 18, pack = excluded.pack;
create temp table other as select md5(string_agg(c.id::text || coalesce(c.last_job_at::text, '-'), ',' order by c.id)) as v
from public.customers c where c.tenant_id = :tenant_b;
create temp table before as select (select count(*) from public.jobs where tenant_id = :tenant_a) as jobs;

-- Noon of the company's day, so the run is due whatever the hour of this test.
create temp table noon as select ((app.tenant_today(:tenant_a) + time '12:00') at time zone
  (select time_zone from public.tenant_settings where tenant_id = :tenant_a)) as at;
select is(app.run_demo_refresh((select at from noon)), 1, 'the demo day is loaded');
select ok((select count(*) from public.jobs where tenant_id = :tenant_a) > (select jobs from before), 'with orders');
select is((select count(*) from public.customers c where c.tenant_id = :tenant_a and c.status = 'active' and c.last_job_at is null
           and exists (select 1 from public.jobs j where j.tenant_id = c.tenant_id and j.customer_id = c.id)), 0::bigint,
  'every customer with orders has a last order');
select is((select count(*) from public.customers c
           join (select customer_id, max(created_at) as at from public.jobs where tenant_id = :tenant_a group by customer_id) j on j.customer_id = c.id
           where c.tenant_id = :tenant_a and c.status = 'active' and c.last_job_at < j.at), 0::bigint, 'and it is the newest one');
select is((select count(*) from public.customers c where c.tenant_id = :tenant_a and c.last_job_at is not null
           and not exists (select 1 from public.jobs j where j.tenant_id = c.tenant_id and j.customer_id = c.id)
           and c.created_at >= now()), 0::bigint, 'a new customer without an order has none');
select is((select md5(string_agg(c.id::text || coalesce(c.last_job_at::text, '-'), ',' order by c.id)) from public.customers c where c.tenant_id = :tenant_b),
  (select v from other), 'another company''s customers are not touched');

select * from finish();
rollback;
