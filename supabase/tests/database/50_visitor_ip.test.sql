-- The visitor's internet address passed in by HomeDesk's trusted server functions (login thread
-- request, 22 Nov 2026). The address is honoured only with a signature that only trusted database
-- functions can make, so a signed-in user cannot fake it by any route: set_config, request headers
-- or calling the setter. Each test failed before the change.
begin;
\ir _fixtures.psql

select plan(10);

-- Writes one activity log row as the A owner (renames the receptionist) and returns its address.
create function pg_temp.logged_ip(p_name text) returns inet
language plpgsql as $$
declare v inet;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform set_config('role', 'authenticated', true);
  update public.staff_profiles set full_name = p_name where id = 'd1c00000-0000-4000-8000-000000000003';
  perform set_config('role', 'none', true);
  select ip_address into v from public.activity_log
  where record_id = 'd1c00000-0000-4000-8000-000000000003' and new_values ->> 'full_name' = p_name;
  return v;
end;
$$;

-- The platform's own proxy address, as every request through HomeDesk's server would carry.
select set_config('request.headers', '{"x-forwarded-for": "10.0.0.1"}', true);

-- ---------------------------------------------------------------- trusted path
select app.set_visitor_ip('203.0.113.7');
select is(pg_temp.logged_ip('Trusted One'), '203.0.113.7'::inet,
  'a visitor address set by a trusted server function is logged');
select is(app.request_ip(), '203.0.113.7'::inet, 'request_ip returns the trusted visitor address');
select app.set_visitor_ip(null);
select is(app.request_ip(), '10.0.0.1'::inet, 'clearing the visitor address falls back to the platform address');

-- ---------------------------------------------------------------- spoofing
-- A signed-in user sets the setting directly (the same as set_config through any route).
select pg_temp.login_as(:a_manager);
set local role authenticated;
select set_config('homedesk.visitor_ip', '198.51.100.9', true);
select set_config('homedesk.visitor_ip_sig', repeat('0', 64), true);
reset role;
select is(pg_temp.logged_ip('Spoof One'), '10.0.0.1'::inet,
  'a visitor address a user set themselves is ignored');

-- A user keeps a real signature but swaps the address.
select app.set_visitor_ip('203.0.113.7');
select set_config('homedesk.visitor_ip', '198.51.100.9', true);
select is(app.request_ip(), '10.0.0.1'::inet, 'a real signature does not cover a swapped address');
select set_config('homedesk.visitor_ip', '', true);

-- A request header with the setting's name is ignored.
select set_config('request.headers',
  '{"x-forwarded-for": "10.0.0.1", "homedesk.visitor_ip": "198.51.100.9", "x-homedesk-visitor-ip": "198.51.100.9"}', true);
select is(app.request_ip(), '10.0.0.1'::inet, 'a request header cannot set the visitor address');

-- Signed-in users and visitors cannot call the setter or read the signing key.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ select app.set_visitor_ip('198.51.100.9') $$, '42501', null,
  'a signed-in user cannot call the visitor address setter');
select throws_ok($$ select * from app.request_secrets $$, '42501', null,
  'a signed-in user cannot read the signing key');
reset role;
set local role anon;
select throws_ok($$ select app.set_visitor_ip('198.51.100.9') $$, '42501', null,
  'a signed-out visitor cannot call the visitor address setter');
reset role;

-- The signing key is random, not empty.
select ok((select octet_length(secret) >= 32 from app.request_secrets), 'the signing key is at least 32 random bytes');

select * from finish();
rollback;
