-- Phase 3 step 7 (section 8): free delivery, the urgent surcharge and late-delivery compensation.
-- Cards TC-P3M7-01 to TC-P3M7-06; DL-1420 to DL-1439. Separation of urgent_surcharges runs in
-- 10_separation and its append-only guard in 00_catalogue; this file checks the door, the money
-- effects, who may do what, repeats and a second company.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''

-- One door call as a person, exactly as the server makes it. Returns 'ok' or the refusal's key.
create function pg_temp.o(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.offers_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
-- The same, returning the door's data.
create function pg_temp.od(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.offers_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
-- A money door call as a person: 'ok' or the refusal's key.
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  begin
    perform pg_temp.money(p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  return 'ok';
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.as_role(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text; v_n bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'rows ' || v_n;
end;
$$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.total(p_number text) returns numeric
language sql as $$
  select t.grand_total_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
-- A new open job of tenant A (customer 1), optionally in a trip.
create function pg_temp.new_job(p_number text, p_ws uuid, p_trip uuid default null, p_tag text default 'new') returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, address_id, is_at_customer_home,
                           requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_trip, p_number,
          'd1d00000-0000-4000-8000-000000000001',
          (select a.id from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000001' limit 1),
          false, current_date, 'Delivery offers test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  return v;
end;
$$;
-- Finishes a job as the test runner: dispatched some minutes before now, completed now.
create function pg_temp.finish(p_number text, p_minutes integer) returns void
language plpgsql as $$
begin
  update public.jobs set dispatched_at = now() - make_interval(mins => p_minutes) where job_number = p_number;
  update public.jobs set completed_at = now(),
         stage_id = (select s.id from public.workspace_stages s join public.jobs j on j.workspace_id = s.workspace_id
                     where j.job_number = p_number and s.tag = 'completed')
  where job_number = p_number;
end;
$$;
create function pg_temp.settings(p_ws uuid, p_extra jsonb) returns jsonb
language sql as $$
  select jsonb_build_object('workspace_id', p_ws, 'promised_minutes', '60', 'compensation_kind', 'none',
                            'needs_approval', true, 'urgent_surcharge_amount', '0') || p_extra
$$;

-- ======================================================================== the door and the tables
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname in ('offers_set_urgent', 'offers_add_free_delivery', 'offers_remove_free_delivery',
                                            'offers_decide_compensation', 'offers_save_settings', 'offers_give_compensation',
                                            'run_free_delivery_alerts', 'offers_amount')
    and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no delivery offers action can be called directly by a signed-in user');
select ok(not has_function_privilege('authenticated', 'public.offers_action(uuid, inet, text, jsonb)', 'execute'),
          'the door is for the server only');
select is(pg_temp.as_role(:a_owner, format($$insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent,
            amount, business_date, request_key) values (%L, %L, %L, %L, true, 10, current_date, gen_random_uuid())$$,
            :tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'))), '42501',
          'a signed-in Owner cannot write an urgent surcharge directly');
select is(pg_temp.as_role(:a_owner, format('update public.jobs set is_urgent = true where id = %L', pg_temp.job('LS-000001'))),
          '42501', 'nor mark a job urgent directly');
select throws_ok(format('update public.jobs set is_urgent = true where id = %L', pg_temp.job('LS-000001')), '42501', null,
                 'even trusted code cannot set Urgent without an urgent surcharge row');
select is(pg_temp.as_role(:a_owner, 'update public.free_delivery_entitlements set reason = $$x$$'), '42501',
          'free delivery is changed only through the door');

-- ======================================================================== settings
select is(pg_temp.o(:a_reception, 'save_settings', pg_temp.settings(:ws_ls, '{"urgent_surcharge_amount": "50"}')),
          'not_allowed', 'reception cannot change the urgent and late settings');
select is(pg_temp.o(:a_manager, 'save_settings', pg_temp.settings(:ws_ls, '{"urgent_surcharge_amount": "50"}')),
          'not_allowed', 'nor can a branch manager (Owner-only by default)');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls,
          '{"urgent_surcharge_amount": "50", "promised_minutes": "60", "compensation_kind": "points", "compensation_points": "20"}')),
          'ok', 'the Owner saves the Lab workspace: surcharge 50, promise 60 minutes, 20 points');
select is((select row(s.urgent_surcharge_amount, s.promised_minutes, s.compensation_kind, s.compensation_points, s.needs_approval)::text
           from public.compensation_settings s where s.workspace_id = :ws_ls),
          row(50.00::numeric(14,2), 60, 'points'::text, 20.00::numeric(14,2), true)::text, 'and the row holds those values');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls, '{"promised_minutes": "3"}')), 'minutes_invalid',
          'a promise under 5 minutes is refused');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls, '{"urgent_surcharge_amount": "-5"}')), 'amount_invalid',
          'a negative surcharge is refused');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls, jsonb_build_object('compensation_kind', 'voucher',
            'compensation_voucher_id', (select id from public.vouchers where tenant_id = :tenant_b limit 1)))),
          'voucher_invalid', 'another company''s voucher cannot be chosen');
select is(pg_temp.o(:b_owner, 'save_settings', pg_temp.settings(:ws_ls, '{}')), 'not_found',
          'another company''s Owner cannot change these settings');
select is(pg_temp.read_as(:a_reception, 'select public.offers_settings()'), null,
          'DL-6220: reception may not open this settings screen, so its list answers nothing');
select is(jsonb_array_length(pg_temp.read_as(:b_owner, 'select public.offers_settings()') -> 'workspaces')
            = (select count(*) from public.workspaces where tenant_id = :tenant_b and is_active), true,
          'a company reads only its own workspaces');

-- ======================================================================== urgent surcharge
select pg_temp.new_job('LS-980001', :ws_ls);
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', true,
            'request_key', 'a7000000-0000-4000-8000-000000000001')), 'ok', 'reception marks a job Urgent');
select is((select is_urgent from public.jobs where job_number = 'LS-980001'), true, 'the job is Urgent in the queue');
select is((select amount from public.urgent_surcharges where job_id = pg_temp.job('LS-980001')), 50.00::numeric(14,2),
          'with the workspace surcharge copied onto the row');
select is(pg_temp.total('LS-980001'), 50::numeric, 'the grand total adds the surcharge on top');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-980001'))) -> 'totals' -> 'grand_total',
          '50.00'::jsonb, 'the payment panel''s grand total includes it');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', true,
            'request_key', 'a7000000-0000-4000-8000-000000000001')), 'ok', 'a double tap is answered');
select is((select count(*) from public.urgent_surcharges where job_id = pg_temp.job('LS-980001')), 1::bigint,
          'and saves nothing twice');
select is(pg_temp.o(:a_cashier, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', false,
            'request_key', 'a7000000-0000-4000-8000-000000000001')), 'request_key_used', 'another person cannot reuse the key');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls,
          '{"urgent_surcharge_amount": "80", "compensation_kind": "points", "compensation_points": "20"}')), 'ok',
          'the Owner raises the surcharge to 80');
select is(pg_temp.total('LS-980001'), 50::numeric, 'an open bill keeps the surcharge it was marked with');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', false,
            'request_key', gen_random_uuid())), 'reason_required', 'taking the surcharge off needs a reason');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', false,
            'reason', 'Customer can wait', 'request_key', gen_random_uuid())), 'ok', 'with a reason it is taken off');
select is(row((select is_urgent from public.jobs where job_number = 'LS-980001'), pg_temp.total('LS-980001'))::text,
          row(false, 0.00::numeric)::text, 'not urgent, and the surcharge is gone from the bill');
select is((select count(*) from public.urgent_surcharges where job_id = pg_temp.job('LS-980001')), 2::bigint,
          'the history stays: two rows, nothing edited');
select ok(exists (select 1 from public.activity_log a where a.action like 'money.urgent_surcharge%'
                    and a.record_id in (select id from public.urgent_surcharges where job_id = pg_temp.job('LS-980001'))
                    and a.ip_address = '198.51.100.77'::inet),
          'each change is in the activity log with the visitor address');
select is(pg_temp.o(:a_verifier, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', true,
            'request_key', gen_random_uuid())), 'not_allowed', 'a verifier cannot mark a job urgent');
select is(pg_temp.o(:b_owner, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980001'), 'is_urgent', true,
            'request_key', gen_random_uuid())), 'not_found', 'another company cannot even find the job');

-- Review S1: taking a surcharge off needs money rights on the job, not first-entry rights alone.
-- Reception here has no "Record payment" for two checks.
select pg_temp.new_job('LS-980013', :ws_ls);
update public.role_permissions rp set is_granted = false from public.roles r
where r.id = rp.role_id and r.tenant_id = :tenant_a and r.base_key = 'receptionist' and rp.permission_key = 'money.record_payment';
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980013'), 'is_urgent', true,
            'request_key', gen_random_uuid())), 'ok', 'someone who only makes first entries marks a job urgent');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980013'), 'is_urgent', false,
            'reason', 'Changed my mind', 'request_key', gen_random_uuid())), 'not_allowed',
          'but cannot take the surcharge off a job whose money they do not record');
update public.role_permissions rp set is_granted = true from public.roles r
where r.id = rp.role_id and r.tenant_id = :tenant_a and r.base_key = 'receptionist' and rp.permission_key = 'money.record_payment';
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980013'), 'is_urgent', false,
            'reason', 'Customer can wait', 'request_key', gen_random_uuid())), 'ok', 'with money rights, and a reason, it is taken off');

-- Review S2: once another job of the trip is Completed, the bill changes only as a correction.
insert into public.trips (id, tenant_id, branch_id, created_by)
values ('a7100000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, :a_reception);
select pg_temp.new_job('LS-980014', :ws_ls, 'a7100000-0000-4000-8000-000000000002');
select pg_temp.new_job('LS-980015', :ws_ls, 'a7100000-0000-4000-8000-000000000002', 'dispatched');
select pg_temp.finish('LS-980015', 10);
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980014'), 'is_urgent', true,
            'request_key', gen_random_uuid())), 'not_allowed',
          'reception cannot add a surcharge to a trip with a Completed job');
select is(pg_temp.o(:a_owner, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980014'), 'is_urgent', true,
            'request_key', gen_random_uuid())), 'reason_required', 'someone who makes corrections gives a reason');
select is(pg_temp.o(:a_owner, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-980014'), 'is_urgent', true,
            'reason', 'Customer asked for it fast', 'request_key', gen_random_uuid())), 'ok', 'and then it is saved');

-- Two jobs of one first entry (a trip): both in one call, both surcharges on the one bill.
insert into public.trips (id, tenant_id, branch_id, created_by)
values ('a7100000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, :a_reception);
select pg_temp.new_job('LS-980002', :ws_ls, 'a7100000-0000-4000-8000-000000000001');
select pg_temp.new_job('IV-980003', :ws_iv, 'a7100000-0000-4000-8000-000000000001');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_iv, '{"urgent_surcharge_amount": "30"}')), 'ok',
          'the Injection workspace charges 30');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_ids', jsonb_build_array(pg_temp.job('LS-980002'),
            pg_temp.job('IV-980003')), 'is_urgent', true, 'request_key', 'a7000000-0000-4000-8000-000000000002')), 'ok',
          'both jobs of an entry are marked in one call');
select is(pg_temp.total('LS-980002'), 110::numeric, 'the trip bill carries both surcharges (80 + 30)');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_ids', jsonb_build_array(pg_temp.job('LS-980002'),
            pg_temp.job('IV-980003')), 'is_urgent', true, 'request_key', 'a7000000-0000-4000-8000-000000000002')), 'ok',
          'repeating the entry''s call is answered');
select is((select count(*) from public.urgent_surcharges where job_id in (pg_temp.job('LS-980002'), pg_temp.job('IV-980003'))),
          2::bigint, 'and adds nothing');
update public.jobs set cancelled_at = now(), cancel_reason = 'other', cancel_reason_text = 'Test'
where job_number = 'IV-980003';
select is(pg_temp.total('LS-980002'), 80::numeric, 'a cancelled job''s surcharge leaves the bill');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('IV-980003'), 'is_urgent', false,
            'reason', 'x', 'request_key', gen_random_uuid())), 'job_ended', 'a closed job cannot change');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_ids', jsonb_build_array(pg_temp.job('LS-980002'),
            pg_temp.job('IV-980003')), 'is_urgent', false, 'reason', 'x', 'request_key', gen_random_uuid())), 'job_ended',
          'when one job of a call is refused, nothing of the call is saved');
select is((select is_urgent from public.jobs where job_number = 'LS-980002'), true, '(the first job is still urgent)');

select is(pg_temp.read_as(:a_reception, format('select public.offers_job_panel(%L)', pg_temp.job('LS-980002'))) ->> 'bill_surcharge',
          '80.00', 'the job panel shows the bill''s surcharge');
select is(pg_temp.read_as(:b_owner, format('select public.offers_job_panel(%L)', pg_temp.job('LS-980002'))), null,
          'another company reads nothing');

-- ======================================================================== free delivery
select is(pg_temp.o(:a_reception, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', 'Regular', 'request_key', gen_random_uuid())), 'not_allowed',
          'reception cannot give free delivery');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            '[]'::jsonb, 'reason', 'Regular', 'request_key', gen_random_uuid())), 'workspace_required', 'a workspace is required');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array((select id from public.workspaces where tenant_id = :tenant_b limit 1)), 'reason', 'Regular',
            'request_key', gen_random_uuid())), 'workspace_invalid', 'another company''s workspace is refused');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', 'Regular', 'ends_at', now() - interval '1 day',
            'request_key', gen_random_uuid())), 'ends_invalid', 'an end in the past is refused');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', ' ', 'request_key', gen_random_uuid())), 'reason_required', 'a reason is required');
select is(pg_temp.o(:b_owner, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', 'x', 'request_key', gen_random_uuid())), 'not_found',
          'another company cannot find the customer');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', 'Regular customer', 'request_key', 'a7000000-0000-4000-8000-000000000010')),
          'ok', 'the branch manager gives free Pharmacy delivery with no end date');
select is(pg_temp.o(:a_manager, 'add_free_delivery', jsonb_build_object('customer_id', :cust1, 'workspace_ids',
            jsonb_build_array(:ws_pd), 'reason', 'Regular customer', 'request_key', 'a7000000-0000-4000-8000-000000000010')),
          'ok', 'a double tap is answered');
select is((select count(*) from public.free_delivery_entitlements where customer_id = :cust1 and removed_at is null),
          1::bigint, 'and gives it once');

select pg_temp.new_job('PD-980004', :ws_pd);
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('PD-980004'),
            'is_customer_paying', true, 'amount', '40', 'request_key', gen_random_uuid())), 'free_delivery_active',
          'the delivery fee cannot be charged while free delivery covers the job');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('PD-980004'),
            'is_customer_paying', false, 'request_key', gen_random_uuid())), 'ok', 'switching it off is fine');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-980001'),
            'is_customer_paying', true, 'amount', '40', 'request_key', gen_random_uuid())), 'ok',
          'a workspace it does not cover still charges the fee');
select throws_ok(format($$insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount,
                          business_date, request_key, created_by) values (%L, %L, %L, %L, true, 40, current_date, gen_random_uuid(), %L)$$,
                        :tenant_a, :a_branch_parent, pg_temp.job('PD-980004'), pg_temp.job('PD-980004'), :a_owner),
                 '23514', null, 'the database refuses the fee whatever code writes it');

select is(pg_temp.read_as(:a_reception, 'select to_jsonb(public.offers_free_delivery_for($$9811100001$$))'),
          jsonb_build_array(:ws_pd), 'first entry learns the customer has free Pharmacy delivery');
select is(pg_temp.read_as(:a_verifier, 'select to_jsonb(public.offers_free_delivery_for($$9811100001$$))'), '[]'::jsonb,
          'someone without first-entry rights learns nothing');
select is(pg_temp.read_as(:b_owner, 'select to_jsonb(public.offers_free_delivery_for($$9811100001$$))'), '[]'::jsonb,
          'nor does another company with the same number');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.offers_customer(%L)', :cust1)) -> 'entitlements'),
          2, 'Customer 360 lists the live entitlement and the ended fixture one');
select is(pg_temp.read_as(:a_reception, format('select public.offers_customer(%L)', :cust1)) -> 'entitlements' -> 0 -> 'is_active',
          'true'::jsonb, 'live first');
select is(pg_temp.read_as(:b_owner, format('select public.offers_customer(%L)', :cust1)), null, 'another company reads nothing');
select is(pg_temp.read_as(:a_reception, format('select public.offers_job_panel(%L)', pg_temp.job('PD-980004'))) -> 'free_delivery',
          'true'::jsonb, 'the job panel says the bill has free delivery');

-- Ending alert, seven days before.
update public.free_delivery_entitlements set ends_at = now() + interval '5 days'
where request_key = 'a7000000-0000-4000-8000-000000000010';
select is(app.run_free_delivery_alerts(), 1, 'the nightly run alerts an entitlement ending within 7 days');
select ok(exists (select 1 from public.notifications n where n.recipient_staff_id = :a_manager
                    and n.event_key = 'customers.free_delivery_ending'), 'the person who added it is told');
select is(app.run_free_delivery_alerts(), 0, 'only once');

select is(pg_temp.o(:b_owner, 'remove_free_delivery', jsonb_build_object('entitlement_id',
            (select id from public.free_delivery_entitlements where request_key = 'a7000000-0000-4000-8000-000000000010'),
            'reason', 'x')), 'not_found', 'another company cannot remove it');
select is(pg_temp.o(:a_reception, 'remove_free_delivery', jsonb_build_object('entitlement_id',
            (select id from public.free_delivery_entitlements where request_key = 'a7000000-0000-4000-8000-000000000010'),
            'reason', 'x')), 'not_allowed', 'nor can reception');
select is(pg_temp.o(:a_manager, 'remove_free_delivery', jsonb_build_object('entitlement_id',
            (select id from public.free_delivery_entitlements where request_key = 'a7000000-0000-4000-8000-000000000010'))),
          'reason_required', 'removing needs a reason');
select is(pg_temp.o(:a_manager, 'remove_free_delivery', jsonb_build_object('entitlement_id',
            (select id from public.free_delivery_entitlements where request_key = 'a7000000-0000-4000-8000-000000000010'),
            'reason', 'Offer over')), 'ok', 'the manager removes it');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('PD-980004'),
            'is_customer_paying', true, 'amount', '40', 'reason', 'Free delivery ended', 'request_key', gen_random_uuid())), 'ok',
          'then the fee can be charged again');
select is((select count(*) from public.free_delivery_entitlements where customer_id = :cust1), 2::bigint,
          'nothing was deleted');

-- ======================================================================== late-delivery compensation
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;
select pg_temp.new_job('LS-980005', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980005', 95);
select is((select row(c.status, c.kind, c.points, c.late_minutes)::text from public.compensations c
           where c.job_id = pg_temp.job('LS-980005')),
          row('suggested'::text, 'points'::text, 20.00::numeric(14,2), 35)::text,
          'a job 35 minutes late gets a suggested 20-point compensation');
select ok(exists (select 1 from public.notifications n where n.recipient_staff_id = :a_manager
                    and n.event_key = 'loyalty.compensation_waiting' and n.record_id = pg_temp.job('LS-980005')),
          'the branch manager is asked to approve it');
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-980005')), 0::bigint,
          'no points before approval');

select pg_temp.new_job('LS-980006', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980006', 45);
select is((select count(*) from public.compensations where job_id = pg_temp.job('LS-980006')), 0::bigint,
          'a job on time gets nothing');

select is(pg_temp.read_as(:a_reception, format('select public.offers_job_panel(%L)', pg_temp.job('LS-980005')))
            -> 'compensation' -> 'can_decide', 'false'::jsonb, 'reception sees it but cannot decide');
select is(pg_temp.read_as(:a_manager, format('select public.offers_job_panel(%L)', pg_temp.job('LS-980005')))
            -> 'compensation' -> 'can_decide', 'true'::jsonb, 'the branch manager can');
select is(pg_temp.o(:a_reception, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980005')))), 'not_allowed',
          'reception cannot approve');
select is(pg_temp.o(:b_owner, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980005')))), 'not_found',
          'another company cannot find it');
select is(pg_temp.o(:a_manager, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980005')))), 'ok', 'the manager approves');
select is((select row(c.status, c.decided_by)::text from public.compensations c where c.job_id = pg_temp.job('LS-980005')),
          row('given'::text, :a_manager::uuid)::text, 'it is given, by the manager');
select is((select row(e.entry_kind, e.points, e.expires_on is not null)::text from public.point_entries e
           where e.job_id = pg_temp.job('LS-980005')),
          row('compensation'::text, 20.00::numeric(14,2), true)::text, 'the customer gets a 20-point batch that expires like earned points');
select is((select c.point_entry_id from public.compensations c where c.job_id = pg_temp.job('LS-980005')),
          (select e.id from public.point_entries e where e.job_id = pg_temp.job('LS-980005')), 'linked to the compensation');
select is(pg_temp.o(:a_manager, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980005')))), 'already_decided',
          'approving twice gives nothing twice');
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-980005')), 1::bigint, '(one batch)');

select pg_temp.new_job('LS-980007', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980007', 130);
select is(pg_temp.o(:a_manager, 'decline_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980007')))), 'reason_required',
          'declining needs a reason');
select is(pg_temp.o(:a_manager, 'decline_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980007')), 'reason', 'Customer was out')),
          'ok', 'the manager declines with a reason');
select is((select status from public.compensations where job_id = pg_temp.job('LS-980007')), 'declined', 'it is declined');
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-980007')), 0::bigint, 'with no points');
-- Review S4: a compensation still waiting when loyalty points are switched off (approved below).
select pg_temp.new_job('LS-980012', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980012', 100);

-- Without "Needs approval" it is given at once.
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_ls,
          '{"urgent_surcharge_amount": "80", "compensation_kind": "points", "compensation_points": "15", "needs_approval": false}')),
          'ok', 'the Owner switches off approval');
select pg_temp.new_job('LS-980008', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980008', 70);
select is((select row(c.status, c.decided_by is null)::text from public.compensations c where c.job_id = pg_temp.job('LS-980008')),
          row('given'::text, true)::text, 'a late job is compensated automatically');
select is((select points from public.point_entries where job_id = pg_temp.job('LS-980008') and entry_kind = 'compensation'),
          15.00::numeric(14,2), 'with 15 points');

-- Points while loyalty is off, and "None": nothing.
update public.loyalty_settings set is_loyalty_on = false where tenant_id = :tenant_a;
select pg_temp.new_job('LS-980009', :ws_ls, null, 'dispatched');
select pg_temp.finish('LS-980009', 200);
select is((select count(*) from public.compensations where job_id = pg_temp.job('LS-980009')), 0::bigint,
          'no points compensation while loyalty is off');
select is(pg_temp.o(:a_manager, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('LS-980012')))), 'loyalty_off',
          'a points compensation cannot be approved while loyalty points are off');
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-980012')), 0::bigint, '(no points)');
select pg_temp.new_job('PD-980010', :ws_pd, null, 'dispatched');
select pg_temp.finish('PD-980010', 500);
select is((select count(*) from public.compensations where job_id = pg_temp.job('PD-980010')), 0::bigint,
          'a workspace with compensation None gets nothing');

-- Voucher compensation is recorded and shown with the voucher's name.
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_pd, jsonb_build_object('compensation_kind', 'voucher',
            'compensation_voucher_id', (select id from public.vouchers where tenant_id = :tenant_a limit 1)))), 'ok',
          'the Owner chooses a voucher for late Pharmacy deliveries');
select pg_temp.new_job('PD-980011', :ws_pd, null, 'dispatched');
select pg_temp.finish('PD-980011', 90);
select is(pg_temp.o(:a_manager, 'approve_compensation', jsonb_build_object('compensation_id',
            (select id from public.compensations where job_id = pg_temp.job('PD-980011')))), 'ok', 'and a manager approves one');
select is(pg_temp.read_as(:a_manager, format('select public.offers_job_panel(%L)', pg_temp.job('PD-980011')))
            -> 'compensation' ->> 'voucher_name', 'Fixture coupon', 'the job shows which voucher was given');

select is(pg_temp.as_role(:a_owner, format('update public.compensations set status = $$given$$ where job_id = %L',
            pg_temp.job('LS-980007'))), '42501', 'a signed-in Owner cannot change a compensation directly');

-- ======================================================================== the paths nothing else runs (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.o(:a_owner, 'give_away', '{}'), 'value_invalid', 'an unknown offers action is refused');
select is(pg_temp.o(:a_owner, 'save_settings', '{"workspace_id": "x"}'), 'value_invalid', 'an id that is no id is a refusal, not a fault of the server');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_pd, '{"compensation_kind": "gift"}')), 'value_invalid', 'points, a voucher or nothing');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_pd, '{"compensation_kind": "points", "compensation_points": "100001"}')), 'points_invalid', 'at most 100,000 points');
select is(pg_temp.o(:a_owner, 'save_settings', pg_temp.settings(:ws_pd, '{"needs_approval": "maybe"}')), 'value_invalid', 'approval is on or off');
create temp table fkey as select gen_random_uuid()::text as k;
create function pg_temp.free(p_change jsonb) returns jsonb
language sql as $$
  select jsonb_build_object('customer_id', 'd1d00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
                            'reason', 'Loyal customer', 'request_key', gen_random_uuid()) || p_change
$$;
select is(pg_temp.o(:a_owner, 'add_free_delivery', pg_temp.free('{"workspace_ids": "all"}')), 'workspace_required', 'workspaces are a list');
select is(pg_temp.o(:a_owner, 'add_free_delivery', pg_temp.free(jsonb_build_object('request_key', (select k from fkey)))), 'ok', 'free delivery is given');
select is(pg_temp.o(:a_manager, 'add_free_delivery', pg_temp.free(jsonb_build_object('request_key', (select k from fkey)))), 'request_key_used', 'someone else''s key is refused');
create temp table ent as select id from public.free_delivery_entitlements where request_key = (select k::uuid from fkey);
select is(pg_temp.od(:a_owner, 'remove_free_delivery', jsonb_build_object('entitlement_id', (select id from ent), 'reason', 'Ended')) ->> 'changed', 'true', 'and taken away');
select is(pg_temp.od(:a_owner, 'remove_free_delivery', jsonb_build_object('entitlement_id', (select id from ent), 'reason', 'Ended')) ->> 'changed', 'false',
  'a second time changes nothing');
select is((select count(*) from public.activity_log where record_id = (select id from ent) and tenant_id = :tenant_a), 2::bigint, 'and leaves no second line in the log');
create function pg_temp.urgent(p_change jsonb) returns text
language sql as $$ select pg_temp.o('d1c00000-0000-4000-8000-000000000001', 'set_urgent', jsonb_build_object('request_key', gen_random_uuid(), 'is_urgent', true) || p_change) $$;
select is(pg_temp.urgent('{"is_urgent": "very"}'), 'value_invalid', 'urgent is yes or no');
select is(pg_temp.urgent('{"job_ids": []}'), 'value_invalid', 'one to ten orders at a time');
select is(pg_temp.urgent('{}'), 'not_found', 'and an order is named');

select * from finish();
rollback;
