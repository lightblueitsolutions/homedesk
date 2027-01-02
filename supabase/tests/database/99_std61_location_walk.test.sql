-- Standard 6.4 (limits per person and location): every door, walked (DL-5240, DL-5244).
-- One person works at one location only; another at both, with one area at a time switched off at the
-- clinic. Both hold every right there is, except "See all branches", so only the location limits stand
-- between them and the clinic. The walk opens every table a signed-in person can read and every read
-- function the app calls, and looks for the clinic's rows and amounts in the answers. It finds the
-- tables and functions by itself, so a new one is walked from the day it is added: if it shows
-- something, or cannot be judged, a list below no longer matches and this test fails.
begin;
\ir _fixtures.psql

select plan(30);


\set r_walk '''d1e00000-0000-4000-8000-0000000007b1'''
\set u_two '''d1c00000-0000-4000-8000-0000000007c1'''
\set u_one '''d1c00000-0000-4000-8000-0000000007c2'''
insert into public.roles (id, tenant_id, name) values (:r_walk, :tenant_a, 'Every right');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, :r_walk, k.key, 'full' from public.permission_keys k where k.key <> 'access.all_branches';
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:u_two, :tenant_a, 'Two Site Walker', 'demo.walktwo', '9000000791', :r_walk),
  (:u_one, :tenant_a, 'One Site Walker', 'demo.walkone', '9000000792', :r_walk);
insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  (:tenant_a, :u_two, :a_branch_parent), (:tenant_a, :u_two, :a_branch_child), (:tenant_a, :u_one, :a_branch_child);
insert into auth.users (id, email) values (:u_two, 'walktwo@test.invalid'), (:u_one, 'walkone@test.invalid');
update public.staff_profiles set user_id = id where id in (:u_two, :u_one);
update public.tenant_settings set rating_visibility = 'by_role' where tenant_id = :tenant_a;
-- The bill photo check is off for every company; on here, so its list has something to show (DL-5741).
update public.tenant_settings set is_bill_photo_check_on = true where tenant_id = :tenant_a;
update public.loyalty_settings set is_loyalty_on = true, is_referrals_on = true where tenant_id = :tenant_a;

-- An open order of the clinic, and one completed today, with amounts nothing else has: 48613.17 billed and paid, a 913.40 tip. And words
-- in the clinic's ratings.
create temp table o as
select x.id, x.customer_id, coalesce(x.trip_id, x.id) as bill, x.completed_at is not null as is_done
from (select distinct on (j.completed_at is not null) j.* from public.jobs j
      where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent and j.cancelled_at is null and not j.is_pending_lead
        and (j.completed_at is not null or j.trip_id is null)
      order by j.completed_at is not null, j.job_number) x;
set local session_replication_role = replica;
insert into public.invoice_rows (id, tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select gen_random_uuid(), :tenant_a, :a_branch_parent, id, bill, 'invoice', 'WALK-1', 48613.17, current_date, gen_random_uuid(), :a_owner from o;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id,
                             is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, o.id, o.bill, k.kind, m.id, m.is_cash_like, k.amount, :a_owner, true, current_date, gen_random_uuid(), :a_owner
from o, (values ('advance', 48613.17), ('tip', 913.40)) k(kind, amount), public.payment_modes m
where m.tenant_id = :tenant_a and m.base_key = 'cash';
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, request_key, created_by)
values (:tenant_a, :a_branch_parent, current_date - 1, 48613.17, 48613.17, gen_random_uuid(), :a_owner);
insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id,
                             is_desk_collection, business_date, request_key, created_by)
select 'd1f00000-0000-4000-8000-0000000007a2', :tenant_a, :a_branch_parent, o.id, o.bill, 'final', m.id, m.is_cash_like, 20, :a_owner, true,
       current_date, gen_random_uuid(), :a_owner
from o, public.payment_modes m where not o.is_done and m.tenant_id = :tenant_a and m.base_key = 'loyalty_points';
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by)
select :tenant_a, :a_branch_parent, v.id, o.id, o.customer_id, 'use', 5, gen_random_uuid(), :a_owner
from o, (select id from public.vouchers where tenant_id = :tenant_a order by id limit 1) v where not o.is_done;
-- A voucher given for a late delivery, still to be used, so the customer's gifts have something to show (DL-6419).
with v as (
  insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to, apply_role_ids, is_active, created_by)
  select :tenant_a, 'Walk gift', 'flat_off', 41, (select array_agg(id) from public.workspaces where tenant_id = :tenant_a),
         array[:a_branch_parent]::uuid[], 'staff_picks', now() - interval '1 day', now() + interval '30 days',
         (select array_agg(id) from public.roles where tenant_id = :tenant_a), true, :a_owner returning id)
insert into public.compensations (tenant_id, branch_id, job_id, customer_id, kind, voucher_id, late_minutes, status, decided_at)
select :tenant_a, :a_branch_parent, o.id, o.customer_id, 'voucher', v.id, 30, 'given', now() from o, v where o.is_done;
insert into public.attachments (tenant_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes)
select :tenant_a, o.id, 'job_photo', 'walk/' || o.id || '.jpg', 'walk.jpg', 'image/jpeg', 100 from o where not o.is_done;
insert into public.branch_managers (tenant_id, branch_id, staff_id) values (:tenant_a, :a_branch_parent, :u_two);
update public.jobs set completed_at = now() where id in (select id from o where is_done);
-- Doors that do not ask for a right: the person in charge of the clinic, who may close its day and
-- receive its cash, and the person named to approve somebody's incentives. Only a location under
-- another one has a person in charge, so the two change places here.
update public.branches set parent_branch_id = null, in_charge_staff_id = null where id = :a_branch_child;
update public.branches set parent_branch_id = :a_branch_child where id = :a_branch_parent;
update public.branches set in_charge_staff_id = :u_two, is_in_charge_day_closer = true, is_in_charge_cash_receiver = true
where id = :a_branch_parent;
update public.staff_profiles set incentive_approver_staff_id = :u_two
where id in (select staff_id from public.incentive_lines where branch_id = :a_branch_parent);
-- A staff member who earned promoter pay at the clinic.
with r as (
  insert into public.referrals (tenant_id, branch_id, new_customer_id, promoter_id, first_job_id, created_by)
  select :tenant_a, :a_branch_parent, c.id, (select id from public.promoters where tenant_id = :tenant_a limit 1), (select id from o where is_done), :a_owner
  from public.customers c where c.tenant_id = :tenant_a and c.id not in (select new_customer_id from public.referrals) order by c.id limit 1
  returning *)
insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, staff_id, amount, status, earned_on, created_by)
select tenant_id, branch_id, id, first_job_id, promoter_id, :a_field2, 75, 'pending_approval', current_date, :a_owner from r;
-- A delivery fee, and a field person on the way with the open order.
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, id, bill, true, 713.17, current_date, gen_random_uuid(), :a_owner from o where not is_done;
update public.jobs set started_at = now(), driver_staff_id = :a_field2, external_driver_id = null where id in (select id from o where not is_done);
update public.location_points set is_latest = false where job_id in (select id from o);
insert into public.location_points (tenant_id, job_id, branch_id, staff_id, latitude, longitude, accuracy_m, recorded_at)
select :tenant_a, id, :a_branch_parent, :a_field2, 9.913713, 76.313713, 10, now() from o where not is_done;
-- The demo data dates the driver's pay by the server's clock; the walk asks for the company's own day.
update public.driver_payouts set business_date = app.tenant_today(:tenant_a) where branch_id = :a_branch_parent;
update public.ratings set comment = 'WALK-RATING' where branch_id = :a_branch_parent;
set local session_replication_role = origin;

select is((select count(*) from o), 2::bigint, 'there is an open and a completed order to look at');
create temp table clinic_jobs as select id, job_number from public.jobs where tenant_id = :tenant_a and branch_id = :a_branch_parent;
grant select on clinic_jobs to authenticated;

create function pg_temp.limit_to(p_areas text[]) returns void language plpgsql as $$
begin
  update public.staff_module_exclusions set is_active = false where staff_id = 'd1c00000-0000-4000-8000-0000000007c1';
  insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
  select 'd1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-0000000007c1', 'd1b00000-0000-4000-8000-000000000001', a
  from unnest(p_areas) a
  on conflict (staff_id, branch_id, area) do update set is_active = true;
end;
$$;
create temp table areas as select unnest(array['jobs', 'leads', 'field', 'money', 'loyalty', 'earnings', 'messages', 'insights']) as area;
select is((select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_module_exclusions_area_check'),
          (select 'CHECK ((area = ANY (ARRAY[' || string_agg(quote_literal(area) || '::text', ', ') || '])))' from areas),
          'the walk knows every area: a new one is added here too');

-- ================================================================================ 1. every table
create temp table tables as
select c.relname::text as t,
       exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and not a.attisdropped) as by_branch
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and has_table_privilege('authenticated', c.oid, 'select')
  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname in ('branch_id', 'job_id') and not a.attisdropped);

-- How many of the clinic's rows of a table this person reads (no person: how many there are).
create function pg_temp.clinic_rows(p_user uuid, p_t text, p_by_branch boolean) returns bigint language plpgsql as $$
declare v bigint;
begin
  if p_user is not null then
    perform pg_temp.login_as(p_user);
    perform set_config('role', 'authenticated', true);
  end if;
  execute format('select count(*) from public.%I x where %s', p_t,
    case when p_by_branch then 'x.branch_id = ''d1b00000-0000-4000-8000-000000000001'''
         else 'x.job_id in (select id from pg_temp.clinic_jobs)' end) into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create temp table seen (who text, t text, n bigint);
insert into seen select 'there', t, pg_temp.clinic_rows(null, t, by_branch) from tables;
insert into seen select 'one', t, pg_temp.clinic_rows(:u_one, t, by_branch) from tables;
insert into seen select 'two', t, pg_temp.clinic_rows(:u_two, t, by_branch) from tables;
do $$
declare a text;
begin
  for a in select area from areas loop
    perform pg_temp.limit_to(array[a]);
    insert into seen select a, t, pg_temp.clinic_rows('d1c00000-0000-4000-8000-0000000007c1', t, by_branch) from tables;
  end loop;
  perform pg_temp.limit_to(array(select area from areas));
  insert into seen select 'every', t, pg_temp.clinic_rows('d1c00000-0000-4000-8000-0000000007c1', t, by_branch) from tables;
  perform pg_temp.limit_to('{}');
end;
$$;

select is((select string_agg(t, ' ' order by t) from seen where who = 'two' and n = 0),
          'sms_log',
          'tables where this walk proves nothing (no clinic row that this person reads even without a limit)');
select is((select string_agg(t, ' ' order by t) from seen where who = 'one' and n > 0),
          'appointment_settings attachments branch_pincodes customer_memberships membership_entries point_entries '
          || 'promoter_pay_lines quick_entry_button_branches referrals voucher_uses wallet_entries',
          'someone who works elsewhere reads no row of the clinic, except settings and what follows a customer (DL-5244)');
select is((select string_agg(t, ' ' order by t) from seen where who = 'every' and n > 0),
          'activity_log appointment_settings attachments branch_holidays branch_hours branch_managers branch_pincodes '
          || 'branch_workspaces customer_memberships membership_entries point_entries quick_entry_button_branches referrals '
          || 'staff_branches staff_module_exclusions voucher_uses wallet_entries',
          'with every area off at the clinic, only staff, settings, the activity log and what follows a customer stay');
select is((select string_agg(x.who || ': ' || x.list, '; ' order by x.who) from (
             select s.who, string_agg(s.t, ' ' order by s.t) as list
             from seen s join seen w on w.t = s.t and w.who = 'two' and w.n > 0
             where s.who in (select area from areas) and s.n = 0 group by s.who) x),
          'earnings: incentive_disputes incentive_lines recurring_incentive_overrides; field: driver_location_points location_points; insights: '
          || 'reconciliation_rows reconciliation_uploads; jobs: appointment_slots complaints incentive_job_shares '
          || 'job_assignments job_custom_values job_notes job_stage_history job_value_changes jobs location_changes message_log next_step_answers '
          || 'offline_changes offline_conflicts recurring_plan_calls recurring_plan_changes recurring_plans recycle_bin '
          || 'trips urgent_surcharges; leads: lead_calls leads; loyalty: compensations urgent_surcharges; messages: '
          || 'ratings; money: bill_photo_checks cash_handover_attempts cash_handovers cash_limit_overrides day_closes delivery_fees invoice_rows '
          || 'job_payment_choices payments short_payments',
          'each area takes exactly its own tables away');

-- Whose area each table is. A new table with a location or an order is named here too, so nobody can
-- forget to say what switches it off.
create temp table homes (area text, tables text);
insert into homes values
  ('jobs', 'appointment_slots attachments complaints follow_up_items incentive_job_shares job_assignments job_custom_values job_notes job_stage_history job_value_changes jobs location_changes '
           || 'message_log next_step_answers offline_changes offline_conflicts recurring_plan_calls recurring_plan_changes recurring_plans recycle_bin sms_log trips'),
  ('leads', 'leads lead_calls'),
  ('field', 'driver_location_points location_points vehicle_branches external_driver_branches'),
  ('money', 'bill_photo_checks cash_handover_attempts cash_handovers cash_limit_overrides day_closes delivery_fees invoice_rows job_payment_choices payments short_payments wallet_entries'),
  ('loyalty', 'compensations customer_memberships membership_entries point_entries promoter_pay_lines referrals urgent_surcharges voucher_uses'),
  ('earnings', 'driver_payouts incentive_disputes incentive_lines recurring_incentive_overrides'),
  ('messages', 'ratings'),
  ('insights', 'reconciliation_rows reconciliation_uploads'),
  ('none: staff, settings and the activity log', 'activity_log appointment_settings branch_holidays branch_hours branch_managers branch_pincodes '
           || 'branch_workspaces quick_entry_button_branches staff_branches staff_module_exclusions');
create temp table home_of as select h.area, x.t from homes h, regexp_split_to_table(h.tables, ' ') x(t);
select is((select string_agg(coalesce(tb.t, '(gone) ' || h.t), ' ' order by coalesce(tb.t, h.t)) from tables tb full join home_of h on h.t = tb.t
           where tb.t is null or h.t is null), null, 'every table with a location or an order is named under the area that switches it off');
select is((select string_agg(h.area || ': ' || h.t, ', ' order by h.area, h.t)
           from home_of h join seen s on s.who = h.area and s.t = h.t where s.n > 0),
          'earnings: driver_payouts, field: external_driver_branches, field: vehicle_branches, jobs: attachments, jobs: follow_up_items, '
          || 'loyalty: customer_memberships, loyalty: membership_entries, loyalty: point_entries, loyalty: promoter_pay_lines, '
          || 'loyalty: referrals, loyalty: voucher_uses, money: wallet_entries', 'what is still read of an area''s own tables while it is off (DL-5244)');

-- ================================================================================ 2. every read
-- What to look for: the ids of the clinic's rows, by area, and the amounts of the order above.
create temp table marks (area text, src text, mark text);
create temp table area_tables (area text, tables text);
insert into area_tables values
  ('jobs', 'appointment_slots complaints job_assignments job_stage_history jobs location_changes message_log trips recurring_plans recycle_bin'),
  ('leads', 'leads lead_calls'),
  ('money', 'cash_handover_attempts cash_handovers delivery_fees invoice_rows payments'),
  ('loyalty', 'compensations voucher_uses point_entries customer_memberships membership_entries referrals promoter_pay_lines'),
  ('earnings', 'incentive_lines incentive_disputes driver_payouts'),
  ('field', 'location_points'),
  ('messages', 'ratings'),
  ('insights', 'reconciliation_uploads');
do $$
declare r record;
begin
  for r in select a.area, x.t, tb.by_branch from area_tables a, regexp_split_to_table(a.tables, ' ') x(t) join tables tb on tb.t = x.t loop
    execute format('insert into marks select %L, %L, x.id::text from public.%I x where %s', r.area, r.t, r.t,
      case when r.by_branch then 'x.branch_id = ''d1b00000-0000-4000-8000-000000000001''' else 'x.job_id in (select id from clinic_jobs)' end);
  end loop;
end;
$$;
-- The demo data uses some ids twice (a role and an order): those say nothing.
delete from marks where mark in (select id::text from public.roles union select id::text from public.staff_profiles
                                 union select id::text from public.workspaces union select id::text from public.customers);
insert into marks values ('money', 'amounts', '.17'), ('messages', 'ratings', 'WALK-RATING'),
                         ('field', 'where somebody is', '.913713'), ('field', 'where somebody is', '.313713');
insert into marks select 'earnings', 'staff promoter pay', id::text from public.promoter_pay_lines
where branch_id = :a_branch_parent and staff_id is not null;
-- The amounts end in .17 and .40, their sums in .57, .34 and .74, and all are at least 100: no time of day looks like that.
create function pg_temp.shows(p_answer text, p_mark text) returns boolean language sql immutable as $$
  select case when p_mark = '.17' then p_answer ~ '[0-9]{3,}\.(17|40|57|34|74)\M' else position(p_mark in p_answer) > 0 end $$;

-- What each argument is given: the clinic, its orders, their customers and so on.
create temp table given (arg text, val text);
insert into given
select 'p_job_id', id::text from clinic_jobs
union all select 'p_branch_id', :a_branch_parent
union all select distinct 'p_customer_id', customer_id::text from public.jobs where id in (select id from clinic_jobs) and customer_id is not null
union all select distinct 'p_trip_id', trip_id::text from public.jobs where id in (select id from clinic_jobs) and trip_id is not null
union all select 'p_workspace_id', id::text from public.workspaces where tenant_id = :tenant_a
union all select 'p_lead_id', id::text from public.leads where branch_id = :a_branch_parent
union all select a, id::text from public.complaints, unnest(array['p_id', 'p_complaint_id']) a where branch_id = :a_branch_parent
union all select 'p_item_id', id::text from public.follow_up_items where branch_id = :a_branch_parent
union all select 'p_plan_id', id::text from public.recurring_plans where branch_id = :a_branch_parent
union all select 'p_attempt_id', id::text from public.cash_handover_attempts where branch_id = :a_branch_parent
union all select 'p_announcement_id', id::text from public.announcements where tenant_id = :tenant_a
union all select 'p_rule_id', id::text from public.incentive_rules where tenant_id = :tenant_a
union all select 'p_voucher_id', id::text from public.vouchers where tenant_id = :tenant_a
union all select 'p_document_id', id::text from public.staff_documents where tenant_id = :tenant_a
union all select 'p_driver_id', id::text from public.external_drivers where tenant_id = :tenant_a
union all select 'p_staff_id', id::text from public.staff_profiles where tenant_id = :tenant_a and id not in (:u_one, :u_two)
union all select a, app.tenant_today(:tenant_a)::text from unnest(array['p_day', 'p_from']) a
union all select distinct 'p_mobile', mobile from public.customers where tenant_id = :tenant_a
-- Every report, and an own report of each kind with every column it can have (M5).
union all select 'p_key', report_key from app.reports where not is_base and report_key <> 'customer_360'
union all select 'p_base', regexp_replace(report_key, '^base_', '') from app.reports where is_base
union all select 'p_columns', array_agg(c.column_key order by c.sort_order)::text from app.report_columns c join app.reports r using (report_key) where r.is_base group by c.report_key;

create temp table calls (n serial, f text, q text);
do $$
declare
  r record;
  v_calls text[];
  v_type text;
  v_vals text[];
begin
  for r in select p.proname, p.pronargs, p.pronargdefaults, p.proargnames, p.proargtypes::oid[] as types
           from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.provolatile <> 'v' and p.prokind = 'f'
             and has_function_privilege('authenticated', p.oid, 'execute') loop
    v_calls := array[''];
    for k in 1 .. r.pronargs loop
      v_type := format_type(r.types[k - 1], null);
      select array_agg(format('%s => %L::%s', r.proargnames[k], g.val, v_type)) into v_vals from given g where g.arg = r.proargnames[k];
      if v_vals is null then
        continue when k > r.pronargs - r.pronargdefaults;
        v_vals := array[format('%s => %s::%s', r.proargnames[k], case when v_type = 'jsonb' then '''{}''' else 'null' end, v_type)];
      end if;
      select array_agg(c || case when c = '' then '' else ', ' end || v) into v_calls from unnest(v_calls) c, unnest(v_vals) v;
    end loop;
    insert into calls (f, q)
    select r.proname || coalesce(' ' || substring(c from 'p_(?:key|base) => ''([a-z0-9_]+)'''), ''), format('select string_agg(x::text, '' '') from public.%I(%s) x', r.proname, c) from unnest(v_calls) c;
  end loop;
end;
$$;
insert into calls (f, q) -- the report of one customer needs the customer
select 'report_run customer_360', format('select string_agg(x::text, '' '') from public.report_run(''customer_360'', %L) x', jsonb_build_object('customer_id', val))
from given where arg = 'p_customer_id';
create function pg_temp.answer(p_user uuid, p_q text) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_q into v;
  exception when others then
    v := 'refused: ' || sqlerrm;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v, '');
end;
$$;
create temp table answers (who text, n integer, a text);
insert into answers select 'one', n, pg_temp.answer(:u_one, q) from calls;
insert into answers select 'two', n, pg_temp.answer(:u_two, q) from calls;
do $$
declare v_area text;
begin
  for v_area in select area from areas loop
    perform pg_temp.limit_to(array[v_area]);
    insert into answers select v_area, n, pg_temp.answer('d1c00000-0000-4000-8000-0000000007c1', q) from calls;
  end loop;
  perform pg_temp.limit_to('{}');
end;
$$;
-- Which functions show a mark they were not given themselves.
create temp table shown as
select distinct a.who, c.f, m.area, m.src from answers a join calls c on c.n = a.n join marks m on pg_temp.shows(a.a, m.mark)
where position(m.mark in c.q) = 0 or m.mark = '.17';

select is((select string_agg(distinct f, ' ' order by f) from answers a join calls c on c.n = a.n
           where a.who = 'two' and not exists (select 1 from answers b join calls d on d.n = b.n where b.who = 'two' and d.f = c.f and b.a not like 'refused:%')),
          'access_username_check company_downloads driver_pay_preview '
          || 'earnings_preview field_job incentive_calculator merge_customers_preview',
          'reads that only refuse this person, so the walk says nothing about them');
select is((select string_agg(f, ' ' order by f) from (
             select c.f from answers a join calls c on c.n = a.n where a.who = 'two' and a.a not like 'refused:%'
             group by c.f having bool_and(btrim(a.a) in ('', '[]', '{}', 'null', 'false', '0'))) x),
          'access_role_two_factor access_sessions ai_activity appointment_free_slots appointment_places appointments_calendar '
          || 'customer_list_extras dashboard_access earnings_leavers earnings_settle_preview leaderboard money_attempt my_ai_menu my_landing_path my_password_recovery '
          -- leaderboard is off until the Owner turns it on, next_steps needs an order and scorecard_orders a figure at one
          -- location: their own limits are in 99_m9_scorecards, 99_m9_review and 99_m9_next_steps.
          || 'my_suspended_company next_steps offers_free_delivery_for organisation_ids own_report_list own_report_run owner_handover_mine pay_later_settings platform_tenant_list platform_tenant_modules platform_users_list '
          -- reconciliation_may_download answers only yes or no; its own test is in 99_m6_matching_file.
          || 'reconciliation_may_download report_files route_batch_candidates scorecard_orders sign_in_rules staff_document_views', 'reads that give this person an empty answer, so the walk says nothing about them either');
select is((select string_agg(m.src, ' ' order by m.src) from (select distinct area, src from marks) m
           where not exists (select 1 from shown s where s.who = 'two' and s.area = m.area and s.src = m.src)),
          'appointment_slots job_assignments job_stage_history location_points membership_entries message_log '
          || 'reconciliation_uploads recycle_bin',
          'rows that no read shows (their table is walked above); all others do show without a limit');
select is((select string_agg(f || ' (' || src || ')', ', ' order by f, src) from shown where who = 'one'),
          'customer_gifts (jobs), customer_memberships_read (customer_memberships), pay_later_customer (jobs), pay_later_customer (payments), '
          || 'points_customer (jobs), points_customer (point_entries), promoter_pay_list (jobs), promoter_pay_list '
          || '(promoter_pay_lines), promoter_pay_list (staff promoter pay)',
          'someone who works elsewhere is shown nothing of the clinic, except what follows a customer (DL-5244)');
select is((select string_agg(f || ' (' || src || ')', ', ' order by f, src) from shown where who = 'money' and area = 'money'),
          'activity_log_page (cash_handover_attempts), activity_log_page (cash_handovers), activity_log_page '
          || '(delivery_fees), activity_log_page (invoice_rows), activity_log_page (payments), dashboard_day (amounts), '
          -- The staff pay in "report_run incentives" happens to end in .74: it belongs to Staff pay, which is on here.
          || 'dashboard_more (amounts), dashboard_range (amounts), pay_later_customer (payments), points_for_job (payments), '
          || 'report_campaigns (amounts), report_run campaigns (amounts), report_run incentives (amounts)', 'Money off: no payment, invoice or amount of the clinic, except on the customer''s own Pay Later page');
select is((select string_agg(f || ' (' || src || ')', ', ' order by f, src) from shown where who = 'loyalty' and area = 'loyalty'),
          'customer_memberships_read (customer_memberships), points_customer (point_entries), promoter_pay_list '
          || '(promoter_pay_lines)', 'Loyalty off: only the customer''s own points and memberships, and promoter pay through Staff pay');
select is((select string_agg(f || ' (' || src || ')', ', ' order by f, src) from shown where who = 'earnings' and area = 'earnings'),
          'driver_pay_job (driver_payouts), driver_pay_payouts (driver_payouts)', 'Staff pay off: only what an outside driver is paid, for whoever sends orders out');
select is((select string_agg(f || ' (' || src || ')', ', ' order by f, src) from shown where who = 'jobs' and area = 'jobs'),
          'activity_log_page (jobs), activity_log_page (trips), customer_gifts (jobs), dashboard_day (jobs), dashboard_range (jobs), driver_pay_payouts (jobs), earnings_lines (jobs), '
          || 'money_bills_to_check (jobs), money_day_close_preview (jobs), money_holder_detail (jobs), pay_later_customer (jobs), points_customer (jobs), promoter_pay_list (jobs), vouchers_for_job (jobs)',
          'Jobs off: only the order number beside a payment, points, a given voucher or pay, and on the day close (finished or not, DL-5721)');
select is((select string_agg(who || ': ' || f || ' (' || src || ')', ', ' order by who, f, src) from shown
           where who = area and who in ('leads', 'field', 'messages', 'insights')),
          null, 'Leads, Field, Messages, Insights off: nothing');

-- ================================================================================ 3. an order they put themselves on
-- Whoever sends orders out can put themselves on any order. That must not open what is off for them;
-- an order somebody else gave them stays theirs.
-- Every single area, then two at once, then all of them: one area must never give back another.
create temp table own_order (who text, off text, a text);
-- "all", "none" or "some" of these.
create function pg_temp.of(variadic p boolean[]) returns text language sql immutable as $$
  select case when bool_and(coalesce(x, false)) then 'all' when bool_or(x) then 'some' else 'none' end from unnest(p) x $$;
-- Does this give an answer? Refused ("not found", "not allowed") is a no; anything else that goes wrong is shown.
create function pg_temp.opens(p_expression text) returns boolean language plpgsql as $$
declare v boolean;
begin
  execute format('select (%s)', replace(p_expression, 'ORDER', quote_literal((select id from pg_temp.o where not is_done)) || '::uuid')) into v;
  return coalesce(v, false);
exception when no_data_found or insufficient_privilege then
  return false;
end;
$$;
create function pg_temp.look(p_who text) returns void language plpgsql as $$
declare v_off text; v text;
begin
  for v_off in select unnest(array['money', 'loyalty', 'field', 'jobs', 'jobs money', 'jobs loyalty', 'field jobs', 'field money',
                                   'jobs leads field money loyalty earnings messages insights']) loop
    perform pg_temp.limit_to(string_to_array(v_off, ' '));
    perform pg_temp.login_as('d1c00000-0000-4000-8000-0000000007c1');
    perform set_config('role', 'authenticated', true);
    v := concat_ws(', ',
      'order ' || pg_temp.of(pg_temp.opens('exists (select 1 from public.jobs where id = ORDER)')),
      'money ' || pg_temp.of(pg_temp.opens('public.money_job_panel(ORDER) is not null'), pg_temp.opens('public.money_job_payment(ORDER) is not null'),
        pg_temp.opens('exists (select 1 from public.payments where job_id = ORDER)'),
        pg_temp.opens('exists (select 1 from public.invoice_rows where job_id = ORDER)'),
        pg_temp.opens('exists (select 1 from public.delivery_fees where job_id = ORDER)')),
      'loyalty ' || pg_temp.of(pg_temp.opens('public.points_for_job(ORDER) is not null'), pg_temp.opens('public.vouchers_for_job(ORDER) is not null'),
        pg_temp.opens('public.offers_job_panel(ORDER) is not null'), pg_temp.opens('public.referral_for_job(ORDER) is not null')),
      'road ' || pg_temp.of(pg_temp.opens('public.field_job(ORDER) is not null'),
        pg_temp.opens('position((ORDER)::text in public.field_home()::text) > 0'),
        pg_temp.opens('position((ORDER)::text in public.field_offline_pack()::text) > 0')),
      'place ' || pg_temp.of(pg_temp.opens('public.field_dispatch_options(ORDER) -> ''location'' <> ''null''::jsonb')));
    perform set_config('role', 'none', true);
    insert into own_order values (p_who, v_off, v);
  end loop;
  perform pg_temp.limit_to('{}');
end;
$$;
grant select on o to authenticated;
update public.tenant_settings set is_offline_mode_on = true where tenant_id = :tenant_a;
select pg_temp.look('not on it');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, id, :u_two, 'accompanying', :u_two from o where not is_done;
select pg_temp.look('put themselves on it');
set local session_replication_role = replica;
update public.job_assignments set created_by = :a_owner where staff_id = :u_two;
set local session_replication_role = origin;
select pg_temp.look('was given it');
delete from public.job_assignments where staff_id = :u_two;
update public.jobs set driver_staff_id = :u_two where id in (select id from o where not is_done);
select pg_temp.look('driver who also sends orders out');
update public.jobs set driver_staff_id = :a_field2 where id in (select id from o where not is_done);
update public.tenant_settings set is_offline_mode_on = false where tenant_id = :tenant_a;
select is((select string_agg(off || ' off: ' || a, '; ' order by off) from own_order where who = 'not on it'),
          'field off: order all, money all, loyalty all, road none, place none; '
          || 'field jobs off: order none, money some, loyalty some, road none, place none; '
          || 'field money off: order all, money none, loyalty all, road none, place none; '
          || 'jobs off: order none, money some, loyalty some, road none, place none; '
          || 'jobs leads field money loyalty earnings messages insights off: order none, money none, loyalty none, road none, place none; '
          || 'jobs loyalty off: order none, money some, loyalty none, road none, place none; '
          || 'jobs money off: order none, money none, loyalty some, road none, place none; '
          || 'loyalty off: order all, money all, loyalty none, road none, place all; '
          || 'money off: order all, money none, loyalty all, road none, place all',
          'an order that is not theirs: each area off closes its own part, and two off never open what one closes');
select is((select string_agg(x.who || ', ' || x.off || ' off: ' || x.a, '; ' order by x.who, x.off)
           from own_order x join own_order n on n.off = x.off and n.who = 'not on it'
           where x.who in ('put themselves on it', 'driver who also sends orders out')
             and (split_part(x.a, ', road', 1) <> split_part(n.a, ', road', 1)
                  or (x.off ~ '(jobs|field)' and split_part(x.a, ', road', 2) <> split_part(n.a, ', road', 2)))),
          null, 'putting yourself on an order opens nothing that is off for you');
select is((select string_agg(off || ' off: ' || a, '; ' order by off) from own_order
           where who = 'was given it' and a not like 'order all, money all, loyalty all, road all, %'),
          null, 'an order somebody else gave you stays yours, whatever is off');
select is((select string_agg(off, ', ' order by off) from own_order where who = 'was given it' and off !~ 'jobs' and a !~ 'place all'), null,
          'and so does where its field person is');
-- ================================================================================ 4. who is told
select is((select string_agg(n.nspname || '.' || p.proname, ' ' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('app', 'public') and p.prosrc ~ 'public\.(branch_managers|role_permissions|staff_branches)'
             and (p.prosrc ~ 'app\.notify\(' or p.proretset) and p.prosrc !~ 'staff_area_off_at'),
          'app.admin_save_staff app.ann_recipients app.auth_lock_staff app.earnings_team_choices app.incentive_calc_rules app.run_money_reminders public.set_job_dispatch public.staff_directory',
          'whoever is told because of their role or location is asked about the area first; the others tell people about themselves or their own account, or only name the staff of their own locations');
create temp table told (off text, who text, n bigint);
do $$
declare v_off text;
begin
  for v_off in select unnest(array['', 'money', 'jobs', 'loyalty']) loop
    perform pg_temp.limit_to(case when v_off = '' then '{}'::text[] else array[v_off] end);
    insert into told
    select v_off, x.who, count(*) from (
      select 'managers, money' as who, s from app.money_branch_managers('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'money') s
      union all select 'view all cash', s from app.branch_staff_with('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'money.view_all_cash') s
      union all select 'compensation', s from app.branch_staff_with('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'loyalty.approve_compensation') s
      union all select 'order queue', s from app.job_queue_watchers('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001') s) x
    where x.s = 'd1c00000-0000-4000-8000-0000000007c1' group by x.who;
  end loop;
  perform pg_temp.limit_to('{}');
end;
$$;
select is((select string_agg(off || ': ' || list, '; ' order by off) from (select off, string_agg(who, ', ' order by who) as list from told group by off) x),
          ': compensation, managers, money, order queue, view all cash; jobs: compensation, managers, money, view all cash; '
          || 'loyalty: managers, money, order queue, view all cash; money: compensation, order queue',
          'each alert goes to the people whose area is on');
select pg_temp.limit_to(array['money']);
select app.run_money_reminders((current_date + 1)::timestamp at time zone 'Asia/Kolkata' + interval '9 hours');
select is((select count(*) from public.notifications where recipient_staff_id = :u_two and event_key like 'money.%'), 0::bigint,
          'the day-end reminder does not reach the clinic''s manager while Money is off for them');
select pg_temp.limit_to('{}');
select app.run_money_reminders((current_date + 1)::timestamp at time zone 'Asia/Kolkata' + interval '10 hours');
select isnt((select count(*) from public.notifications where recipient_staff_id = :u_two and event_key like 'money.%'), 0::bigint,
            'and it does once Money is on');

-- ================================================================================ 5. every save on an order
-- Every action that loads an order. Asked for an open order of the clinic: past the location check
-- without a limit ("yes"), refused with that area off, and refused for someone who works elsewhere.
create temp table saves (n serial, area text, f text, args text);
insert into saves (area, f, args) values
  ('money', 'app.money_add_invoice_row', '{"invoice_number": "W-2", "amount": "10"}'),
  ('money', 'app.money_correct_invoice_row', '{"row_id": "@row", "amount": "10", "direction": "plus"}'),
  ('money', 'app.money_correct_payment', '{"payment_id": "@pay", "amount": "10", "direction": "minus"}'),
  ('money', 'app.money_mark_no_invoice', '{}'),
  ('money', 'app.money_set_delivery_fee', '{"is_customer_paying": true, "amount": "10"}'),
  ('money', 'app.money_set_invoice_number', '{"row_id": "@row", "invoice_number": "W-3"}'),
  ('money', 'app.money_set_invoice_number', '{"row_id": "@donerow", "invoice_number": "W-4"}'),
  ('money', 'app.money_set_payment_choice', '{"is_advance": true}'),
  ('money', 'app.money_record_payment', '{"kind": "refund", "amount": "10", "payment_mode_id": "@cash"}'),
  ('money', 'app.money_complete_and_collect', '{"payments": [{"amount": "10", "payment_mode_id": "@cash"}], "expected_balance": "@balance"}'),
  ('money', 'app.money_override_driver_limit', '{"external_driver_id": "@driver"}'),
  ('money', 'app.driver_pay_record_tip', '{"amount": "10", "payment_mode_id": "@cash"}'),
  ('money', 'app.points_give_back_action', '{"payment_id": "@pointspay", "points": "1"}'),
  ('loyalty', 'app.points_give_back_action', '{"payment_id": "@pointspay", "points": "1"}'),
  ('loyalty', 'app.points_advance_to_points', '{"points": "1"}'),
  ('loyalty', 'app.points_redeem', '{"points": "1"}'),
  ('loyalty', 'app.points_redeem_job', '{}'),
  ('loyalty', 'app.points_send_code', '{}'),
  ('loyalty', 'app.referrals_record', '{}'),
  ('loyalty', 'app.referrals_cancel', '{"referral_id": "@referral"}'),
  ('money', 'app.voucher_apply', '{"voucher_id": "@voucher", "bill_amount": "100"}'),
  ('money', 'app.voucher_remove', '{}'),
  ('loyalty', 'app.voucher_apply', '{"voucher_id": "@voucher", "bill_amount": "100"}'),
  ('loyalty', 'app.voucher_remove', '{}'),
  ('loyalty', 'app.offers_set_urgent_core', '{"is_urgent": true}'),
  ('loyalty', 'app.membership_visit', '{}'),
  ('jobs', 'app.earnings_set_job_shares', '{"shares": []}');
update saves s set args = replace(replace(replace(replace(replace(replace(replace(replace(replace(s.args,
    '@donerow', (select r.id::text from public.invoice_rows r join o on o.id = r.job_id where o.is_done and r.invoice_number = 'WALK-1')),
    '@row', (select r.id::text from public.invoice_rows r join o on o.id = r.job_id where not o.is_done and r.invoice_number = 'WALK-1')),
    '@pointspay', 'd1f00000-0000-4000-8000-0000000007a2'),
    '@pay', (select p.id::text from public.payments p join o on o.id = p.job_id where not o.is_done and p.amount = 48613.17)),
    '@cash', (select m.id::text from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'cash')),
    '@driver', (select d.id::text from public.external_drivers d where d.tenant_id = :tenant_a order by d.id limit 1)),
    '@referral', (select x.id::text from public.referrals x where x.branch_id = :a_branch_parent limit 1)),
    '@voucher', (select v.id::text from public.vouchers v where v.tenant_id = :tenant_a order by v.id limit 1)),
    '@balance', (select b.balance_due_amount::text from o, app.money_bill_totals(:tenant_a, o.bill) b where not o.is_done));
-- The answer's name: "ok", or the refusal's. The save itself is always undone.
create function pg_temp.ask_door(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v_hint text; v_state text; v_msg text;
begin
  perform pg_temp.login_as(p_user);
  begin
    execute p_sql;
    raise exception 'undo' using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then
    return 'ok';
  when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_msg = message_text;
    return case when v_hint ~ '^[a-z_]+$' then v_hint else 'error ' || v_state || ' ' || v_msg end;
  end;
end;
$$;
create temp table tried as
select s.*, format('select %s(%L::jsonb%s)', s.f,
         jsonb_build_object('job_id', (select id from o where not is_done), 'request_key', gen_random_uuid(), 'reason', 'Walk') || s.args::jsonb,
         case when s.f = 'app.membership_visit' then $$, 'visit_used'$$ else '' end) as q,
       null::text as two, null::text as off, null::text as one
from saves s;
update tried set two = pg_temp.ask_door(:u_two, q);
update tried set one = pg_temp.ask_door(:u_one, q);
do $$
declare v_area text;
begin
  for v_area in select area from areas loop
    perform pg_temp.limit_to(array[v_area]);
    update tried set off = pg_temp.ask_door('d1c00000-0000-4000-8000-0000000007c1', q) where area = v_area;
  end loop;
  perform pg_temp.limit_to('{}');
end;
$$;
select is((select string_agg(f || ' (' || area || '): ' || two, ', ' order by n) from tried where two in ('not_allowed', 'not_found') or two like 'error%'),
          null, 'without a limit every save gets past the location check, so the next two say something');
select is((select string_agg(f || ' (' || area || '): ' || off, ', ' order by n) from tried where off not in ('not_allowed', 'not_found', 'edit_window_closed')),
          null, 'with its area off at the clinic, every save on the clinic''s order is refused');
select is((select string_agg(f || ' (' || area || '): ' || one, ', ' order by n) from tried where one not in ('not_allowed', 'not_found')),
          'app.referrals_cancel (loyalty): ok', 'and for someone who works elsewhere');

-- The order's own actions (Jobs): refused with Jobs off, and for someone who works elsewhere.
create temp table job_doors as
select p.oid, n.nspname || '.' || p.proname as f,
       format('select %I.%I(%s)', n.nspname, p.proname, (
         select string_agg(case when a.name = 'p_job_id' then quote_literal((select id from o where not is_done)) || '::uuid'
                                else 'null::' || format_type(a.type, null) end, ', ' order by a.i)
         from unnest(p.proargnames, p.proargtypes::oid[]) with ordinality a(name, type, i))) as q,
       null::text as one, null::text as off
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('app', 'public') and p.provolatile = 'v' and p.proargnames @> array['p_job_id'] and not p.proretset
  and p.prosrc ~ '(can_see_job|jobs_load|money_load_job|msg_load_job)\(';
update job_doors set one = pg_temp.ask_door(:u_one, q);
select pg_temp.limit_to(array['jobs']);
update job_doors set off = pg_temp.ask_door(:u_two, q);
select pg_temp.limit_to('{}');
select is((select string_agg(f || ': ' || one || ' / ' || off, ', ' order by f) from job_doors
           where one not in ('not_allowed', 'not_found', 'job_not_found') or off not in ('not_allowed', 'not_found', 'job_not_found')),
          null, 'an order''s own actions are refused too, with Jobs off and for someone who works elsewhere');

-- A new action that loads an order belongs in one of the two lists above.
-- app.driver_pay_enter: whoever settles driver pay (Money) or sends the order out (Jobs) may, so it closes with both off;
-- 99_m4b_dispatch asks it with each area off.
select is((select string_agg(n.nspname || '.' || p.proname, ' ' order by n.nspname, p.proname)
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('app', 'public') and p.provolatile = 'v' and p.prosrc ~ '(can_see_job|jobs_load|money_load_job|msg_load_job)\('
             and p.oid not in (select oid from job_doors) and n.nspname || '.' || p.proname not in (select f from saves)),
          'app.bill_photo_looked_at app.complaints_create_redo app.driver_pay_enter app.earnings_correct_team app.field_extras_checklist_photo_add app.field_extras_checklist_photo_remove '
          || 'app.field_extras_log_outside app.jobs_create_entry app.locate_attach app.locate_new_link app.locate_revoke '
          || 'app.locate_set_point app.offline_apply app.remove_job_file app.remove_job_note app.remove_order_upload '
          || 'app.smsopt_cancel_with_code app.smsopt_rating_sms app.smsopt_tracking_sms app.trip_send_rest', 'actions that load an order in another way, each looked at by hand');

select * from finish();
rollback;
