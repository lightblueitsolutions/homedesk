-- Referrals and promoter pay (Phase 3 step 6; cards TC-P3M6-01 to 06, DL-1400 to DL-1412): settings,
-- promoters, "Referred by", the reward paid once at the new customer's first Completed job, promoter
-- pay lines (approve, reject, settle, never changed or deleted), no double pay with the first-entry
-- incentive, the server-only door, and two-tenant separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

-- One action through the server door as the server calls it: 'ok', or the rule key (HINT), else the code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.referrals_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;

-- The door's answer (data) for an action that must succeed.
create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.referrals_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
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

create function pg_temp.count_as(p_user uuid, p_sql text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.err(p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate;
  return v_state;
end;
$$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- A brand-new customer of company A.
create function pg_temp.customer(p_mobile text, p_name text) returns uuid
language sql as $$
  insert into public.customers (tenant_id, mobile, name, source)
  values ('d1000000-0000-4000-8000-000000000000', p_mobile, p_name, 'phone') returning id
$$;

-- An open job for a customer, first entry by a person, invoiced at 1,000 (so it can complete).
create function pg_temp.job(p_number text, p_customer uuid, p_first uuid default 'd1c00000-0000-4000-8000-000000000003')
returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                           needs_text, stage_id, stage_changed_at, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
          'd1a00000-0000-4000-8000-000000000001', p_number, p_customer, 'phone', current_date, 'Referral test job',
          pg_temp.stage('d1a00000-0000-4000-8000-000000000001', 'new'), now(), p_first, p_first)
  returning id into v_id;
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
  values ('d1000000-0000-4000-8000-000000000000', v_id, 'd1c00000-0000-4000-8000-000000000006', 'assigned', false, p_first);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                   request_key, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', v_id, v_id, 'invoice',
          'R-' || p_number, 1000, current_date, gen_random_uuid(), p_first);
  return v_id;
end;
$$;

create function pg_temp.complete(p_job uuid) returns void
language sql as $$
  update public.jobs set stage_id = pg_temp.stage('d1a00000-0000-4000-8000-000000000001', 'completed'),
                         stage_changed_at = now(), completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where id = p_job
$$;

-- Cut a job's sale to zero with a correction row (as "No invoice" leaves it: amount 0).
create function pg_temp.cut_to_zero(p_job uuid) returns void
language sql as $$
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                   business_date, request_key, created_by)
  select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', -r.amount, r.id, 'Cut to zero', current_date,
         gen_random_uuid(), r.created_by
  from public.invoice_rows r where r.job_id = p_job and r.row_kind = 'invoice'
$$;

create function pg_temp.referral_points(p_customer uuid) returns numeric
language sql as $$
  select coalesce(sum(points), 0) from public.point_entries where customer_id = p_customer and entry_kind = 'referral'
$$;

-- Loyalty on (the referral points are points); referrals still off.
update public.loyalty_settings set is_loyalty_on = true, expiry_months = 12 where tenant_id = :tenant_a;

-- ======================================================================== settings
select is(pg_temp.door(:a_reception, 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "100"}'),
          'not_allowed', 'only loyalty settings managers change referral settings');
select is(pg_temp.door(:a_owner, 'save_settings',
          '{"is_referrals_on": true, "referrer_reward_points": "100", "new_customer_reward": "voucher"}'),
          'voucher_invalid', 'a voucher reward needs one of the company''s vouchers (DL-1419)');
select is(pg_temp.door(:a_owner, 'save_settings',
          jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100', 'new_customer_reward', 'voucher',
                             'new_customer_voucher_id', (select id from public.vouchers where tenant_id = :tenant_b limit 1))),
          'voucher_invalid', 'another company''s voucher is refused');
select is(pg_temp.door(:a_owner, 'save_settings',
          '{"is_referrals_on": true, "referrer_reward_points": "100", "new_customer_reward": "points"}'),
          'new_points_invalid', 'points for the new customer need a number');
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "-5"}'),
          'points_invalid', 'negative points are refused');
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "abc"}'),
          'value_invalid', 'text instead of a number is refused');
select is(pg_temp.door(:a_owner, 'save_settings',
          '{"is_referrals_on": false, "referrer_reward_points": "100", "new_customer_reward": "points",
            "new_customer_reward_points": "50", "promoter_pay_amount": "200"}'), 'ok', 'the Owner saves the settings');
select is((select row(is_referrals_on, referrer_reward_points, new_customer_reward, new_customer_reward_points,
                      promoter_pay_amount)::text from public.loyalty_settings where tenant_id = :tenant_a),
          '(f,100.00,points,50.00,200.00)', 'settings saved as given');

-- ======================================================================== promoters
select is(pg_temp.door(:a_reception, 'save_promoter', '{"name": "Ravi", "mobile": "9811111111"}'),
          'not_allowed', 'only loyalty settings managers add promoters');
select is(pg_temp.door(:a_owner, 'save_promoter', '{"name": "Ravi", "mobile": "12"}'), 'mobile_invalid',
          'an outside promoter needs a valid mobile');
select is(pg_temp.door(:a_owner, 'save_promoter', '{"mobile": "9811111111"}'), 'name_required',
          'an outside promoter needs a name');
select pg_temp.door_data(:a_owner, 'save_promoter', '{"name": "Ravi Outside", "mobile": "9811111111"}') ->> 'id' as p_out \gset
select pg_temp.door_data(:a_owner, 'save_promoter', jsonb_build_object('staff_id', :a_reception)) ->> 'id' as p_staff \gset
select is(pg_temp.door(:a_owner, 'save_promoter', '{"name": "Again", "mobile": "9811111111"}'), 'promoter_exists',
          'one promoter per mobile');
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('staff_id', :a_reception)), 'promoter_exists',
          'one promoter per staff member');
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('staff_id', :b_owner)), 'not_found',
          'another company''s staff cannot be a promoter');
select is((select app.referral_promoter_json(p) ->> 'name' from public.promoters p where p.id = :'p_staff'),
          (select full_name from public.staff_profiles where id = :a_reception), 'a staff promoter shows their own name');
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('id', :'p_staff', 'staff_id', :a_manager)),
          'value_invalid', 'a promoter stays the same person');
select is(jsonb_array_length(pg_temp.read_as(:a_owner, 'select public.promoters_list()') -> 'promoters'), 3,
          'the Owner lists the promoters (fixture, outside, staff)');
select is(pg_temp.read_as(:a_reception, 'select public.promoters_list()'), null, 'others do not list promoters');

-- ======================================================================== recording "Referred by"
select pg_temp.customer('9822222201', 'New Customer One') as c_new1 \gset
select pg_temp.customer('9822222202', 'Old Customer') as c_old \gset
select pg_temp.job('PD-700001', :'c_new1') as j1 \gset

select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old')),
          'referrals_off', 'nothing is recorded while referrals are off');
update public.loyalty_settings set is_referrals_on = true where tenant_id = :tenant_a;
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1')), 'referrer_required',
          'a referrer is required');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old',
                                                                    'promoter_id', :'p_out')),
          'referrer_required', 'a customer or a promoter, not both');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_new1')),
          'self_referral', 'a customer cannot refer themself');
select is(pg_temp.door(:a_field2, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old')),
          'not_found', 'field staff not on the job cannot record a referral');
select is(pg_temp.door(:b_owner, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old')),
          'not_found', 'another company cannot touch the job');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id',
            (select id from public.customers where tenant_id = :tenant_b limit 1))),
          'not_found', 'a referrer from another company is refused');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old')),
          'referrer_not_customer', 'a referring customer needs a completed job first: no loops between new customers (DL-1415)');
-- The old customer's earlier job with a sale makes them an existing customer.
select pg_temp.job('PD-700002', :'c_old') as j_old \gset
select pg_temp.complete(:'j_old');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'referrer_customer_id', :'c_old')),
          'ok', 'the desk records a customer referral');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j1', 'promoter_id', :'p_out')),
          'referral_exists', 'one referral per new customer');
select is((select row(status, branch_id = :a_branch_parent, first_job_id = :'j1')::text
           from public.referrals where new_customer_id = :'c_new1'), '(waiting,t,t)', 'the referral waits on its job');

-- Not a new customer: the old customer has a completed job.
select pg_temp.job('PD-700003', :'c_old') as j_old2 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_old2', 'promoter_id', :'p_out')),
          'not_new_customer', 'only a new customer can be referred');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_old', 'promoter_id', :'p_out')),
          'referral_job_closed', 'not on a completed job');

-- An inactive promoter cannot be chosen; a promoter with the new customer's own mobile is refused.
select pg_temp.customer('9822222203', 'New Customer Two') as c_new2 \gset
select pg_temp.job('PD-700004', :'c_new2') as j2 \gset
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('id', :'p_out', 'name', 'Ravi Outside',
                                                                       'mobile', '9811111111', 'is_active', false)),
          'ok', 'the Owner switches a promoter off');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j2', 'promoter_id', :'p_out')),
          'promoter_inactive', 'an inactive promoter cannot be chosen');
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('id', :'p_out', 'name', 'Ravi Outside',
                                                                       'mobile', '9811111111', 'is_active', true)),
          'ok', 'and on again');
select pg_temp.door_data(:a_owner, 'save_promoter', '{"name": "Self", "mobile": "9822222203"}') ->> 'id' as p_self \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j2', 'promoter_id', :'p_self')),
          'self_referral', 'a promoter with the new customer''s own mobile is refused');

-- ======================================================================== the search
select is(jsonb_array_length(pg_temp.read_as(:a_reception, $$select public.referral_find('9822222202')$$) -> 'matches'), 1,
          'the desk finds a customer by exact mobile');
select is(pg_temp.read_as(:a_reception, $$select public.referral_find('9811111111')$$) -> 'matches' -> 0 ->> 'kind',
          'promoter', 'and a promoter');
select is(jsonb_array_length(pg_temp.read_as(:b_owner, $$select public.referral_find('9822222202')$$) -> 'matches'), 0,
          'another company finds nothing');
select is(pg_temp.read_as(:a_reception, $$select public.referral_find('98222')$$) ->> 'invalid', 'true',
          'a partial number is not searched');

-- ======================================================================== the reward
select is(pg_temp.read_as(:a_reception, format('select public.referral_for_job(%L)', :'j1')) -> 'referral' ->> 'status',
          'waiting', 'the job card shows the referral waiting');
select is(pg_temp.read_as(:b_owner, format('select public.referral_for_job(%L)', :'j1')), null,
          'another company sees no card');
select pg_temp.complete(:'j1');
select is((select row(status, rewarded_job_id = :'j1', rewarded_at is not null)::text
           from public.referrals where new_customer_id = :'c_new1'), '(rewarded,t,t)', 'Completed pays the referral');
select is(pg_temp.referral_points(:'c_old'), 100.00, 'the referring customer gets 100 points');
select is(pg_temp.referral_points(:'c_new1'), 50.00, 'the new customer gets 50 points');
select is((select expires_on from public.point_entries where customer_id = :'c_old' and entry_kind = 'referral'),
          (app.money_open_date(:tenant_a, :a_branch_parent) + interval '12 months')::date,
          'referral points expire like earned points');
-- A second job of the same customer pays nothing more.
select pg_temp.job('PD-700005', :'c_new1') as j1b \gset
select pg_temp.complete(:'j1b');
select is(pg_temp.referral_points(:'c_old'), 100.00, 'a second completed job pays nothing more');
select is(pg_temp.door(:a_owner, 'cancel', jsonb_build_object('referral_id',
            (select id from public.referrals where new_customer_id = :'c_new1'), 'reason', 'Wrong')),
          'referral_not_waiting', 'a rewarded referral is never cancelled');
select is(pg_temp.err(format($$ update public.referrals set status = 'waiting', rewarded_at = null, rewarded_job_id = null
                                where new_customer_id = %L $$, :'c_new1')), '42501',
          'a rewarded referral never changes, even for the database owner');

-- Loyalty off: the referral is paid without points.
select pg_temp.customer('9822222204', 'New Customer Three') as c_new3 \gset
select pg_temp.job('PD-700006', :'c_new3') as j3 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j3', 'referrer_customer_id', :'c_old')),
          'ok', 'another referral by the same customer');
update public.loyalty_settings set is_loyalty_on = false where tenant_id = :tenant_a;
select pg_temp.complete(:'j3');
select is((select status from public.referrals where new_customer_id = :'c_new3'), 'rewarded', 'rewarded with loyalty off');
select is(pg_temp.referral_points(:'c_old'), 100.00, 'but no points while loyalty is off (DL-1403)');
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;

-- Cancel a waiting referral.
select pg_temp.customer('9822222205', 'New Customer Four') as c_new4 \gset
select pg_temp.job('PD-700007', :'c_new4') as j4 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j4', 'referrer_customer_id', :'c_old')),
          'ok', 'recorded');
select id as ref4 from public.referrals where new_customer_id = :'c_new4' \gset
select is(pg_temp.door(:a_reception, 'cancel', jsonb_build_object('referral_id', :'ref4', 'reason', 'Wrong')),
          'not_allowed', 'the desk cannot cancel a referral');
select is(pg_temp.door(:a_owner, 'cancel', jsonb_build_object('referral_id', :'ref4')), 'reason_required',
          'a reason is required');
select is(pg_temp.door(:b_owner, 'cancel', jsonb_build_object('referral_id', :'ref4', 'reason', 'x')), 'not_found',
          'another company cannot cancel it');
select is(pg_temp.door(:a_owner, 'cancel', jsonb_build_object('referral_id', :'ref4', 'reason', 'Wrong person chosen')),
          'ok', 'the Owner cancels a waiting referral');
select pg_temp.complete(:'j4');
select is((select status from public.referrals where id = :'ref4'), 'cancelled', 'a cancelled referral pays nothing');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j4', 'promoter_id', :'p_out')),
          'referral_job_closed', 'and cannot be recorded again after Completed');

-- ======================================================================== promoter pay (outside promoter)
select pg_temp.customer('9822222206', 'New Customer Five') as c_new5 \gset
select pg_temp.job('PD-700008', :'c_new5') as j5 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j5', 'promoter_id', :'p_out')),
          'ok', 'an outside promoter referral');
select pg_temp.complete(:'j5');
select is((select row(amount, status, staff_id is null, job_id = :'j5')::text from public.promoter_pay_lines
           where promoter_id = :'p_out'), '(200.00,pending_approval,t,t)', 'a promoter pay line of 200 waits for approval');
select id as line5 from public.promoter_pay_lines where promoter_id = :'p_out' \gset
update public.loyalty_settings set promoter_pay_amount = 999 where tenant_id = :tenant_a;
select is((select amount from public.promoter_pay_lines where id = :'line5'), 200.00,
          'a later settings change never changes a line (DL-1406)');
update public.loyalty_settings set promoter_pay_amount = 200 where tenant_id = :tenant_a;
select is(pg_temp.as_role(:a_owner, 'authenticated', format($$ update public.promoter_pay_lines set status = 'approved'
                                                                where id = %L $$, :'line5')), '42501',
          'nobody changes a line directly');
select is(pg_temp.err(format($$ update public.promoter_pay_lines set amount = 1 where id = %L $$, :'line5')), '42501',
          'the amount never changes, even for the database owner');
select is(pg_temp.err(format($$ delete from public.promoter_pay_lines where id = %L $$, :'line5')), '42501',
          'a line is never deleted');
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', jsonb_build_array(:'line5'))),
          'line_status_changed', 'only approved lines are settled');
select is(pg_temp.door(:a_reception, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line5'))),
          'not_allowed', 'the desk cannot approve');
select is(pg_temp.door(:b_owner, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line5'))),
          'not_found', 'another company cannot approve');
select is(pg_temp.door(:a_manager, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line5'))),
          'ok', 'the branch manager approves');
select is(pg_temp.door(:a_manager, 'reject', jsonb_build_object('line_ids', jsonb_build_array(:'line5'), 'reason', 'x')),
          'line_status_changed', 'an approved line is not decided again');
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', jsonb_build_array(:'line5'), 'note', 'Paid cash')),
          'ok', 'the Owner marks it settled');
select is((select row(status, settle_note)::text from public.promoter_pay_lines where id = :'line5'),
          '(settled,"Paid cash")', 'settled with its note');
select is(pg_temp.err(format($$ update public.promoter_pay_lines set status = 'rejected', reject_reason = 'x'
                                where id = %L $$, :'line5')), '42501', 'a settled line never changes');

-- ======================================================================== no double pay (staff promoter)
select pg_temp.door_data(:a_owner, 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "100",
        "new_customer_reward": "none", "promoter_pay_amount": "200"}') is not null as saved \gset
-- The Owner's first-entry rule: 30 per job to the first-entry person.
create function pg_temp.rule(p_args jsonb) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.earnings_action(v_session, '198.51.100.77'::inet, 'save_rule',
         jsonb_build_object('active_from', (current_date - 40)::text) || p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return (v -> 'data' ->> 'rule_id')::uuid;
end;
$$;
select pg_temp.rule(jsonb_build_object('rule_name', 'First entry bonus', 'workspace_ids', jsonb_build_array(:ws_pd),
                                       'who_earns', 'first_entry', 'basis', 'flat_per_job', 'flat_amount', '30')) as r_first \gset

create function pg_temp.first_entry_paid(p_job uuid) returns numeric
language sql as $$
  select coalesce(sum(amount), 0) from public.incentive_lines
  where job_id = p_job and rule_id = (select id from public.incentive_rules where rule_name = 'First entry bonus')
    and status <> 'rejected'
$$;

-- The receptionist is the staff promoter AND the first-entry person: only promoter pay.
select pg_temp.customer('9822222207', 'New Customer Six') as c_new6 \gset
select pg_temp.job('PD-700009', :'c_new6') as j6 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j6', 'promoter_id', :'p_staff')),
          'ok', 'the receptionist records themself as the promoter');
select pg_temp.complete(:'j6');
select is((select row(amount, staff_id = :a_reception)::text from public.promoter_pay_lines where job_id = :'j6'),
          '(200.00,t)', 'the staff promoter gets promoter pay');
select is(pg_temp.first_entry_paid(:'j6'), 0::numeric, 'and no first-entry incentive for the same job');
select is((select reject_reason from public.incentive_lines where job_id = :'j6' and status = 'rejected' limit 1),
          'Promoter pay made instead', 'the first-entry line made at Completed was taken back, with the reason');
select is((select (app.incentive_job_calc(app.incentive_rule_json(r), :'j6')) ->> 'reason' from public.incentive_rules r
           where r.id = :'r_first'), 'promoter_pay', 'the calculation says why');
select id as line6 from public.promoter_pay_lines where job_id = :'j6' \gset
select is(pg_temp.door(:a_reception, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line6'))),
          'not_allowed', 'nobody approves their own promoter pay');
select is(pg_temp.count_as(:a_reception, 'select count(*) from public.promoter_pay_lines'), 1::bigint,
          'a staff promoter reads only their own line');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, 'select public.promoter_pay_list(null, null, true)') -> 'lines'), 1,
          'and sees it in their own list');
-- Phase 4 (review M4): promoter pay belongs to Loyalty. With Loyalty switched off, or the company
-- read-only, nobody approves it; the line waits until the company is back.
create function pg_temp.platform(p_action text, p_values jsonb) returns text
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  return public.platform_tenant_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                                       '10.1.1.1', p_action, 'd1000000-0000-4000-8000-000000000000', p_values) ->> 'outcome';
end;
$$;
select is(app.p4_table_module('promoter_pay_lines'), 'loyalty', 'promoter pay lines belong to the Loyalty module');
select pg_temp.customer('9822222290', 'New Customer M4') as c_m4 \gset
select pg_temp.job('PD-700090', :'c_m4') as j_m4 \gset
select pg_temp.customer('9822222291', 'New Customer M4b') as c_m4b \gset
select pg_temp.job('PD-700091', :'c_m4b') as j_m4b \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_m4', 'referrer_customer_id', :'c_old')), 'ok',
          'a referral recorded while Loyalty is on');
select is(pg_temp.platform('set_override', '{"module_key": "loyalty", "state": "off", "reason": "Plan check"}'), 'ok',
          'the Super admin switches Loyalty off for the company');
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_m4b', 'referrer_customer_id', :'c_old')),
          'module_off', 'with Loyalty off, no referral is recorded');
reset role;
select set_config('request.jwt.claims', '', false);
select pg_temp.complete(:'j_m4');
select is((select status from public.referrals where new_customer_id = :'c_m4'), 'waiting',
          'with Loyalty off, Completed pays no referral reward: the referral waits');
select is(pg_temp.door(:a_manager, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line6'))),
          'module_off', 'with Loyalty off, promoter pay cannot be approved');
select is(pg_temp.platform('set_override', '{"module_key": "loyalty", "state": "from_plan", "reason": "Plan check"}'), 'ok',
          'Loyalty back from the plan');
select is(pg_temp.platform('set_state', '{"status": "read_only", "reason": "Overdue"}'), 'ok', 'the company is made read-only');
select is(pg_temp.door(:a_manager, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line6'))),
          'company_read_only', 'a read-only company cannot approve promoter pay');
select is(pg_temp.platform('set_state', jsonb_build_object('status', 'active', 'reason', 'Paid in cash',
                                                           'paid_until', app.tenant_today(:tenant_a) + 30)), 'ok',
          'the company is active again');
select is((select status from public.promoter_pay_lines where id = :'line6'), 'pending_approval', 'and the line still waits');
-- Rejecting the promoter pay gives the first-entry incentive back.
select is(pg_temp.door(:a_manager, 'reject', jsonb_build_object('line_ids', jsonb_build_array(:'line6'))),
          'reason_required', 'a rejection needs a reason');
select is(pg_temp.door(:a_manager, 'reject', jsonb_build_object('line_ids', jsonb_build_array(:'line6'),
                                                                 'reason', 'Not a real referral')), 'ok', 'rejected');
select is(pg_temp.first_entry_paid(:'j6'), 30::numeric, 'the first-entry incentive comes back after a rejection');

-- A staff promoter who is NOT the first-entry person: both are paid (to different people).
select pg_temp.customer('9822222208', 'New Customer Seven') as c_new7 \gset
select pg_temp.job('PD-700010', :'c_new7', :a_manager) as j7 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j7', 'promoter_id', :'p_staff')), 'ok',
          'recorded');
select pg_temp.complete(:'j7');
select is(pg_temp.first_entry_paid(:'j7'), 30::numeric, 'the first-entry person keeps their incentive');
select is((select count(*) from public.promoter_pay_lines where job_id = :'j7'), 1::bigint, 'and the promoter is paid');

-- No promoter pay set: the first-entry person who is also the promoter keeps the first-entry incentive.
update public.loyalty_settings set promoter_pay_amount = null where tenant_id = :tenant_a;
select pg_temp.customer('9822222209', 'New Customer Eight') as c_new8 \gset
select pg_temp.job('PD-700011', :'c_new8') as j8 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j8', 'promoter_id', :'p_staff')), 'ok',
          'recorded');
select pg_temp.complete(:'j8');
select is((select count(*) from public.promoter_pay_lines where job_id = :'j8'), 0::bigint, 'no promoter pay set: no line');
select is(pg_temp.first_entry_paid(:'j8'), 30::numeric, 'so the first-entry incentive stays');

-- ======================================================================== reading and separation
select is(pg_temp.count_as(:b_owner, format('select count(*) from public.promoter_pay_lines where tenant_id = %L', :tenant_a)),
          0::bigint, 'another company reads no promoter pay lines');
select is(pg_temp.count_as(:b_owner, format('select count(*) from public.referrals where tenant_id = %L', :tenant_a)),
          0::bigint, 'nor referrals');
select is(pg_temp.count_as(:a_field2, 'select count(*) from public.promoter_pay_lines'), 0::bigint,
          'field staff read no promoter pay');
select ok(pg_temp.count_as(:a_manager, 'select count(*) from public.promoter_pay_lines') >= 3,
          'the branch manager (approves incentives) reads the branch''s lines');
select ok(jsonb_array_length(pg_temp.read_as(:a_owner, 'select public.promoter_pay_list()') -> 'lines') >= 3,
          'the Owner lists this month''s promoter pay');
select is(pg_temp.read_as(:a_owner, $$select public.promoter_pay_list('2026-13')$$), null, 'a bad month is refused');
select is(pg_temp.as_role(:a_owner, 'authenticated', format($$ insert into public.promoter_pay_lines
            (tenant_id, branch_id, referral_id, job_id, promoter_id, amount, status, earned_on)
            select tenant_id, branch_id, referral_id, job_id, promoter_id, 1, 'approved', earned_on
            from public.promoter_pay_lines where id = %L $$, :'line6')), '42501', 'nobody inserts a line directly');
select is(pg_temp.as_role(:a_owner, 'authenticated', format($$ select public.referrals_action(%L, null, 'record', '{}') $$,
            gen_random_uuid())), '42501', 'the door is server-only');

-- ======================================================================== review fixes (DL-1413 to DL-1416)
update public.loyalty_settings set is_loyalty_on = true, is_referrals_on = true, promoter_pay_amount = 200,
       new_customer_reward = 'points', new_customer_reward_points = 50 where tenant_id = :tenant_a;
select pg_temp.referral_points(:'c_old') as old_pts \gset

-- B1: a job without a sale ("No invoice", amount 0) pays nothing; the referral waits for a real sale.
select pg_temp.customer('9822222211', 'New Customer Zero') as c_z \gset
select pg_temp.job('PD-700021', :'c_z') as jz1 \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'jz1', 'referrer_customer_id', :'c_old')),
          'ok', 'a referral on a job that ends without a sale');
select pg_temp.cut_to_zero(:'jz1');
select pg_temp.complete(:'jz1');
select is((select status from public.referrals where new_customer_id = :'c_z'), 'waiting',
          'a job with no sale pays nothing: the referral keeps waiting (DL-1413)');
select is(pg_temp.referral_points(:'c_old'), :'old_pts'::numeric, 'and the referring customer gets no points for it');
select pg_temp.job('PD-700022', :'c_z') as jz2 \gset
select pg_temp.complete(:'jz2');
select is((select row(status, rewarded_job_id = :'jz2')::text from public.referrals where new_customer_id = :'c_z'),
          '(rewarded,t)', 'the next job with a sale pays it');
select is(pg_temp.referral_points(:'c_old'), :'old_pts'::numeric + 100, 'then the referring customer gets the points');

-- B1: a sale cut to zero after the reward takes it back.
select pg_temp.customer('9822222212', 'New Customer Cut') as c_t \gset
select pg_temp.job('PD-700023', :'c_t') as jt \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'jt', 'promoter_id', :'p_out')),
          'ok', 'an outside promoter referral that will be cut');
select pg_temp.complete(:'jt');
select is((select status from public.promoter_pay_lines where job_id = :'jt'), 'pending_approval', 'promoter pay made');
select is(pg_temp.referral_points(:'c_t'), 50.00, 'and the new customer''s points');
-- B4: the new customer spends 30 of the 50 before the cut.
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, reason, business_date,
                                  request_key)
select tenant_id, branch_id, customer_id, 'correction_minus', 30, id, 'Spent before the cut', business_date, gen_random_uuid()
from public.point_entries where customer_id = :'c_t' and entry_kind = 'referral';
select pg_temp.cut_to_zero(:'jt');
select is((select row(status, reject_reason)::text from public.promoter_pay_lines where job_id = :'jt'),
          '(rejected,"The sale was cut to zero.")', 'a cut to zero rejects the unsettled promoter pay (DL-1414)');
select is((select sum(signed_points) from public.point_entries where customer_id = :'c_t'), -30.00,
          'and takes all 50 referral points back: the 30 already spent become a debt (DL-1414)');
select is((select count(*) from public.point_entries where customer_id = :'c_t' and entry_kind = 'reverse'
             and batch_id in (select id from public.point_entries where customer_id = :'c_t' and entry_kind = 'referral')),
          1::bigint,
          'with one reversal');
select pg_temp.cut_to_zero(:'jt');
select is((select count(*) from public.point_entries where customer_id = :'c_t' and entry_kind = 'reverse'
             and batch_id in (select id from public.point_entries where customer_id = :'c_t' and entry_kind = 'referral')),
          1::bigint,
          'a second correction takes nothing more');

-- S2: a customer who had a sale before the reward is not new: nothing is paid.
select pg_temp.customer('9822222213', 'Not So New') as c_s \gset
select pg_temp.job('PD-700024', :'c_s') as js1 \gset
select pg_temp.job('PD-700025', :'c_s') as js2 \gset
select pg_temp.complete(:'js1');
insert into public.referrals (tenant_id, branch_id, new_customer_id, referrer_customer_id, first_job_id)
values (:tenant_a, :a_branch_parent, :'c_s', :'c_old', :'js2');
select pg_temp.complete(:'js2');
select is((select row(status, cancelled_by is null, cancel_reason is not null)::text from public.referrals
           where new_customer_id = :'c_s'), '(cancelled,t,t)',
          'a referral that waited on a customer with an earlier sale is cancelled, not paid (DL-1415)');
select is(pg_temp.referral_points(:'c_old'), :'old_pts'::numeric + 100, 'and pays nothing');

-- B2 and S4: the search and the job card show a customer only to people who may see that customer.
select is(jsonb_array_length(pg_temp.read_as(:a_field2, $$select public.referral_find('9822222202')$$) -> 'matches'), 0,
          'field staff do not find a customer who is not theirs (DL-1416)');
select is(pg_temp.read_as(:a_field2, $$select public.referral_find('9811111111')$$) -> 'matches' -> 0 ->> 'kind',
          'promoter', 'but they find a promoter');
select is(jsonb_array_length(pg_temp.read_as(:a_field1, $$select public.referral_find('9822222202')$$) -> 'matches'), 1,
          'field staff find their own customer');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
values (:tenant_a, :'jz2', :a_field2, 'accompanying', false, :a_reception);
select is(pg_temp.read_as(:a_field2, format('select public.referral_for_job(%L)', :'jz2')) -> 'referral' ->> 'name', null,
          'the job card hides a referring customer the person may not see');
select is(pg_temp.read_as(:a_reception, format('select public.referral_for_job(%L)', :'jz2')) -> 'referral' ->> 'name',
          'Old Customer', 'the desk sees the name');

-- ======================================================================== activity log
select ok((select count(*) from public.activity_log where tenant_id = :tenant_a and action like 'loyalty.promoter_pay_line%') >= 3,
          'promoter pay lines are in the activity log');

-- ======================================================================== voucher reward (DL-1419, DL-1462)
-- Vouchers made from the fixture coupon: one the new customer can use, and the kinds that would be
-- refused on a later bill (review B1).
reset role;
select set_config('request.jwt.claims', '', false);
create function pg_temp.voucher_like(p_name text, p_coupon boolean, p_audience text, p_active boolean, p_ended boolean)
returns uuid language sql as $$
  insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, audience, how_applied,
                               is_coupon, valid_from, valid_to, apply_role_ids, is_active, created_by)
  select tenant_id, p_name, kind, value_amount, workspace_ids, branch_ids, p_audience, 'staff_picks', false,
         now() - interval '10 days', case when p_ended then now() - interval '1 day' else now() + interval '30 days' end,
         apply_role_ids, p_active, created_by
  from public.vouchers where tenant_id = 'd1000000-0000-4000-8000-000000000000' and name = 'Fixture coupon'
  returning id;
$$;
select id as v_coupon from public.vouchers where tenant_id = :tenant_a and name = 'Fixture coupon' \gset
select pg_temp.voucher_like('Referral welcome', false, 'everyone', true, false) as v_fix \gset
select pg_temp.voucher_like('Referral VIP', false, 'vip', true, false) as v_vip \gset
select pg_temp.voucher_like('Referral new only', false, 'new_customers', true, false) as v_newonly \gset
select pg_temp.voucher_like('Referral named', false, 'named', true, false) as v_named \gset
select pg_temp.voucher_like('Referral off', false, 'everyone', false, false) as v_off \gset
select pg_temp.voucher_like('Referral ended', false, 'everyone', true, true) as v_ended \gset

select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_coupon')),
          'voucher_invalid', 'a single-use coupon is refused: no code is issued with the reward (DL-1462)');
select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_newonly')),
          'voucher_invalid', 'a "New customers" voucher is refused: the customer is no longer new on the next bill');
select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_named')),
          'voucher_invalid', 'a "Named customers" voucher is refused');
select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_off')),
          'voucher_invalid', 'a switched-off voucher is refused');
select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_ended')),
          'voucher_invalid', 'an ended voucher is refused');
select is(pg_temp.door(:a_owner, 'save_settings', jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100',
          'new_customer_reward', 'voucher', 'new_customer_voucher_id', :'v_vip')),
          'ok', 'a VIP customers voucher can be chosen');
select is(pg_temp.door(:a_owner, 'save_settings',
          jsonb_build_object('is_referrals_on', true, 'referrer_reward_points', '100', 'new_customer_reward', 'voucher',
                             'new_customer_voucher_id', :'v_fix', 'promoter_pay_amount', '200')),
          'ok', 'the Owner chooses a voucher open to everyone for the new customer');
select is((select row(new_customer_reward, new_customer_voucher_id = :'v_fix', new_customer_reward_points is null)::text
           from public.loyalty_settings where tenant_id = :tenant_a), '(voucher,t,t)', 'the voucher is saved');
select pg_temp.customer('9822222280', 'New Customer V') as c_v \gset
select pg_temp.job('PD-700080', :'c_v') as j_v \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_v', 'referrer_customer_id', :'c_old')), 'ok',
          'a referral for the voucher test');
select is((select new_customer_voucher_id from public.referrals where new_customer_id = :'c_v'), null,
          'a waiting referral has no voucher yet');
reset role;
select set_config('request.jwt.claims', '', false);
select pg_temp.complete(:'j_v');
select is((select row(status, new_customer_voucher_id = :'v_fix')::text from public.referrals where new_customer_id = :'c_v'),
          '(rewarded,t)', 'on the reward the company''s voucher is recorded for the new customer');
select is(pg_temp.referral_points(:'c_v'), 0::numeric, 'and no points go to the new customer');
select is((pg_temp.read_as(:a_owner, format('select public.referral_for_job(%L)', :'j_v')) -> 'referral' ->> 'voucher_name'),
          'Referral welcome', 'the job card shows the voucher given');
select is((pg_temp.read_as(:a_owner, format('select public.referral_for_job(%L)', :'j_v')) -> 'referral' ->> 'voucher_taken_back'),
          'false', 'and it is not taken back');

-- The chosen voucher is switched off after it was chosen: the next reward records no voucher.
reset role;
select set_config('request.jwt.claims', '', false);
update public.vouchers set is_active = false where id = :'v_fix';
select pg_temp.customer('9822222281', 'New Customer W') as c_w \gset
select pg_temp.job('PD-700081', :'c_w') as j_w \gset
select is(pg_temp.door(:a_reception, 'record', jsonb_build_object('job_id', :'j_w', 'referrer_customer_id', :'c_old')), 'ok',
          'a second referral while the chosen voucher is switched off');
reset role;
select set_config('request.jwt.claims', '', false);
select pg_temp.complete(:'j_w');
select is((select row(status, new_customer_voucher_id is null)::text from public.referrals where new_customer_id = :'c_w'),
          '(rewarded,t)', 'a voucher switched off since it was chosen is not given (DL-1462)');
update public.vouchers set is_active = true where id = :'v_fix';

-- A sale cut to zero: the voucher stays as history, and the job card says it is taken back (DL-1414).
select pg_temp.cut_to_zero(:'j_v');
select is((select new_customer_voucher_id = :'v_fix' from public.referrals where new_customer_id = :'c_v'), true,
          'a cut to zero keeps the voucher record as history');
select is((pg_temp.read_as(:a_owner, format('select public.referral_for_job(%L)', :'j_v')) -> 'referral' ->> 'voucher_taken_back'),
          'true', 'the job card says the voucher is taken back when the sale is cut to zero');

reset role;
select set_config('request.jwt.claims', '', false);
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "100",
          "new_customer_reward": "none"}'), 'ok', 'the company stops giving a voucher');
select is((select new_customer_voucher_id = :'v_fix' from public.referrals where new_customer_id = :'c_v'), true,
          'a later settings change never changes a voucher already given');
select throws_ok(format($$ update public.referrals set new_customer_voucher_id = null where new_customer_id = %L $$, :'c_v'),
                 '42501', null, 'the voucher given with a referral never changes');
select throws_ok(format($$ update public.referrals set new_customer_voucher_id = %L
                           where status = 'waiting' and tenant_id = %L $$, :'v_fix', :tenant_a),
                 '42501', null, 'nor is one added to a referral that was not rewarded');

-- ======================================================================== promoter pay already paid (DL-6041)
reset role;
select set_config('request.jwt.claims', '', false);
create function pg_temp.referred(p_number text, p_mobile text, p_promoter uuid) returns uuid
language plpgsql as $$
declare v_job uuid;
begin
  v_job := pg_temp.job(p_number, pg_temp.customer(p_mobile, 'Customer ' || p_number));
  perform pg_temp.door('d1c00000-0000-4000-8000-000000000001', 'record', jsonb_build_object('job_id', v_job, 'promoter_id', p_promoter));
  perform pg_temp.complete(v_job);
  return v_job;
end;
$$;
create function pg_temp.pay_ids(variadic p_jobs uuid[]) returns jsonb
language sql as $$ select jsonb_agg(id) from public.promoter_pay_lines where job_id = any (p_jobs) and line_kind = 'pay' $$;
create function pg_temp.owed(p_user uuid, p_mine boolean default false) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.promoter_pay_list(null, null, %L)', p_mine)) -> 'take_backs' $$;
create function pg_temp.lines_of(p_job uuid) returns text[]
language sql as $$
  select array_agg(line_kind || ' ' || amount || ' ' || status order by line_kind desc, status desc, amount) from public.promoter_pay_lines where job_id = p_job
$$;
insert into public.promoters (tenant_id, name, mobile) values (:tenant_a, 'Taken Back', '9822222299') returning id as p_tb \gset
update public.loyalty_settings set promoter_pay_amount = 200 where tenant_id = :tenant_a;
select pg_temp.referred('PD-700061', '9822222261', :'p_tb') as t1 \gset
select pg_temp.referred('PD-700062', '9822222262', :'p_tb') as t2 \gset
update public.loyalty_settings set promoter_pay_amount = 150 where tenant_id = :tenant_a;
select pg_temp.referred('PD-700063', '9822222263', :'p_tb') as t3 \gset
select pg_temp.referred('PD-700064', '9822222264', :'p_tb') as t4 \gset
select pg_temp.referred('PD-700065', '9822222265', :'p_tb') as t5 \gset
select is(pg_temp.door(:a_owner, 'approve', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t1', :'t2', :'t3', :'t4', :'t5'))), 'ok', 'five promoter pays are approved');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t1', :'t2'))),
  '{"count": 2, "total": 400.00, "taken_off": 0}'::jsonb, 'two are paid: 400');
select is(pg_temp.owed(:a_owner), '[]'::jsonb, 'nothing is to be taken back');

select pg_temp.cut_to_zero(:'t1');
select is(pg_temp.lines_of(:'t1'), array['take_back -200.00 approved', 'pay 200.00 settled'],
  'the sale is cut to zero: the paid line stays, and one below zero stands beside it');
select pg_temp.cut_to_zero(:'t1');
select is(cardinality(pg_temp.lines_of(:'t1')), 2, 'a second correction takes nothing more');
select is((pg_temp.owed(:a_owner) -> 0) - 'promoter_id', '{"promoter": "Taken Back", "amount": 200.00}'::jsonb, 'the list says that 200 is still to be taken off');
select is(pg_temp.owed(:a_manager) -> 0 ->> 'amount', '200.00', 'the branch manager, who pays too, sees it');
select is(pg_temp.owed(:a_reception), '[]'::jsonb, 'somebody who does not pay does not');
select is(pg_temp.owed(:b_owner), '[]'::jsonb, 'nor does another company');
select id as tb1 from public.promoter_pay_lines where job_id = :'t1' and line_kind = 'take_back' \gset
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', jsonb_build_array(:'tb1'))), 'nothing_to_pay', 'an amount to take back is not a payment');
select is(pg_temp.door(:a_owner, 'reject', jsonb_build_object('line_ids', jsonb_build_array(:'tb1'), 'reason', 'x')), 'line_status_changed', 'and is not rejected');

select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t3'), 'total', '150')), 'payment_changed',
  'whoever saw another figure pays nothing');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t3'), 'total', '0', 'note', 'December')),
  '{"count": 1, "total": 0.00, "taken_off": 150.00}'::jsonb, 'the next payment of 150 is used up: nobody pays in');
select is(pg_temp.lines_of(:'t1'), array['take_back -200.00 settled', 'pay 200.00 settled', 'carried 50.00 settled', 'carried -50.00 approved'],
  'what did not fit waits as a line of its own');
select is(pg_temp.owed(:a_owner) -> 0 ->> 'amount', '50.00', 'so 50 is left');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t4', :'t5'), 'total', '250')),
  '{"count": 2, "total": 250.00, "taken_off": 50.00}'::jsonb, 'the payment after gives the rest: 300 less 50');
select is(pg_temp.owed(:a_owner), '[]'::jsonb, 'nothing is left to take');
select is((select sum(amount) from public.promoter_pay_lines where promoter_id = :'p_tb' and status = 'settled'), 650.00,
  'paid in all: 200, 150 twice and 150; the 200 of the cut sale came back');

-- The table keeps to it whoever writes.
select is(pg_temp.err(format($$ insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, amount, status, earned_on,
    decided_at, line_kind, takes_back_line_id) select tenant_id, branch_id, referral_id, job_id, promoter_id, -201, 'approved', earned_on, now(), 'take_back', id
    from public.promoter_pay_lines where job_id = %L and line_kind = 'pay' $$, :'t2')), '23514', 'more than was paid is never taken back');
select is(pg_temp.err(format($$ insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, amount, status, earned_on)
    select tenant_id, branch_id, referral_id, job_id, promoter_id, 10, 'pending_approval', earned_on
    from public.promoter_pay_lines where job_id = %L and line_kind = 'pay' $$, :'t2')), '23505', 'and a referral is paid once');
select is(pg_temp.err(format($$ update public.promoter_pay_lines set takes_back_line_id = null, line_kind = 'pay' where id = %L $$, :'tb1')), '42501',
  'what a line takes back never changes');

-- The sale is put right again: what waits is dropped, what was taken comes back, and a new cut starts again.
create function pg_temp.sale_again(p_job uuid) returns void
language sql as $$
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason, business_date, request_key, created_by)
  select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', r.amount, r.id, 'Put right', current_date, gen_random_uuid(), r.created_by
  from public.invoice_rows r where r.job_id = p_job and r.row_kind = 'invoice'
$$;
select pg_temp.cut_to_zero(:'t2');
select is(pg_temp.owed(:a_owner) -> 0 ->> 'amount', '200.00', 'another paid sale is cut to zero: 200 to take back');
select pg_temp.sale_again(:'t2');
select is(pg_temp.owed(:a_owner), '[]'::jsonb, 'the sale is there again before anything was taken: nothing comes off');
select is(pg_temp.lines_of(:'t2'), array['take_back -200.00 rejected', 'pay 200.00 settled'], 'the line that waited is closed, and nothing is paid twice');
select pg_temp.cut_to_zero(:'t2');
select is(pg_temp.lines_of(:'t2'), array['take_back -200.00 rejected', 'take_back -200.00 approved', 'pay 200.00 settled'], 'cut once more: it waits again');
select pg_temp.referred('PD-700068', '9822222268', :'p_tb') as t8 \gset
select is(pg_temp.door(:a_owner, 'approve', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t8'))), 'ok', 'a new customer: 150');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t8'), 'total', '0')) ->> 'taken_off', '150.00', '150 of the 200 is taken');
select pg_temp.sale_again(:'t2');
select is(pg_temp.owed(:a_owner), '[]'::jsonb, 'the sale comes back: the 50 that waited is dropped');
select is((select row(amount, status)::text from public.promoter_pay_lines where job_id = :'t2' and line_kind = 'put_back'), '(150.00,approved)',
  'and the 150 that was taken waits to be paid');
select pg_temp.cut_to_zero(:'t2');
select is(pg_temp.owed(:a_owner) -> 0 ->> 'amount', '50.00', 'cut before it was paid: only the 50 the promoter still holds is to be taken');
select pg_temp.sale_again(:'t2');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids',
    (select jsonb_agg(id) from public.promoter_pay_lines where job_id = :'t2' and line_kind = 'put_back' and status = 'approved'), 'total', '150')) ->> 'total', '150.00', 'the 150 is paid back');
select is((select sum(amount) from public.promoter_pay_lines where job_id = :'t2' and status = 'settled'), 200.00, 'in the end the promoter has the 200 of a sale that stands');

-- A line belongs to the day of the change, so a month that is over stays as it was.
alter table public.promoter_pay_lines disable trigger promoter_pay_lines_guard;
update public.promoter_pay_lines set earned_on = earned_on - 60 where job_id = :'t3';
alter table public.promoter_pay_lines enable trigger promoter_pay_lines_guard;
select pg_temp.cut_to_zero(:'t3');
select is((select earned_on from public.promoter_pay_lines where job_id = :'t3' and line_kind = 'take_back'), app.tenant_today(:tenant_a),
  'pay of an earlier month is taken back today');
select pg_temp.sale_again(:'t3');

-- With Loyalty off for the company the sale is still followed (DL-1842).
select is(pg_temp.platform('set_override', '{"module_key": "loyalty", "state": "off", "reason": "Plan check"}'), 'ok', 'Loyalty is switched off');
select pg_temp.login_as(:a_owner);
reset role;
select is(app.module_on(:tenant_a, 'loyalty'), false, 'for this company');
select pg_temp.cut_to_zero(:'t4');
select is((select count(*)::int from public.promoter_pay_lines where job_id = :'t4' and line_kind = 'take_back' and status = 'approved'), 1,
  'a cut while Loyalty is off is not forgotten');
select pg_temp.sale_again(:'t4');
select is(pg_temp.platform('set_override', '{"module_key": "loyalty", "state": "from_plan", "reason": "Plan check"}'), 'ok', 'and on again');
reset role;
select set_config('request.jwt.claims', '', false);

-- What the door cannot read.
select is(pg_temp.door(:a_owner, 'settle', '{"line_ids": [null]}'), 'lines_required', 'no line');
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t5'), 'total', 'abc')), 'value_invalid', 'an amount that is no amount');

-- A staff promoter: they see it themselves, and only their own; two promoters are never mixed.
select pg_temp.referred('PD-700066', '9822222266', :'p_staff') as t6 \gset
select pg_temp.referred('PD-700067', '9822222267', :'p_tb') as t7 \gset
select is(pg_temp.door(:a_owner, 'approve', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.promoter_pay_lines where job_id in (:'t6', :'t7') and status = 'pending_approval'))),
  'ok', 'one more for each');
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t6'))), 'ok', 'the staff promoter is paid');
select is(app.referral_promoter_paid_on_job(:tenant_a, :'t6', :a_reception), true, 'so first-entry pay does not apply');
select pg_temp.cut_to_zero(:'t6');
select is(app.referral_promoter_paid_on_job(:tenant_a, :'t6', :a_reception), false, 'after the cut it does again, as after a rejection');
select is(pg_temp.owed(:a_reception, true) -> 0 ->> 'amount', '150.00', 'the staff promoter sees what comes off');
select is(pg_temp.first_entry_paid(:'t6'), 30::numeric, 'and earns the first-entry pay of 30 instead');
update public.incentive_lines set status = 'approved', decided_at = now() where job_id = :'t6' and status = 'pending_approval';
update public.incentive_lines set status = 'settled', settled_by = :a_owner, settled_at = now() where job_id = :'t6' and status = 'approved';
select pg_temp.sale_again(:'t6');
select is(pg_temp.first_entry_paid(:'t6'), 0::numeric, 'when the promoter pay stands again, the 30 that was paid comes off: never both for one order');
select pg_temp.cut_to_zero(:'t6');
select is(pg_temp.first_entry_paid(:'t6'), 30::numeric, 'and the other way round again');
select is(pg_temp.door_data(:a_owner, 'settle', jsonb_build_object('line_ids', pg_temp.pay_ids(:'t7'))) ->> 'total', '150.00',
  'another promoter''s payment stays whole');
-- ======================================================================== the paths nothing else runs (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.door(:a_owner, 'give_away', '{}'), 'value_invalid', 'an unknown referrals action is refused');
create function pg_temp.settings(p_change jsonb) returns text
language sql as $$
  select pg_temp.door('d1c00000-0000-4000-8000-000000000001', 'save_settings', '{"is_referrals_on": true, "referrer_reward_points": "100"}'::jsonb || p_change)
$$;
select is(pg_temp.settings('{"new_customer_reward": "gift"}'), 'value_invalid', 'a reward is points, a voucher or none');
select is(pg_temp.settings('{"new_customer_reward": "voucher", "new_customer_voucher_id": "x"}'), 'voucher_invalid', 'a voucher that is none');
select is(pg_temp.settings('{"promoter_pay_amount": "-1"}'), 'amount_invalid', 'promoter pay is 0 or more');
select is(pg_temp.door(:a_owner, 'save_promoter', '{"id": "x", "name": "Ravi", "mobile": "9811111119"}'), 'value_invalid', 'an id that is no id');
select is(pg_temp.door(:a_owner, 'save_promoter', jsonb_build_object('id', :nobody, 'name', 'Ravi', 'mobile', '9811111119')), 'not_found', 'a promoter who is not there');
select is(pg_temp.door(:a_owner, 'record', '{"job_id": "x"}'), 'value_invalid', 'an order that is none');
select pg_temp.settings('{"promoter_pay_amount": "200"}');
select pg_temp.customer('9833333301', 'Finding One') as f1 \gset
select pg_temp.job('PD-989901', :'f1') as fj1 \gset
select is(pg_temp.door(:a_verifier, 'record', jsonb_build_object('job_id', :'fj1', 'promoter_id', :'p_out')), 'not_allowed', 'who does not change an order names no referrer on it');
select is(pg_temp.door(:a_owner, 'cancel', '{"referral_id": "x", "reason": "R"}'), 'value_invalid', 'a referral that is none');

-- Promoter pay lines, on a referral by the outside promoter.
select is(pg_temp.door(:a_owner, 'record', jsonb_build_object('job_id', :'fj1', 'promoter_id', :'p_out')), 'ok', 'the Super Admin names the promoter');
select is(pg_temp.read_as(:a_owner, format('select public.referral_for_job(%L)', :'fj1')) -> 'referral' ->> 'name', 'Ravi Outside', 'whose name the order shows');
select pg_temp.complete(:'fj1');
select id as line7 from public.promoter_pay_lines where job_id = :'fj1' \gset
select is(pg_temp.door(:a_owner, 'approve', '{"line_ids": ["x"]}'), 'value_invalid', 'a line that is none');
select is(pg_temp.door(:a_owner, 'approve', '{"line_ids": []}'), 'lines_required', 'at least one line');
select is(pg_temp.door(:a_owner, 'settle', jsonb_build_object('line_ids', jsonb_build_array(:'line7'), 'note', repeat('n', 201))), 'note_invalid',
  'a note of at most 200 characters');
select is(pg_temp.door(:a_field1, 'settle', jsonb_build_object('line_ids', jsonb_build_array(:'line7'))), 'not_allowed', 'a field person settles nothing');
select is((select status from public.promoter_pay_lines where id = :'line7'), 'pending_approval', 'the line still waits');
select throws_ok(format('update public.promoter_pay_lines set status = %L, settled_at = now() where id = %L', 'settled', :'line7'), '42501',
  'A promoter pay line cannot move from pending_approval to settled.', 'it never skips its approval, not even inside the database');
select is(pg_temp.door(:a_owner, 'approve', jsonb_build_object('line_ids', jsonb_build_array(:'line7'))), 'ok', 'it is approved');
select throws_ok(format('update public.promoter_pay_lines set status = %L, settled_at = now(), decided_at = now() + interval %L where id = %L', 'settled', '1 day', :'line7'), '42501',
  'The approval of a promoter pay line never changes.', 'and when it was approved stays');
select is(pg_temp.read_as(:super_admin, 'select public.promoter_pay_list(null, null, true)'), null, 'a Product Admin sees no promoter pay');
select is(pg_temp.read_as(:a_owner, 'select public.promoter_pay_list(''2027-01'', ''lost'')'), null, 'a status that is none');
select is(pg_temp.read_as(:super_admin, 'select public.referral_find(''9811111111'')'), '{"matches": []}'::jsonb, 'someone outside the company finds nobody by number');

select * from finish();
rollback;
