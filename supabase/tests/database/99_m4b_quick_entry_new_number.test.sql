-- M4B (DL-5940). Phase 1 section 7.3: a Quick Entry needs the mobile number alone, also when nobody
-- has that number yet. The new customer is then called "New <customer word>" until somebody types
-- the name; the first real name takes its place, and no message or booking page uses the stand-in.
-- A first entry still asks for the name.
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform public.jobs_action(v_session, '198.51.100.78'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.quick(p_user uuid, p_mobile text, p_pending boolean, p_name text) returns text
language sql as $$
  select pg_temp.act(p_user, 'create_quick_entry', jsonb_build_object(
    'button_id', 'd1f20000-0000-4000-8000-000000000001', 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'mobile', p_mobile, 'is_number_pending', p_pending, 'customer_name', p_name))
$$;
create function pg_temp.called(p_mobile text) returns text language sql as $$
  select string_agg(name, ',') from public.customers where mobile = p_mobile
$$;

update public.tenant_settings set customer_label_singular = 'Client'
where tenant_id = 'd1000000-0000-4000-8000-000000000000';

select is(pg_temp.quick(:a_reception, '9822300101', false, null), 'ok', 'a number nobody has yet is enough');
select is(pg_temp.called('+919822300101'), 'New Client', 'the customer is called new, in the company''s own word');
select is((select count(*)::int from public.jobs j join public.customers c on c.id = j.customer_id
           where c.mobile = '+919822300101' and j.order_source = 'quick_entry'), 1, 'and has one order');
select is(pg_temp.quick(:a_reception, '9822300101', false, null), 'duplicate_open_job',
  'the same new number again asks first');
select is(pg_temp.act(:a_reception, 'create_quick_entry', jsonb_build_object(
    'button_id', 'd1f20000-0000-4000-8000-000000000001', 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'mobile', '+91 98223 00101', 'is_number_pending', false, 'duplicate_reason', 'A second bag')), 'ok',
  'and with a reason saves a second order');
select is((select count(distinct c.id) || ' customer, ' || count(j.id) || ' orders' from public.customers c
           join public.jobs j on j.customer_id = c.id where c.mobile = '+919822300101'), '1 customer, 2 orders',
  'two orders for one new number make one customer');
select is(pg_temp.quick(:a_reception, '9822300102', false, '  Asha  '), 'ok', 'a name typed at once is taken');
select is(pg_temp.called('+919822300102'), 'Asha', 'and kept without spaces around it');
select is(pg_temp.quick(:a_reception, '9822300102', false, 'Somebody else'), 'duplicate_open_job',
  'the check for a double order stays');
select is(pg_temp.called('+919822300102'), 'Asha', 'and a known customer keeps the name');
select is(pg_temp.quick(:a_reception, null, true, null), 'ok', 'number pending needs no name either');
select is(pg_temp.quick(:a_reception, '12', false, null), 'mobile_invalid', 'a wrong number is still refused');
select is(pg_temp.act(:a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
    'mobile', '9822300103', 'order_source', 'phone', 'needs_text', 'Something'))), 'name_required',
  'a first entry still asks for the name');
select is(pg_temp.called('+919822300103'), null, 'and makes nobody');

-- The first real name takes the place of the stand-in.
create function pg_temp.pending(p_mobile text) returns boolean language sql as $$
  select is_name_pending from public.customers where mobile = p_mobile
$$;
create function pg_temp.job_of(p_mobile text) returns public.jobs language sql as $$
  select j from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = p_mobile
  order by j.created_at, j.job_number limit 1
$$;
select is(pg_temp.pending('+919822300101'), true, 'a customer without a name is marked');
select is(pg_temp.pending('+919822300102'), false, 'one with a name is not');
select is(app.msg_values(pg_temp.job_of('+919822300101')) ->> 'customer name', 'Client',
  'a message uses the company''s word, not the stand-in');
select is(app.msg_values(pg_temp.job_of('+919822300102')) ->> 'customer name', 'Asha', 'and the name once there is one');
select is(pg_temp.act(:a_reception, 'create_quick_entry', jsonb_build_object(
    'button_id', 'd1f20000-0000-4000-8000-000000000001', 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'mobile', '9822300101', 'is_number_pending', false, 'customer_name', 'Ravi', 'duplicate_reason', 'A third bag')),
  'ok', 'a later Quick Entry with a name saves');
select is(pg_temp.called('+919822300101'), 'Ravi', 'and gives the customer that name');
select is(pg_temp.pending('+919822300101'), false, 'the mark is gone');
select is(app.msg_values(pg_temp.job_of('+919822300101')) ->> 'customer name', 'Ravi', 'and messages use it');

-- A number added later to a named walk-in, when the number belongs to a customer without a name.
select is(pg_temp.quick(:a_reception, '9822300104', false, null), 'ok', 'another new number');
select is(pg_temp.quick(:a_reception, null, true, 'Walk-in Mary'), 'ok', 'a walk-in with a name and no number');
select is(pg_temp.act(:a_reception, 'set_job_mobile', jsonb_build_object('mobile', '9822300104', 'job_id',
    (select j.id from public.jobs j join public.customers c on c.id = j.customer_id where c.name = 'Walk-in Mary'))),
  'ok', 'the number is added to the walk-in''s order');
select is(pg_temp.called('+919822300104'), 'Walk-in Mary', 'the name on the order is kept');

-- Two records joined: the real name stays, whichever record is kept.
select is(pg_temp.quick(:a_reception, '9822300105', false, null), 'ok', 'a third new number');
select pg_temp.login_as(:a_owner);
select lives_ok($$ select public.merge_customers((select id from public.customers where mobile = '+919822300105'),
    (select id from public.customers where mobile = '+919822300102'), 'Same person') $$, 'joined into the one without a name');
reset role;
select set_config('request.jwt.claims', '', true);
select is((select name from public.customers where mobile = '+919822300105'), 'Asha', 'the real name is kept');

-- The mark ends however the name is changed.
select is(pg_temp.quick(:a_reception, '9822300106', false, null), 'ok', 'a fourth new number');
update public.customers set name = 'Leela' where mobile = '+919822300106';
select is(pg_temp.pending('+919822300106'), false, 'a name typed on the customer page ends the mark');

select * from finish();
rollback;
