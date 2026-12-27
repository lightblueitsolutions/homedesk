-- One year of a busy company, for looking at every page with real amounts of data (final checks, M13):
-- 10,000 customers and 50,000 orders with their stages, people, bills, payments, handovers, day closes,
-- incentive lines and log lines, added to the demo company. For a LOCAL test database only, never for a
-- database that people use: the row checks are paused while it goes in. Names and numbers are made up.
\set ON_ERROR_STOP on
begin;
set local session_replication_role = replica;
set local statement_timeout = 0;
\set t '''d1000000-0000-4000-8000-000000000000''::uuid'

create function pg_temp.person(p_last text) returns uuid immutable language sql as
  $$ select ('d1c00000-0000-4000-8000-00000000000' || p_last)::uuid $$;

create temp table c as
select g as n, gen_random_uuid() as id, gen_random_uuid() as address_id, now() - (g % 365) * interval '1 day' - interval '2 days' as at
from generate_series(1, 10000) g;
insert into public.customers (id, tenant_id, mobile, name, preferred_branch_id, source, created_at, created_by, is_vip, vip_since)
select id, :t, '+91' || (7000000000 + n * 137), (array['Asha','Binu','Chitra','Dev','Ela','Faiz','Gita','Hari','Indu','Jomon'])[1 + n % 10]
       || ' ' || (array['Nair','Das','Pillai','Menon','Rao','Thomas','Khan'])[1 + n % 7] || ' ' || n,
       ('d1b00000-0000-4000-8000-00000000000' || (1 + (n % 4 = 0)::int))::uuid, 'other', at, pg_temp.person('3'), n % 50 = 0,
       case when n % 50 = 0 then at end from c;
insert into public.customer_addresses (id, tenant_id, customer_id, label, address_text, address_line1, city, pin_code, country_code, is_default, created_at, created_by)
select address_id, :t, id, 'home', 'House ' || n || ', Test Road, Test Town', 'House ' || n || ', Test Road', 'Test Town', '6' || lpad((n % 90000)::text, 5, '0'), 'IN', true, at,
       pg_temp.person('3') from c;

-- 137 orders a day. The newest 150 are open, one in thirty is cancelled, the rest are completed.
create temp table j as
select g as n, gen_random_uuid() as id, 'd1b00000-0000-4000-8000-000000000001'::uuid as branch_id, w.id as ws, w.job_number_prefix as prefix,
       now() - g * interval '10.5 minutes' as at,
       case when g <= 150 then (array['new','ready','dispatched','in_progress'])[1 + g % 4] when g % 30 = 0 then 'cancelled' else 'completed' end as tag,
       pg_temp.person(case when g % 2 = 0 then '6' else '7' end) as field_id, 1 + (g * 7919) % 10000 as cust, 100 + g % 900 as amount,
       case when g % 5 < 2 then 'field' else 'desk' end as place
from generate_series(1, 50000) g
join public.workspaces w on w.id = ('d1a00000-0000-4000-8000-00000000000' || (1 + g % 3))::uuid;
update j set branch_id = 'd1b00000-0000-4000-8000-000000000002' where n % 4 = 0;
create temp table s as select workspace_id, tag, id from public.workspace_stages where workspace_id in (select ws from j);

insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source, requested_on, needs_text, stage_id,
  stage_changed_at, started_at, dispatched_at, driver_staff_id, completed_at, completed_by, cancelled_at, cancelled_by, cancel_reason, first_entry_by, created_by, created_at)
select j.id, :t, j.branch_id, j.ws, j.prefix || '-' || (2000000 + j.n), c.id, c.address_id, 'phone', (j.at at time zone 'Asia/Kolkata')::date, 'One year order ' || j.n, s.id,
       least(j.at + interval '70 minutes', now()), case when j.tag in ('in_progress', 'completed') then j.at + interval '30 minutes' end,
       case when j.tag in ('dispatched', 'in_progress', 'completed') then j.at + interval '20 minutes' end,
       case when j.tag in ('dispatched', 'in_progress', 'completed') then j.field_id end,
       case when j.tag = 'completed' then j.at + interval '70 minutes' end, case when j.tag = 'completed' then j.field_id end,
       case when j.tag = 'cancelled' then j.at + interval '70 minutes' end, case when j.tag = 'cancelled' then pg_temp.person('2') end,
       case when j.tag = 'cancelled' then 'customer_cancelled' end, pg_temp.person('3'), pg_temp.person('3'), j.at
from j join c on c.n = j.cust join s on s.workspace_id = j.ws and s.tag = j.tag;
update public.customers u set last_job_at = x.at from (select c.id, max(j.at) as at from j join c on c.n = j.cust group by 1) x where x.id = u.id;

insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by, created_at)
select :t, id, field_id, 'assigned', pg_temp.person('2'), at from j where tag <> 'new';
insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, created_by, created_at)
select :t, j.id, j.branch_id, case when k.i = 0 then 'entered' else 'moved' end, f.id, s.id, pg_temp.person('3'), j.at + k.i * interval '15 minutes'
from j join lateral (values (0, null, 'new'), (1, 'new', 'ready'), (2, 'ready', 'dispatched'), (3, 'dispatched', 'in_progress'), (4, 'in_progress', 'completed')) k(i, was, tag)
  on j.tag = 'completed' or k.i < coalesce(array_position(array['new','ready','dispatched','in_progress'], j.tag), 1)
join s on s.workspace_id = j.ws and s.tag = k.tag left join s f on f.workspace_id = j.ws and f.tag = k.was;

insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by, created_at)
select :t, branch_id, id, id, 'invoice', 'Y-' || n, amount, (at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), pg_temp.person('3'), at
from j where tag <> 'cancelled';
-- One bill in forty is paid 10 short, so "Balance due" has about 1,200 rows.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :t, j.branch_id, j.id, j.id, 'final', m.id, m.is_cash_like, j.amount - case when j.n % 40 = 7 then 10 else 0 end,
       case when j.place = 'field' then j.field_id else pg_temp.person('3') end, j.place = 'desk', (j.at at time zone 'Asia/Kolkata')::date, gen_random_uuid(),
       case when j.place = 'field' then j.field_id else pg_temp.person('3') end, j.at + interval '1 hour'
from j join public.payment_modes m on m.tenant_id = :t and m.base_key = case when j.n % 3 = 0 then 'upi' else 'cash' end where j.tag = 'completed';
-- The field people handed over their cash of every day before today.
create temp table h as
select gen_random_uuid() as id, gen_random_uuid() as attempt_id, p.branch_id, p.collected_by_staff_id as staff_id, p.business_date, sum(p.amount) as amount,
       p.business_date + time '15:30' as at
from public.payments p join j on j.id = p.job_id
where p.is_cash_like and not p.is_desk_collection and p.business_date < app.tenant_today(:t) group by 3, 4, 5;
insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount, counted_amount, status,
  expires_at, ended_at, handover_id, request_key, created_by, created_at)
select attempt_id, :t, branch_id, staff_id, pg_temp.person('4'), amount, amount, 'confirmed', at + interval '2 minutes', at, id, gen_random_uuid(), pg_temp.person('4'), at from h;
insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount, expected_amount, attempt_id, business_date, request_key, created_by, created_at)
select id, :t, branch_id, 'staff', staff_id, pg_temp.person('4'), amount, amount, attempt_id, business_date, gen_random_uuid(), pg_temp.person('4'), at from h;
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, request_key, created_by, created_at)
select :t, b.id, app.tenant_today(:t) - d, 1000, 1000, gen_random_uuid(), pg_temp.person('4'), now() - d * interval '1 day'
from generate_series(1, 364) d, (select distinct branch_id as id from j) b on conflict do nothing;

insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status, earned_on, calc, decided_by, decided_at, settled_by, settled_at, created_at)
select :t, j.branch_id, j.ws, j.id, r.id, j.field_id, 'earning', 10, case when j.n < 3000 then 'pending_approval' when j.n < 6000 then 'approved' else 'settled' end,
       (j.at at time zone 'Asia/Kolkata')::date, '{}', case when j.n >= 3000 then pg_temp.person('1') end, case when j.n >= 3000 then j.at + interval '1 day' end,
       case when j.n >= 6000 then pg_temp.person('1') end, case when j.n >= 6000 then j.at + interval '9 days' end, j.at + interval '70 minutes'
from j cross join (select id from public.incentive_rules where tenant_id = :t order by created_at limit 1) r where j.tag = 'completed';
insert into public.activity_log (tenant_id, created_at, created_by, actor_kind, action, record_type, record_id, branch_id, new_values)
select :t, j.at + k * interval '15 minutes', pg_temp.person('3'), 'staff', 'jobs.job.updated', 'jobs', j.id, j.branch_id, jsonb_build_object('step', k)
from j cross join generate_series(0, 3) k;
insert into public.notifications (tenant_id, created_at, recipient_staff_id, event_key, params, record_type, record_id, link_path, read_at)
select :t, j.at, pg_temp.person('2'), n.event_key, n.params, 'jobs', j.id, '/jobs/' || j.id, case when j.n > 400 then j.at + interval '1 hour' end
from j cross join (select event_key, params from public.notifications where tenant_id = :t and record_type = 'jobs' order by created_at limit 1) n where j.n % 3 = 0;
commit;
analyze;
