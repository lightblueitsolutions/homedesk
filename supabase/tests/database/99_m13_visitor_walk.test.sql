-- Links for customers and the separation of two companies (M13). Each company has a tracking link, a
-- rating link, a location link, a booking link and a balance link. A link shows and changes only what
-- belongs to its own company, also when a visitor sends the other company's records with it.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(6);

-- The code of a link says whose it is: 43 letters, the first ones the kind and the company.
create function pg_temp.code(p_kind text, p_tenant uuid) returns text language sql immutable as $$ select rpad(p_kind || left(p_tenant::text, 2), 43, 'M13') $$;
create function pg_temp.w(p_tenant uuid, p_name text) returns uuid language sql stable as $$ select val::uuid from world where tenant = p_tenant and name = p_name $$;
create temp table two as select t.tenant, o.tenant as other from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant where t.name = 'tenant';
set local session_replication_role = replica;
delete from public.tracking_links;
delete from public.booking_links;
delete from public.branch_pincodes;
insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select tenant, pg_temp.w(tenant, 'job_road'), pg_temp.w(tenant, 'branch'), extensions.digest(pg_temp.code('t', tenant), 'sha256'), now() + interval '1 day' from two;
insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select tenant, pg_temp.w(tenant, 'job_done'), pg_temp.w(tenant, 'branch'), extensions.digest(pg_temp.code('r', tenant), 'sha256'), now() + interval '1 day' from two;
insert into public.location_requests (tenant_id, branch_id, job_id, address_id, attached_at, token_hash, channel, expires_at, max_uses)
select tenant, pg_temp.w(tenant, 'branch'), pg_temp.w(tenant, 'job_plain'), pg_temp.w(tenant, 'address'), now(), extensions.digest(pg_temp.code('l', tenant), 'sha256'), 'copy', now() + interval '1 day', 3 from two;
insert into public.booking_links (tenant_id, branch_id, is_on, workspace_ids, booking_ahead_days, daily_limit_per_mobile, link_code_hash)
select tenant, pg_temp.w(tenant, 'branch'), true, array[pg_temp.w(tenant, 'workspace')], 7, 3, extensions.digest(pg_temp.code('b', tenant), 'sha256') from two;
insert into public.wallet_share_links (tenant_id, customer_id, token_hash, expires_at, request_key, created_by)
select tenant, pg_temp.w(tenant, 'customer'), app.auth_hash_token(pg_temp.code('w', tenant)), now() + interval '1 day', gen_random_uuid(), pg_temp.w(tenant, 'owner') from two;
insert into public.sms_otps (id, tenant_id, purpose, mobile, code_hash, expires_at, verified_at, consumed_at, request_key)
select md5(tenant::text)::uuid, tenant, 'booking', (select mobile from public.customers c where c.id = pg_temp.w(tenant, 'customer')), 'M13', now() + interval '5 minutes', now(), now(), gen_random_uuid() from two;
insert into booking_private.sessions (tenant_id, booking_link_id, mobile, otp_id, token_hash, expires_at)
select tenant, (select id from public.booking_links b where b.tenant_id = two.tenant), (select mobile from public.customers c where c.id = pg_temp.w(tenant, 'customer')), md5(tenant::text)::uuid,
       extensions.digest(pg_temp.code('s', tenant), 'sha256'), now() + interval '20 minutes' from two;
insert into public.staff_photos select (jsonb_populate_record(p, jsonb_build_object('id', gen_random_uuid(), 'tenant_id', two.tenant, 'staff_id', pg_temp.w(two.tenant, 'field')))).* from two, public.staff_photos p
where p.staff_id = (select staff_id from public.staff_photos limit 1) on conflict do nothing;
set local session_replication_role = origin;
select pg_temp.take_ids();
insert into ids select trade_name, id_of, 'trade name' from (select trade_name, tenant_id as id_of from public.branches where trade_name is not null) x on conflict do nothing;
delete from ids where id in (select id from ids group by id having count(distinct tenant) > 1);
select set_config('request.jwt.claims', '', true);

-- What a visitor sees with the link of one company.
create temp table seen (tenant uuid, page text, a text);
do $$
declare
  r record;
  v text;
  f record;
begin
  for r in select * from two loop
    for f in select * from (values
        ('tracking', format('select public.tracking_page(%L, ''198.18.0.11'')::text', pg_temp.code('t', r.tenant))),
        ('driver photo', format('select public.tracking_staff_photo(%L)::text', pg_temp.code('t', r.tenant))),
        ('rating', format('select public.rating_page(%L)::text', pg_temp.code('r', r.tenant))),
        ('location', format('select public.locate_page(%L, ''198.18.0.11'')::text', pg_temp.code('l', r.tenant))),
        ('booking', format('select public.booking_page(%L, ''198.18.0.11'')::text', pg_temp.code('b', r.tenant))),
        ('booking, signed in', format('select public.booking_session_info(%L, ''198.18.0.11'')::text', pg_temp.code('s', r.tenant))),
        ('balance', format('select public.wallet_shared(%L)::text', pg_temp.code('w', r.tenant))),
        ('formats', format('select public.link_regional(''tracking'', %L)::text', pg_temp.code('t', r.tenant)))) y(page, q) loop
      execute f.q into v;
      insert into seen values (r.tenant, f.page, v);
    end loop;
  end loop;
end;
$$;
select is((select string_agg(page || ': ' || pg_temp.others_in(tenant, a), e'\n') from seen where pg_temp.others_in(tenant, a) is not null), null, 'no link shows anything of the other company');
select is((select string_agg(page, ', ' order by page) from (select page from seen where a is null or a ~ '"state": "(not_found|closed|expired|gone)"' or a !~ '[a-z]' group by page) x), null, 'and every one of them opens');
select ok(not exists (select 1 from seen where page <> 'driver photo' and position((select b.trade_name from public.branches b where b.id = pg_temp.w(seen.tenant, 'branch')) in a) = 0 and page in ('tracking', 'rating', 'location', 'booking', 'balance')), 'with the name of its own company');

-- What a visitor changes. One answer for each try, taken back at once.
create function pg_temp.visit(p_tenant uuid, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin
    delete from wrote;
    execute p_sql into v;
    raise exception using errcode = 'P0999', message = 'did ' || coalesce((select string_agg(distinct left(w.tenant::text, 2) || ':' || w.t, ' ') from wrote w), 'nothing')
      || coalesce(' OTHERS ' || (select string_agg(distinct pg_temp.others_in(w.tenant, w.new_row), '; ') from wrote w), '') || '|' || coalesce(v, '');
  exception when others then return sqlerrm;
  end;
end;
$$;
-- A request on the booking page of one company, for a workspace and an address of the same or the other.
create function pg_temp.book(p_tenant uuid, p_workspace_of uuid, p_address_of uuid) returns text language sql as $$
  select format('select public.booking_submit(%L, ''198.18.0.11'', %L)::text', pg_temp.code('s', p_tenant), jsonb_build_object('workspace_id', pg_temp.w(p_workspace_of, 'workspace'),
    'address_id', pg_temp.w(p_address_of, 'address'), 'requested_on', app.tenant_today(p_tenant) + 1, 'slot_starts_at', ((app.tenant_today(p_tenant) + 1)::text || 'T10:00:00+05:30'), 'notes', 'Door', 'name', 'Door Visitor', 'request_key', gen_random_uuid())) $$;
create temp table did as
select two.tenant, two.other, x.what, pg_temp.visit(two.tenant, x.q) as a
from two, lateral (values
  ('rating', format('select public.submit_rating(%L, 5::smallint, 5::smallint, null, ''Good'')::text', pg_temp.code('r', tenant))),
  ('location', format('select public.locate_capture(%L, ''198.18.0.11'', ''{"latitude": 9.95, "longitude": 76.27, "accuracy_m": 10}'')::text', pg_temp.code('l', tenant))),
  ('free times', format('select public.booking_slots(%L, %L, %L)::text', pg_temp.code('s', tenant), pg_temp.w(tenant, 'workspace'), app.tenant_today(tenant) + 1)),
  ('free times of the other company', format('select public.booking_slots(%L, %L, %L)::text', pg_temp.code('s', tenant), pg_temp.w(other, 'workspace'), app.tenant_today(tenant) + 1)),
  ('booking', pg_temp.book(tenant, tenant, tenant)),
  ('booking in the workspace of the other company', pg_temp.book(tenant, other, tenant)),
  ('booking for an address of the other company', pg_temp.book(tenant, tenant, other))) x(what, q);
select is((select string_agg(what || ' ' || left(tenant::text, 2) || ': ' || split_part(a, '|', 1), e'\n' order by tenant, what) from did where what not like '%other%'),
  (select string_agg(x.what || ' ' || t || ': did ' || replace(x.w, '@', t), e'\n' order by t, x.what) from unnest(array['d1', 'e2']) t, (values
    ('booking', '@:activity_log @:appointment_slots @:booking_requests @:customers @:job_number_counters @:job_stage_history @:job_value_changes @:jobs @:notifications'), ('free times', 'nothing'), ('location', '@:activity_log @:customer_addresses @:location_changes @:location_requests'), ('rating', '@:activity_log @:rating_links @:ratings')) x(what, w)),
  'a visitor changes records of the company of the link only');
select is((select string_agg(distinct what || ': ' || a, e'\n') from did where what like '%other%'), 'booking for an address of the other company: did nothing|{"state": "address_invalid"}' || e'\nbooking in the workspace of the other company: did nothing|{"state": "workspace_invalid"}'
  || e'\nfree times of the other company: did nothing|{"slots": [], "state": "open"}', 'and gets nowhere with the other company''s records');
select is((select string_agg(what || ': ' || pg_temp.others_in(tenant, a), e'\n') from did where what not like '%other%' and pg_temp.others_in(tenant, a) is not null), null, 'no answer names anything of the other company');

select * from finish();
rollback;
