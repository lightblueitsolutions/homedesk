-- M4B (DL-5925): the place of a location on the map comes from its map link, else from its PIN code.
begin;
\ir _fixtures.psql

select plan(16);
create function pg_temp.point() returns text language sql as $$
  select coalesce(latitude::text, '-') || ' ' || coalesce(longitude::text, '-') from public.branches where id = 'd1b00000-0000-4000-8000-000000000002' $$;
create function pg_temp.source() returns text language sql as $$ select location_source from public.branches where id = 'd1b00000-0000-4000-8000-000000000002' $$;
create function pg_temp.put(p_link text, p_pin text) returns void language sql as $$
  update public.branches set map_link = p_link, pin_code = p_pin where id = 'd1b00000-0000-4000-8000-000000000002' $$;

select is(pg_temp.point(), '- -', 'a location saved before this has no place, and keeps none until it is saved');
update public.branches set phone = '+914840000003' where id = :a_branch_child;
select is(pg_temp.point(), '- -', 'a change of its phone does not touch it');
select pg_temp.put(null, '682001');
select is(pg_temp.point(), '9.966700 76.242700', 'without a link it is the centre of the PIN code');
select is(pg_temp.source(), 'pincode_centre', 'and is stored as that, not as the exact place');
select pg_temp.put(null, '682011');
select is(pg_temp.point(), '9.981700 76.285200', 'and moves with the PIN code');
select pg_temp.put('https://www.google.com/maps/place/x/@10.1,76.1,17z/data=!3d10.012345!4d76.123456', '682011');
select is(pg_temp.point(), '10.012345 76.123456', 'a link wins, read by the same rule as a customer''s link');
select is(pg_temp.source(), 'map_link', 'stored as the exact place');
select pg_temp.put('https://www.google.com/maps/place/x/@10.1,76.1,17z/data=!3d10.012345!4d76.123456', '682001');
select is(pg_temp.point(), '10.012345 76.123456', 'also when the PIN code changes');
select pg_temp.put('https://maps.app.goo.gl/abc', '682001');
select is(pg_temp.point(), '9.966700 76.242700', 'a link without a place in it falls back to the PIN code');
select pg_temp.put('https://maps.app.goo.gl/abc', '999999');
select is(pg_temp.point(), '- -', 'an unknown PIN code gives no place, never a wrong one');
select is(pg_temp.source(), null, 'and says so');
select pg_temp.put('https://maps.google.com/?q=200,300', '682001');
select is(pg_temp.point(), '9.966700 76.242700', 'nor does a link with an impossible place');

-- Through the settings screen.
select pg_temp.login_as(:a_owner);
create function pg_temp.save(p jsonb) returns jsonb language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  return public.admin_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.47'::inet, 'save_branch', p);
end;
$$;
create temp table a as select jsonb_build_object('branch_id', :a_branch_child, 'name', 'North Collection Centre', 'trade_name', 'Demo Healthcare', 'type_label', 'Collection centre',
  'parent_branch_id', :a_branch_parent, 'address_line1', '4 Sample Street', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682011', 'phone', '+914840000002',
  'contact_email', 'north@example.com', 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'is_active', true) as p;
select lives_ok($$select pg_temp.save((select p from a))$$, 'the location page saves');
select is(pg_temp.point(), '9.981700 76.285200', 'and the place follows the PIN code there too');
select pg_temp.save((select p || jsonb_build_object('map_link', 'https://maps.google.com/?q=10.5,76.5') from a));
select is(pg_temp.point(), '10.500000 76.500000', 'or the link');
select is(pg_temp.source(), 'map_link', 'with where it came from');

select * from finish();
rollback;
