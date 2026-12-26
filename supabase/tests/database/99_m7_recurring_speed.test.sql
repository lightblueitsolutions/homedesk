-- M7 at size: one company with 10,000 standing orders, 1,000 of them due today (three times a normal day of a
-- company that repeats monthly). No single run may hold the
-- every-minute job for more than its share, a few runs finish the lot, and an idle minute costs nothing.
begin;
\ir _fixtures.psql
select no_plan();
\ir _m7_recurring.psql

insert into public.customers (id, tenant_id, mobile, name)
select ('d7200000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, :tenant_a, '+9198' || (20000000 + g), 'Load customer ' || g from generate_series(1, 10000) g;
insert into public.customer_addresses (id, tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code, is_default)
select ('d7300000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, :tenant_a, ('d7200000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, g || ' Load Road', 'Kochi', 'IN-KL', 'IN', '682001', true
from generate_series(1, 10000) g;
insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id, repeat_every, repeat_unit, day_of_month,
                                    first_on, began_on, ends_on, days_ahead, needs_text, signed_by_staff_id, status, confirmed_at, next_on, due_on, created_by)
select :tenant_a, :a_branch_parent, :'ws', ('d7200000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 'standing_order', ('d7300000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 1, 'week', null,
       :'today'::date + g % 10, :'today'::date + g % 10, :'today'::date + 180, 0, 'Load standing order', :a_reception, 'active', now(), :'today'::date + g % 10, :'today'::date + g % 10, :a_reception
from generate_series(1, 10000) g;
analyze;
-- The every-minute job signs in as nobody.
select set_config('request.jwt.claims', '', true);

create temp table runs (n serial, made integer, ms numeric);
do $$
declare t0 timestamptz; v integer; i integer;
begin
  for i in 1..40 loop
    t0 := clock_timestamp();
    v := app.run_recurring_orders(now());
    insert into runs (made, ms) values (v, extract(epoch from clock_timestamp() - t0) * 1000);
    exit when v = 0;
  end loop;
end $$;
select is((select count(*) from public.jobs j join public.recurring_plans p on p.id = j.recurring_plan_id where p.needs_text = 'Load standing order'), 1000::bigint, 'all 1,000 orders of today are there');
select is((select count(*) from (select recurring_plan_id from public.jobs where needs_text = 'Load standing order' group by 1 having count(*) > 1) x), 0::bigint, 'none twice');
select cmp_ok((select max(ms) from runs), '<', 6000::numeric, 'no run holds the every-minute job for long');
select cmp_ok((select count(*) from runs), '<=', 10::bigint, 'and ten minutes are enough');
select cmp_ok((select ms from runs order by n desc limit 1), '<', 500::numeric, 'an idle minute costs next to nothing');
select diag((select string_agg(made || ' in ' || round(ms) || ' ms', ', ' order by n) from runs));
select * from finish();
rollback;
