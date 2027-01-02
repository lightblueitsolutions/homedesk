-- Merging two customers when the record that goes away has an address with a map point (DL-5422).
-- Every table that points at a customer is filled first, so a table whose own guard refuses the move is
-- found here and not by the person at the desk.
begin;
\ir _fixtures.psql
\set keep '''d1d00000-0000-4000-8000-000000000001'''
\set gone '''d1d00000-0000-4000-8000-000000000002'''

select plan(15);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    perform set_config('role', 'none', true);
    return sqlstate || ' ' || sqlerrm;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v, 'ok');
end;
$$;

select pg_temp.login_as(:a_owner);
-- One address with a map point, moved once, on the record that will go away; an order at it.
insert into public.customer_addresses (tenant_id, customer_id, address_text, city, state_code, pin_code, country_code)
values (:tenant_a, :gone, 'Map Point House', 'Kochi', 'KL', '682001', 'IN');
create temp table ad as select id from public.customer_addresses where tenant_id = :tenant_a and address_text = 'Map Point House';
update public.customer_addresses set map_link = 'https://maps.google.com/?q=9.931200,76.267300' where id = (select id from ad);
update public.customer_addresses set map_link = 'https://maps.google.com/?q=9.940000,76.270000' where id = (select id from ad);
create temp table jb as select j.id, j.branch_id from public.jobs j where j.tenant_id = :tenant_a and j.job_number = 'PD-900001';
update public.jobs set customer_id = :gone, address_id = (select id from ad), person_id = null where id = (select id from jb);
select ok((select count(*) from public.location_changes where customer_id = :gone and address_id = (select id from ad)) >= 2,
  'the address has a history of its map point');

-- One row in every other table that moves.
insert into public.customer_people (tenant_id, customer_id, name) values (:tenant_a, :gone, 'Family member');
insert into public.customer_notes (tenant_id, customer_id, body, created_by) values (:tenant_a, :gone, 'A note', :a_owner), (:tenant_a, :gone, 'A deleted note', :a_owner);
update public.customer_notes set deleted_at = now(), deleted_by = :a_owner, delete_reason = 'Typed twice' where customer_id = :gone and body = 'A deleted note';
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by)
select :tenant_a, :gone, f.id, :a_owner from public.flag_types f where f.tenant_id = :tenant_a
  and not exists (select 1 from public.customer_flags x where x.customer_id = :gone and x.flag_type_id = f.id and x.removed_at is null) limit 1;
insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes, purpose, created_by)
select :tenant_a, :gone, :tenant_a || '/customers/' || :gone || '/' || gen_random_uuid() || '.jpg', 'x.jpg', 'image/jpeg', 100, 'customer_photo', :a_owner;
insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
select :tenant_a, a.id, :gone, a.storage_path, :a_owner from public.attachments a where a.customer_id = :gone limit 1;
insert into public.location_requests (tenant_id, branch_id, customer_id, address_id, job_id, token_hash, channel, attached_at, expires_at, created_by)
select :tenant_a, jb.branch_id, :gone, ad.id, jb.id, extensions.digest('merge test', 'sha256'), 'whatsapp', now(), now() + interval '1 day', :a_owner from jb, ad;
select is((select string_agg(distinct k, ' ') from jsonb_each_text(app.customer_reference_counts(:tenant_a, :gone)) x(k, n) where n = '0'), null,
  'every table that moves has a row on the record that goes away');

create temp table history as select to_jsonb(c) as j from public.location_changes c where c.customer_id = :gone;
create temp table moving as select app.customer_reference_counts(:tenant_a, :keep) as keep_n, app.customer_reference_counts(:tenant_a, :gone) as gone_n;

select ok((pg_temp.try_as(:a_manager, format('select coalesce(public.merge_customers_preview(%L, %L) -> %L ->> %L, ''0'')', :keep, :gone, 'stays_linked', 'location_changes')))::int >= 2,
  'the preview says that the location history stays with the old record');
select matches(pg_temp.try_as(:a_manager, format('select public.merge_customers(%L, %L, %L)', :keep, :gone, 'Same person')), '^\{',
  'a branch manager merges a customer whose address has a map point');
select is((select status || ' ' || merged_into_customer_id::text from public.customers where id = :gone), 'merged ' || :keep,
  'the other record is merged into the kept one');
select ok((select bool_and((keep_n ->> k)::int + (gone_n ->> k)::int = (app.customer_reference_counts(:tenant_a, :keep) ->> k)::int)
           from moving, jsonb_object_keys(keep_n) k), 'everything that moves is with the kept customer');
select is((select customer_id from public.customer_addresses where id = (select id from ad)), :keep::uuid, 'the address too');
select is((select count(*) from history h join public.location_changes c on to_jsonb(c) = h.j), (select count(*) from history),
  'no line of the location history was changed');

-- The history is found through the address, so it still shows on the order.
select ok((pg_temp.try_as(:a_owner, format('select jsonb_array_length(public.locate_job(%L) -> %L)', (select id from jb), 'history')))::int >= 2,
  'the order at the address still shows where the point came from');

-- The guard is as strict as before.
select matches(pg_temp.try_as(:a_owner, format('update public.location_changes set customer_id = %L where customer_id = %L', :keep, :gone)), '^42501',
  'a person cannot move a line of the history');
create function pg_temp.err(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok'; exception when others then return sqlstate; end; $$;
select is(pg_temp.err(format('update public.location_changes set customer_id = %L where customer_id = %L', :keep, :gone)), '42501',
  'nor can the database itself');

-- A new point after the merge is written with the kept customer, and both are erased together.
update public.customer_addresses set map_link = 'https://maps.google.com/?q=9.950000,76.280000' where id = (select id from ad);
select is((select count(*) from public.location_changes where address_id = (select id from ad) and customer_id = :keep), 1::bigint,
  'a later move of the point belongs to the kept customer');
select pg_temp.end_open_work(:keep);
select matches(pg_temp.try_as(:a_owner, format('select public.anonymise_customer(%L, %L, %L)', :keep, 'Asked to be forgotten', 'REMOVE')), '^\{',
  'the kept customer can be removed');
select is((select count(*) from public.location_changes where address_id = (select id from ad)
             and (latitude is not null or longitude is not null or previous_latitude is not null or accuracy_m is not null or erased_at is null)), 0::bigint,
  'no map point is left in the history, not even on the lines of the merged record');
select is((select count(*) from public.location_requests where job_id = (select id from jb) and revoked_at is null), 0::bigint,
  'and the location link no longer works');

select * from finish();
rollback;
