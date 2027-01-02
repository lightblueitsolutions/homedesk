-- Phase 3 step 4: vouchers, coupons, flash sales and VIP (Phase 3 section 5). Making vouchers, who
-- may apply them, where and for whom, budget and use limits, typed codes and single-use coupons,
-- flash-sale days and hours, voucher and points on one bill, release when a job is cancelled or the
-- voucher is removed, VIP by hand and automatic, reads per role and two companies. Acceptance lines
-- of section 5.4 are marked [5.4]. Separation of the voucher tables runs in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
\set cust2 '''d1d00000-0000-4000-8000-000000000002'''
\set cust3 '''d1d00000-0000-4000-8000-000000000003'''

-- One action through a server-only door, as the server calls it: 'ok', or the rule key (HINT),
-- else the error code.
create function pg_temp.door(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.95'::inet, p_action, p_args;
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
-- The same, returning the door's data (errors are raised).
create function pg_temp.door_do(p_door text, p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  execute format('select public.%I($1, $2, $3, $4)', p_door) into v using v_session, '198.51.100.95'::inet, p_action, p_args;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
create function pg_temp.vo(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('vouchers_action', p_user, p_action, p_args) $$;
create function pg_temp.vo_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$ select pg_temp.door_do('vouchers_action', p_user, p_action, p_args) $$;
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('money_action', p_user, p_action, p_args) $$;
create function pg_temp.pt(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('points_action', p_user, p_action, p_args) $$;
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
create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
-- A new open job (New stage) of tenant A for a customer, with an invoice of the given amount.
create function pg_temp.new_job(p_number text, p_customer uuid, p_amount text) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                           is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
          'd1a00000-0000-4000-8000-000000000002', p_number, p_customer, current_date, 'Voucher test', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  perform pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'add_invoice_row',
                    jsonb_build_object('job_id', v, 'invoice_number', 'INV-' || p_number, 'amount', p_amount,
                                       'request_key', pg_temp.k()));
  return v;
end;
$$;
-- A voucher form as the screen sends it: Lab sample workspace, both branches, staff pick, from an
-- hour ago for 30 days, no limits; p_extra changes any field.
create function pg_temp.form(p_name text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('name', p_name, 'kind', 'flat_off', 'value', '100', 'max_discount', '', 'min_invoice', '',
                            'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
                            'branch_ids', jsonb_build_array('d1b00000-0000-4000-8000-000000000001',
                                                            'd1b00000-0000-4000-8000-000000000002'),
                            'audience', 'everyone', 'named_customer_ids', '[]'::jsonb, 'how_applied', 'staff_picks',
                            'code', '', 'is_coupon', false, 'valid_from', now() - interval '1 hour',
                            'valid_to', now() + interval '30 days', 'weekdays', '[]'::jsonb, 'time_from', '', 'time_to', '',
                            'budget', '', 'uses_limit', '', 'per_customer_limit', '', 'apply_role_ids', '[]'::jsonb) || p_extra
$$;
create function pg_temp.save(p_name text, p_extra jsonb default '{}') returns uuid
language sql as $$ select (pg_temp.vo_do('d1c00000-0000-4000-8000-000000000001', 'save', pg_temp.form(p_name, p_extra)) ->> 'id')::uuid $$;
create function pg_temp.vid(p_name text) returns uuid language sql as $$ select id from public.vouchers where name = p_name $$;
create function pg_temp.apply(p_job text, p_voucher text, p_bill text default '1000', p_key text default null) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_job), 'voucher_id', pg_temp.vid(p_voucher), 'bill_amount', p_bill,
                            'request_key', coalesce(p_key, pg_temp.k()))
$$;
create function pg_temp.apply_code(p_job text, p_code text, p_bill text default '1000') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_job), 'code', p_code, 'bill_amount', p_bill, 'request_key', pg_temp.k())
$$;
create function pg_temp.given(p_voucher text) returns numeric
language sql as $$ select t.discount_amount from public.vouchers v, app.voucher_totals(v.tenant_id, v.id, null) t where v.name = p_voucher $$;
create function pg_temp.cancel(p_job text) returns void
language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform public.cancel_job(pg_temp.job(p_job), 'customer_cancelled', 'Customer cancelled');
end;
$$;
-- A voucher row as it would be with some fields changed, for the clock checks.
create function pg_temp.open_now(p_voucher text, p_change jsonb) returns text
language sql as $$
  select app.voucher_open_now(jsonb_populate_record(v, p_change)) from public.vouchers v where v.name = p_voucher
$$;
create function pg_temp.local_now() returns timestamp
language sql as $$ select now() at time zone ts.time_zone from public.tenant_settings ts where ts.tenant_id = 'd1000000-0000-4000-8000-000000000000' $$;

-- ======================================================================== the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.vouchers_action(%L, '1.2.3.4', 'save', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the vouchers door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and (p.proname like 'voucher%' or p.proname like 'vip\_%' or p.proname in ('run_auto_vip', 'customer_is_vip', 'points_paid_on_bill'))
    and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no voucher action or calculation can be called directly by a signed-in user');

-- ======================================================================== making vouchers
select is(pg_temp.vo(:a_manager, 'save', pg_temp.form('Flat 300')), 'not_allowed',
  'a branch manager cannot make vouchers (Owner only by default)');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form(' ')), 'name_required', 'a voucher needs a name');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"kind": "percent_off", "value": "120"}')), 'voucher_value_invalid',
  'a percentage is at most 100');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', jsonb_build_object('valid_to', now() - interval '2 hours'))),
  'voucher_dates_invalid', 'the end is after the start');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"workspace_ids": []}')), 'voucher_where_required',
  'at least one workspace is switched on');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"how_applied": "code", "code": "a b"}')), 'voucher_code_invalid',
  'a typed code is letters, digits or dashes');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"time_from": "19:00", "time_to": "17:00"}')), 'voucher_hours_invalid',
  'flash-sale hours end after they start');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"audience": "named"}')), 'voucher_named_required',
  '"Named customers" needs at least one customer');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', jsonb_build_object('workspace_ids', jsonb_build_array('e2a00000-0000-4000-8000-000000000001')))),
  'voucher_invalid', 'another company''s workspace cannot be switched on');

select pg_temp.save('Flat 300', '{"value": "300", "budget": "1000"}');
select is((select array(select r.base_key from public.roles r where r.id = any (v.apply_role_ids) order by 1) from public.vouchers v
           where v.id = pg_temp.vid('Flat 300')), array['branch_manager', 'owner'],
  '"Who can apply" starts as the Owner and Branch Manager roles');
select ok(exists (select 1 from public.activity_log a where a.tenant_id = :tenant_a and a.record_type = 'vouchers'
                  and a.ip_address = '198.51.100.95'), 'the change is in the activity log with the visitor address');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key)
           select %L, %L, %L, j.id, j.customer_id, 'use', 5, gen_random_uuid() from public.jobs j where j.job_number = 'LS-000001'$$,
         :tenant_a, :a_branch_parent, pg_temp.vid('Flat 300'))),
  '42501', 'the Owner cannot write a voucher use directly');
select is(pg_temp.as_role(:a_owner, 'none',
  format($$insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key)
           select %L, %L, %L, j.id, j.customer_id, 'use', 5, gen_random_uuid() from public.jobs j where j.job_number = 'LS-000001'$$,
         :tenant_a, :a_branch_parent, pg_temp.vid('Flat 300'))),
  'voucher_use_action', 'not even the database owner without the voucher action');

-- ======================================================================== budget [5.4]
select pg_temp.new_job('LS-980101', :cust1, '1000');
select pg_temp.new_job('LS-980102', :cust2, '1000');
select pg_temp.new_job('LS-980103', :cust3, '1000');
select pg_temp.new_job('LS-980104', :cust1, '1000');
create temp table a1 as select pg_temp.vo_do(:a_manager, 'apply', pg_temp.apply('LS-980101', 'Flat 300', '1000',
  'a1000000-0000-4000-8000-000000000001')) as v;
select is((select v ->> 'discount' from a1)::numeric, 300::numeric, 'the manager applies 300 off: the screen says to give 300 off');
select is(pg_temp.vo_do(:a_manager, 'apply', pg_temp.apply('LS-980101', 'Flat 300', '1000', 'a1000000-0000-4000-8000-000000000001')) ->> 'repeat',
  'true', 'the same tap sent twice applies it once');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980101', 'Flat 300')), 'voucher_one_per_job', 'one voucher per job');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980102', 'Flat 300')), 'ok', 'second use');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980103', 'Flat 300')), 'ok', 'third use: 900 of the 1,000 budget');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980104', 'Flat 300')), 'voucher_budget_used_up',
  'a use past the 1,000 budget is refused [5.4]');
select is(pg_temp.given('Flat 300'), 900.00::numeric, 'the voucher has given 900');

-- ======================================================================== release on cancel [5.4]
select pg_temp.cancel('LS-980103');
select is(pg_temp.given('Flat 300'), 600.00::numeric, 'a cancelled job gives the use and budget back [5.4]');
select is((select count(*) from public.voucher_uses where job_id = pg_temp.job('LS-980103') and entry_kind = 'release'), 1::bigint,
  'as a release entry; the use itself is never changed');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980104', 'Flat 300')), 'ok', 'so the next use fits the budget again');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.voucher_uses set discount_amount = 1 where job_id = %L$$,
  pg_temp.job('LS-980101'))), '42501', 'voucher uses are never edited');

-- ======================================================================== per customer, who may apply [5.4]
select pg_temp.save('Once each', '{"per_customer_limit": "1"}');
select pg_temp.new_job('LS-980105', :cust2, '1000');
select pg_temp.new_job('LS-980106', :cust2, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980105', 'Once each')), 'ok', 'a customer uses it once');
select is(pg_temp.vo(:a_reception, 'apply', pg_temp.apply('LS-980106', 'Once each')), 'voucher_not_allowed',
  'a receptionist is not in "Who can apply"');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980106', 'Once each')), 'voucher_customer_used_up',
  'the same customer cannot use it twice [5.4]');
select is(pg_temp.vo(:a_manager, 'remove', jsonb_build_object('job_id', pg_temp.job('LS-980105'), 'reason', ' ',
  'request_key', pg_temp.k())), 'reason_required', 'removing a voucher needs a reason');
select is(pg_temp.vo(:a_manager, 'remove', jsonb_build_object('job_id', pg_temp.job('LS-980105'), 'reason', 'Wrong voucher',
  'request_key', pg_temp.k())), 'ok', 'the manager removes it from the open job');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980106', 'Once each')), 'ok', 'and the customer''s use is back');

-- ======================================================================== total uses
select pg_temp.save('Two in all', '{"uses_limit": "2"}');
select pg_temp.new_job('LS-980191', :cust1, '1000');
select pg_temp.new_job('LS-980192', :cust2, '1000');
select pg_temp.new_job('LS-980193', :cust3, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980191', 'Two in all')), 'ok', 'one of two uses');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980192', 'Two in all')), 'ok', 'the second, by another customer');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980193', 'Two in all')), 'voucher_uses_used_up',
  'a use past the total is refused, whoever asks');
select pg_temp.cancel('LS-980192');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980193', 'Two in all')), 'ok', 'a cancelled order gives its use back');

-- ======================================================================== typed code, minimum, percentage cap
select pg_temp.save('Save 10', '{"kind": "percent_off", "value": "10", "max_discount": "50", "min_invoice": "500", "how_applied": "code", "code": "save10"}');
select is((select code from public.vouchers where id = pg_temp.vid('Save 10')), 'SAVE10', 'codes are kept in capitals');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('Again', '{"how_applied": "code", "code": "SAVE10"}')), 'voucher_code_taken',
  'two vouchers cannot share a code');
select pg_temp.new_job('LS-980107', :cust3, '1000');
select pg_temp.new_job('LS-980108', :cust3, '300');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980107', 'Save 10')), 'voucher_needs_code',
  'a code voucher is applied with the customer''s code');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply_code('LS-980107', 'NOPE99')), 'voucher_code_unknown', 'an unknown code');
select is(pg_temp.vo_do(:a_manager, 'apply', pg_temp.apply_code('LS-980107', ' save10 ')) ->> 'discount', '50.00',
  '10% of 1,000 is 100, held to the 50 maximum; typing is forgiving');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply_code('LS-980108', 'SAVE10', '300')), 'voucher_below_minimum',
  'a bill below the minimum is refused');

-- ======================================================================== coupons [5.4]
select pg_temp.save('Coupon 200', '{"value": "200", "is_coupon": true}');
select is(pg_temp.vo(:a_manager, 'make_coupons', jsonb_build_object('voucher_id', pg_temp.vid('Coupon 200'), 'count', '3')),
  'not_allowed', 'a branch manager cannot make coupon codes');
select is(pg_temp.vo(:a_owner, 'make_coupons', jsonb_build_object('voucher_id', pg_temp.vid('Coupon 200'), 'count', '1001')),
  'coupon_count_invalid', 'at most 1,000 at a time');
select is(pg_temp.vo_do(:a_owner, 'make_coupons', jsonb_build_object('voucher_id', pg_temp.vid('Coupon 200'), 'count', '3')) ->> 'made',
  '3', 'the Owner makes 3 single-use codes');
select is((select (a.new_values ->> 'count') from public.activity_log a where a.tenant_id = :tenant_a
           and a.action = 'loyalty.voucher.coupons_made' and a.record_id = pg_temp.vid('Coupon 200')), '3',
  'making codes is in the activity log: who, how many (TC-P3M2-07)');
select ok((select bool_and(code ~ '^[A-HJ-NP-Z2-9]{8}$') from public.voucher_codes where voucher_id = pg_temp.vid('Coupon 200')),
  'of 8 easy-to-read letters and digits');
create temp table cc as select code from public.voucher_codes where voucher_id = pg_temp.vid('Coupon 200') order by code limit 1;
select pg_temp.new_job('LS-980109', :cust1, '1000');
select pg_temp.new_job('LS-980110', :cust2, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980109', 'Coupon 200')), 'voucher_needs_code',
  'a coupon is applied with its code');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply_code('LS-980109', (select code from cc))), 'ok', 'a coupon code works once');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply_code('LS-980110', (select code from cc))), 'coupon_used',
  'and is refused the second time [5.4]');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.voucher_codes set used_at = null where code = %L$$,
  (select code from cc))), '42501', 'a used code cannot be freed by hand');
select pg_temp.cancel('LS-980109');
select is((select used_at from public.voucher_codes where code = (select code from cc)), null,
  'cancelling the job frees its coupon code');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply_code('LS-980110', (select code from cc))), 'ok', 'which can then be used');

-- ======================================================================== flash sale [5.4]
select is(pg_temp.save('Evening', jsonb_build_object('weekdays', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) is not null, true,
  'a voucher with every day switched on');
select is((select weekdays from public.vouchers where id = pg_temp.vid('Evening')), null, 'is kept as "all days"');
select is(pg_temp.open_now('Evening', jsonb_build_object('weekdays', array[extract(isodow from pg_temp.local_now())::int])), null,
  'open on today''s weekday');
select is(pg_temp.open_now('Evening', jsonb_build_object('weekdays', array[(extract(isodow from pg_temp.local_now())::int % 7) + 1])),
  'voucher_wrong_day', 'refused on another day');
select is(pg_temp.open_now('Evening', jsonb_build_object('time_from', '00:00',
  'time_to', to_char(date_trunc('minute', pg_temp.local_now()), 'HH24:MI'))), null,
  'a sale ending at this minute still takes this minute (19:00 is in a 17:00 to 19:00 sale)');
-- (In the first minute of the day no sale can have ended today: there the sale starts in one minute.)
select is(pg_temp.open_now('Evening', case when pg_temp.local_now()::time < '00:01'
  then jsonb_build_object('time_from', '00:01', 'time_to', '23:59')
  else jsonb_build_object('time_from', '00:00', 'time_to', to_char(pg_temp.local_now() - interval '1 minute', 'HH24:MI')) end), 'voucher_wrong_hour',
  'one minute after the end is refused (19:01) [5.4]');
select is(pg_temp.open_now('Evening', jsonb_build_object('valid_to', now() - interval '1 second')), 'voucher_ended', 'after its end date');
select is(pg_temp.vo(:a_owner, 'switch', jsonb_build_object('id', pg_temp.vid('Evening'), 'is_active', false)), 'ok', 'switched off');
select pg_temp.new_job('LS-980111', :cust3, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980111', 'Evening')), 'voucher_off', 'a switched-off voucher is refused');

-- ======================================================================== VIP [5.4]
select pg_temp.save('VIP 50', '{"value": "50", "audience": "vip"}');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980111', 'VIP 50')), 'voucher_vip_only', 'a VIP voucher needs a VIP');
select is(pg_temp.as_role(:a_owner, 'authenticated', format($$update public.customers set is_vip = true, vip_since = now() where id = %L$$, :cust3)),
  'vip_use_action', 'VIP is set only with "Set VIP"');
select is(pg_temp.vo(:a_reception, 'set_vip', jsonb_build_object('customer_id', :cust3, 'is_vip', true)), 'not_allowed',
  'a receptionist cannot set VIP');
select is(pg_temp.vo(:a_manager, 'set_vip', jsonb_build_object('customer_id', :cust3, 'is_vip', true)), 'ok', 'a branch manager can');
select ok((select is_vip and vip_since is not null from public.customers where id = :cust3), 'the customer is VIP since now');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980111', 'VIP 50')), 'ok', 'and the VIP voucher applies');

-- Automatic VIP: recorded sales of more than the company's amount in 12 months.
select is(pg_temp.vo(:a_manager, 'vip_settings', '{"auto_vip_sales_amount": "500"}'), 'not_allowed',
  'a branch manager cannot change the automatic VIP amount');
select is(pg_temp.vo(:a_owner, 'vip_settings', '{"auto_vip_sales_amount": "500"}'), 'ok', 'the Owner sets 500');
select pg_temp.new_job('LS-980112', :cust2, '800');
update public.jobs set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = jobs.workspace_id and s.tag = 'completed'),
  stage_changed_at = now(), completed_at = now(), completed_by = :a_manager
where id = pg_temp.job('LS-980112');
select ok(app.run_auto_vip() >= 1, 'the nightly run makes customers above the amount VIP');
select is((select is_vip from public.customers where id = :cust2), true, 'the customer with 800 of sales is VIP');
select is((select is_vip from public.customers where id = :cust1), false, 'a customer without recorded sales is not');

-- ======================================================================== voucher and points together
select pg_temp.pt(:a_owner, 'save_settings', jsonb_build_object('is_loyalty_on', true, 'earn_percent', '1',
  'no_earn_workspace_ids', '[]'::jsonb, 'is_earn_on_pay_later', true, 'expiry_months', 12, 'is_voucher_with_points', false,
  'min_redeem_points', '0'));
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date,
                                  request_key, created_by)
values (:tenant_a, :a_branch_parent, :cust1, 'correction_plus', 50, current_date + 60, 'Test batch', current_date,
        gen_random_uuid(), :a_owner);
update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select pg_temp.save('Small', '{"value": "10"}');
select pg_temp.new_job('LS-980113', :cust1, '1000');
select pg_temp.new_job('LS-980114', :cust1, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980113', 'Small')), 'ok', 'a voucher on the job');
select is(pg_temp.pt(:a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-980113'), 'points', '5',
  'request_key', pg_temp.k())), 'voucher_points_together', 'then points on the same job are refused [5.4]');
select is(pg_temp.pt(:a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-980114'), 'points', '5',
  'request_key', pg_temp.k())), 'ok', 'points on another job');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980114', 'Small')), 'voucher_points_together',
  'then a voucher on that job is refused');
select is(pg_temp.read_as(:a_manager, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980114'))) ->> 'points_block',
  'true', 'and the job card says why');
select pg_temp.pt(:a_owner, 'save_settings', jsonb_build_object('is_loyalty_on', true, 'earn_percent', '1',
  'no_earn_workspace_ids', '[]'::jsonb, 'is_earn_on_pay_later', true, 'expiry_months', 12, 'is_voucher_with_points', true,
  'min_redeem_points', '0'));
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980114', 'Small')), 'ok',
  'when the company allows both, the voucher applies');
update public.sms_templates set is_active = true where event_key = 'otp_points_redeem';

-- ======================================================================== free delivery
select pg_temp.save('Free delivery', '{"kind": "free_delivery", "value": ""}');
select pg_temp.new_job('LS-980115', :cust3, '1000');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980115', 'Free delivery')), 'voucher_nothing_off',
  'free delivery on a job without a delivery fee gives nothing');
select pg_temp.m(:a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-980115'), 'is_customer_paying', true,
  'amount', '60', 'request_key', pg_temp.k()));
select is(pg_temp.vo_do(:a_manager, 'apply', pg_temp.apply('LS-980115', 'Free delivery')) ->> 'discount', '60.00',
  'with a 60 delivery fee it is 60 off');
select is((select delivery_fee_amount from app.money_bill_totals(:tenant_a, pg_temp.job('LS-980115'))), 0.00::numeric,
  'and the delivery fee on the bill is now off, so nobody collects it (DL-1720)');
select is((select reason from public.delivery_fees where job_id = pg_temp.job('LS-980115') order by created_at desc limit 1),
  'Free delivery voucher', 'as a new fee row; the 60 row is kept');
select is(pg_temp.m(:a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-980115'), 'is_customer_paying', true,
  'amount', '80', 'reason', 'Far away', 'request_key', pg_temp.k())), 'voucher_free_delivery',
  'while the voucher is on, the fee cannot be charged again');
select is(pg_temp.vo(:a_manager, 'remove', jsonb_build_object('job_id', pg_temp.job('LS-980115'), 'reason', 'Not eligible',
  'request_key', pg_temp.k())), 'ok', 'the manager removes the free delivery voucher');
select is((select delivery_fee_amount from app.money_bill_totals(:tenant_a, pg_temp.job('LS-980115'))), 60.00::numeric,
  'and the 60 fee is due again');
select is((select count(*) from public.delivery_fees where job_id = pg_temp.job('LS-980115')), 3::bigint,
  'fee rows only ever added: 60, off, 60 back');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980115', 'Free delivery')), 'ok', 'applied again');
select pg_temp.cancel('LS-980115');
select is((select is_customer_paying from public.delivery_fees where job_id = pg_temp.job('LS-980115')
           order by created_at desc, id desc limit 1), true, 'cancelling the job releases it and puts the fee row back');

-- The bill before discount (S2): never below the invoice already recorded (DL-1722).
select pg_temp.new_job('LS-980117', :cust3, '1000');
select pg_temp.m(:a_manager, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('LS-980117'), 'invoice_number', 'INV-9801',
  'amount', '900', 'request_key', pg_temp.k()));
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980117', 'Small', '800')), 'voucher_bill_below_invoice',
  'a typed bill below the recorded invoice is refused');

-- An AI assistant's session never applies a voucher by role (S1, DL-1005).
select pg_temp.login_as(:a_manager);
select ok(app.voucher_may_apply((select v from public.vouchers v where v.name = 'Small')), 'the manager may apply it');
update app_auth.sessions set is_ai_connector = true
where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
select ok(not app.voucher_may_apply((select v from public.vouchers v where v.name = 'Small')),
  'the same manager through an AI assistant may not');
select set_config('request.jwt.claims', '', true);

-- ======================================================================== reads
select pg_temp.new_job('LS-980116', :cust3, '1000');
select ok(pg_temp.read_as(:a_manager, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980116'))) -> 'vouchers'
          @> jsonb_build_array(jsonb_build_object('name', 'Small')),
  'the job card offers the manager the vouchers open for this job');
select ok(not (pg_temp.read_as(:a_manager, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980116'))) -> 'vouchers'
          @> jsonb_build_array(jsonb_build_object('name', 'Flat 300'))),
  'but not one whose budget cannot take another use');
select is(pg_temp.read_as(:a_manager, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980116'))) ->> 'has_code_vouchers',
  'true', 'and says a code can be typed');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980116'))) -> 'vouchers'),
  0, 'a receptionist is offered none (not in "Who can apply")');
select is(pg_temp.read_as(:a_manager, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980111'))) -> 'use' ->> 'name',
  'VIP 50', 'the job card shows the voucher on the job');
select is(pg_temp.read_as(:b_owner, format('select public.vouchers_for_job(%L)', pg_temp.job('LS-980116'))), null,
  'another company learns nothing about the job');
select is(pg_temp.read_as(:a_manager, 'select public.voucher_list()'), null, 'the voucher list is for voucher managers');
select is((select x ->> 'discount_given' from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.voucher_list()')) x
           where x ->> 'name' = 'Flat 300'), '900.00', 'the Owner sees what each voucher has given');
select is(pg_temp.read_as(:a_manager, format('select public.voucher_coupon_codes(%L)', pg_temp.vid('Coupon 200'))), null,
  'coupon codes are like cash: managers of vouchers only');
select is(jsonb_array_length(pg_temp.read_as(:a_owner, format('select public.voucher_coupon_codes(%L)', pg_temp.vid('Coupon 200')))),
  3, 'the Owner downloads the 3 codes');
select is(pg_temp.read_as(:b_owner, format('select public.voucher_coupon_codes(%L)', pg_temp.vid('Coupon 200'))), null,
  'another company cannot');
select ok(not (pg_temp.read_as(:b_owner, 'select public.voucher_list()') @> jsonb_build_array(jsonb_build_object('name', 'Small'))),
  'and sees only its own vouchers');

-- ======================================================================== two companies
select is(pg_temp.vo(:b_owner, 'apply', jsonb_build_object('job_id', pg_temp.job('TD-000001'), 'voucher_id', pg_temp.vid('Small'),
  'bill_amount', '500', 'request_key', pg_temp.k())), 'not_found', 'another company''s voucher cannot be applied');
select is(pg_temp.vo(:b_owner, 'apply', pg_temp.apply('LS-980116', 'Small')), 'not_found', 'nor to another company''s job');
select is(pg_temp.vo(:b_owner, 'set_vip', jsonb_build_object('customer_id', :cust1, 'is_vip', true)), 'not_found',
  'nor another company''s customer made VIP');

-- ======================================================================== the paths nothing else runs (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.vo(:a_owner, 'give_away', '{}'), 'value_invalid', 'an unknown voucher action is refused');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"id": "x"}')), 'value_invalid', 'an id that is no id is a refusal, not a fault of the server');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"kind": "gift"}')), 'value_invalid', 'a voucher of an unknown kind');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('x', '{"uses_limit": "0"}')), 'limit_invalid', 'a limit is a whole number from 1');

-- A voucher saved again.
select pg_temp.save('Weekend 50', '{"value": "50", "weekdays": [7, 6]}');
create temp table wk as select pg_temp.vid('Weekend 50') as id;
select is((select weekdays from public.vouchers where id = (select id from wk)), array[6, 7]::smallint[], 'the days it counts on are kept in order');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('Weekend 60', jsonb_build_object('id', :nobody))), 'not_found', 'a voucher that is not there is not changed');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('Weekend 60', jsonb_build_object('id', (select id from wk), 'value', '60', 'kind', 'percent_off', 'max_discount', '90',
  'uses_limit', '5'))), 'ok', 'an unused voucher can be changed as a whole');
select is((select row(name, kind, value_amount, max_discount_amount, uses_limit, weekdays is null)::text from public.vouchers where id = (select id from wk)),
  '("Weekend 60",percent_off,60.00,90.00,5,t)', 'and every field is kept');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('Weekend 60', jsonb_build_object('id', (select id from wk), 'is_coupon', true))), 'voucher_kind_fixed',
  'a voucher does not become a coupon');
select is(pg_temp.vo(:a_owner, 'save', pg_temp.form('Flat 300', jsonb_build_object('id', pg_temp.vid('Flat 300'), 'kind', 'free_delivery'))), 'voucher_kind_fixed',
  'and a used one keeps its kind');
select is(pg_temp.vo(:a_manager, 'switch', jsonb_build_object('id', (select id from wk), 'is_active', false)), 'not_allowed', 'a manager switches none off');
select is(pg_temp.vo(:a_owner, 'switch', jsonb_build_object('id', :nobody, 'is_active', false)), 'not_found', 'one that is not there');
select is(pg_temp.vo(:a_owner, 'make_coupons', jsonb_build_object('voucher_id', (select id from wk), 'count', '3')), 'not_found', 'only a coupon voucher makes codes');
select throws_ok('update public.voucher_codes set code = ''AAAA1111'' where id = (select id from public.voucher_codes limit 1)', '42501', 'A coupon code cannot change.',
  'a code that was handed out never changes');

-- Where, for whom and from when.
select is(pg_temp.open_now('Weekend 60', jsonb_build_object('valid_from', now() + interval '1 day')), 'voucher_not_started', 'not before it starts');
create function pg_temp.fits(p_change jsonb, p_job text) returns text
language sql as $$
  select app.voucher_fits_job(jsonb_populate_record(v, p_change), j) from public.vouchers v, public.jobs j where v.id = (select id from wk) and j.job_number = p_job
$$;
select pg_temp.new_job('LS-980990', :cust1, '1000');
select is(pg_temp.fits('{}', 'LS-980990'), null, 'it fits an order of its workspace and branch');
select is(pg_temp.fits('{"workspace_ids": ["d1a00000-0000-4000-8000-000000000001"]}', 'LS-980990'), 'voucher_not_here', 'not another workspace');
select is(pg_temp.fits(jsonb_build_object('audience', 'named', 'named_customer_ids', jsonb_build_array(:cust2)), 'LS-980990'), 'voucher_not_for_customer',
  'nor a customer it does not name');
select pg_temp.new_job('LS-980991', :cust1, '1000');
update public.jobs set completed_at = now(), stage_id = (select s.id from public.workspace_stages s where s.workspace_id = jobs.workspace_id and s.tag = 'completed')
where job_number = 'LS-980991';
select is(pg_temp.fits('{"audience": "new_customers"}', 'LS-980990'), 'voucher_new_only', 'nor, when it is for new customers, someone served before');

-- Applying and taking off.
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980991', 'Weekend 60')), 'job_ended', 'none on an order that is over');
create function pg_temp.off(p_job text, p_key text default gen_random_uuid()::text) returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_job), 'reason', 'Wrong voucher', 'request_key', p_key) $$;
select is(pg_temp.vo(:a_manager, 'remove', pg_temp.off('LS-980990')), 'not_found', 'nothing to take off');
select is(pg_temp.vo(:a_manager, 'remove', pg_temp.off('LS-980991')), 'job_ended', 'nothing is taken off an order that is over');
select is(pg_temp.vo(:a_manager, 'apply', pg_temp.apply('LS-980990', 'Weekend 60')), 'ok', 'a voucher is applied');
select is(pg_temp.vo(:a_reception, 'remove', pg_temp.off('LS-980990')), 'voucher_not_allowed', 'who may not apply it may not take it off');
create temp table offkey as select pg_temp.k() as k, (select count(*) from public.voucher_uses) as n;
select is(pg_temp.vo(:a_manager, 'remove', pg_temp.off('LS-980990', (select k from offkey))), 'ok', 'the manager takes it off');
select is(pg_temp.vo_do(:a_manager, 'remove', pg_temp.off('LS-980990', (select k from offkey))), '{"repeat": true}'::jsonb, 'sent twice it says so');
select is((select count(*) from public.voucher_uses), (select n + 1 from offkey), 'and is one line');

select * from finish();
rollback;
