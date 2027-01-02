-- Customers: fixes from the independent review of PR 8 (B1, S1 to S6, S8, N1 to N3) and its
-- re-review (R1 to R3, R6). Each test failed before its fix.
begin;
\ir _fixtures.psql

\set c1 '''d1d00000-0000-4000-8000-000000000001'''
\set c2 '''d1d00000-0000-4000-8000-000000000002'''
\set c3 '''d1d00000-0000-4000-8000-000000000003'''
\set cb '''e2d00000-0000-4000-8000-000000000001'''
\set cb2 '''e2d00000-0000-4000-8000-000000000009'''
\set vip '''d1f10000-0000-4000-8000-000000000001'''
\set late '''d1f10000-0000-4000-8000-000000000003'''
\set folder1 '''d1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000001/'''
\set folder2 '''d1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/'''
\set folder3 '''d1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000003/'''

select plan(71);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    perform set_config('role', 'none', true);
    return sqlstate;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

-- The error text a user would see, or 'ok'.
create function pg_temp.error_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    perform set_config('role', 'none', true);
    return sqlerrm;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
exception when others then
  perform set_config('role', 'none', true);
  raise;
end;
$$;

-- ---------------------------------------------------------------------------
-- S1: the separation rule answers first; nothing about another tenant's customer leaks
-- ---------------------------------------------------------------------------

insert into public.customers (id, tenant_id, mobile, name) values (:cb2, :tenant_b, '9811100099', 'B duplicate');
update public.customers set status = 'merged', merged_into_customer_id = :cb, merged_at = now() where id = :cb2;

select alike(pg_temp.error_as(:a_reception, $$insert into public.customer_notes (tenant_id, customer_id, body)
  values ('e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000009', 'probe')$$),
  'new row violates row-level security%',
  'a note for another tenant''s merged customer gets the plain separation refusal (S1)');
select alike(pg_temp.error_as(:a_reception, $$insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
  values ('e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000009', 'e2f10000-0000-4000-8000-000000000001')$$),
  'new row violates row-level security%', 'the same for a flag (S1)');
select alike(pg_temp.error_as(:a_reception, $$insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
  values ('e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000009',
          'e2000000-0000-4000-8000-000000000000/customers/e2d00000-0000-4000-8000-000000000009/0c000000-0000-4000-8000-000000000001.jpg',
          'x.jpg', 'image/jpeg', 10)$$),
  'new row violates row-level security%', 'the same for a file record (S1)');
select alike(pg_temp.error_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name)
  values ('e2000000-0000-4000-8000-000000000000', '9811100099', 'probe')$$),
  'new row violates row-level security%',
  'a customer for another tenant with a mobile that tenant has gets the plain separation refusal (S1)');
select is(pg_temp.value_as(:a_reception, $$select coalesce(app.customer_status('e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000009'), 'none')$$),
  'none', 'the trusted status lookup answers a signed-in user only about their own tenant (S1)');
select is(pg_temp.value_as(:a_reception, $$select app.mobile_in_use('e2000000-0000-4000-8000-000000000000', '9811100099', null)::text$$),
  'false', 'the trusted mobile lookup answers a signed-in user only about their own tenant (S1)');

-- ---------------------------------------------------------------------------
-- S3: phone format follows the company's country, for every way in; N3: no number in the error
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$select public.create_customer('123456', 'Short')$$), '22023',
  'a 6-digit mobile is refused for an Indian company (S3)');
select is(pg_temp.try_as(:a_reception, $$select public.create_customer('98470 1234', 'Nine digits')$$), '22023',
  'a 9-digit mobile is refused (S3)');
select is(pg_temp.try_as(:a_reception, $$select public.create_customer('5847012345', 'Starts with 5')$$), '22023',
  'an Indian mobile must start with 6 to 9 (S3)');
select is(pg_temp.try_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name)
  values ('d1000000-0000-4000-8000-000000000000', '984701234512345', 'Fifteen')$$), '22023',
  'a direct insert of a 15-digit number is refused (S3)');
select is(pg_temp.try_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name, alternate_phone)
  values ('d1000000-0000-4000-8000-000000000000', '9847012345', 'Alt bad', '12345')$$), '22023',
  'the other phone follows the same rule (S3)');
select is(pg_temp.try_as(:a_reception, $$select public.create_customer('+91 98470 12399', 'Good number')$$), 'ok',
  'a valid number written with +91 and spaces is accepted');
update public.tenant_settings set phone_country_code = '+971' where tenant_id = :tenant_b;
select is(pg_temp.try_as(:b_owner, $$select public.create_customer('501234567', 'Dubai number')$$), 'ok',
  'the rule follows the company''s country code: 9 digits are fine for +971 (S3)');
select is(pg_temp.try_as(:b_owner, $$select public.create_customer('12345', 'Too short anywhere')$$), '22023',
  'fewer than 6 digits is refused in any country (S3)');
update public.tenant_settings set phone_country_code = '+91' where tenant_id = :tenant_b;
select is(pg_temp.error_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name)
  values ('d1000000-0000-4000-8000-000000000000', '9811100003', 'Dup')$$),
  'This mobile number already belongs to another customer.',
  'a duplicate mobile gets a plain message without the number (N3)');
select is(pg_temp.value_as(:a_manager, $$select public.import_customers('[{"line": 2, "mobile": "98470 1234", "name": "Bad"}]'::jsonb, true) #>> '{errors,0,line}'$$), '2',
  'the import uses the same phone rule');

-- ---------------------------------------------------------------------------
-- S4: map links only from Google Maps hosts; coordinates never taken from the caller
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link, latitude, longitude)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'Evil', '682016', 'https://evil.example/x', 1.5, 2.5)$$),
  '22023', 'a link on another host is refused (S4)');
select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link, latitude, longitude)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'Short link', '682016', 'https://maps.app.goo.gl/AbCdEf123', 1.5, 2.5)$$),
  'ok', 'a short Google link is accepted');
select is((select latitude::text || ',' || longitude::text || '/' || location_source from public.customer_addresses
           where address_text = 'Short link'), '9.976400,76.289300/pincode_centre',
  'coordinates sent by the caller are ignored; the pin code centre is used (S4)');
select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link, latitude, longitude)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'Long link', '682016',
          'https://www.google.com/maps/place/x/@9.981700,76.285200,17z', 1.5, 2.5)$$), 'ok', 'a full Google Maps link is accepted');
select is((select latitude::text || ',' || longitude::text || '/' || location_source from public.customer_addresses
           where address_text = 'Long link'), '9.981700,76.285200/map_link', 'its coordinates come from the link itself (S4)');
select is(pg_temp.try_as(:a_manager, $$update public.customer_addresses set latitude = 1.5, longitude = 2.5 where address_text = 'Long link'$$),
  'ok', 'an update that sends coordinates only is accepted');
select is((select latitude::text from public.customer_addresses where address_text = 'Long link'), '9.981700',
  'but the coordinates are worked out again, not taken (S4)');

-- ---------------------------------------------------------------------------
-- N1, N2: switched-off flags; a delete reason only with a delete
-- ---------------------------------------------------------------------------

update public.flag_types set is_active = false where id = :late;
select is(pg_temp.try_as(:a_reception, $$insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'd1f10000-0000-4000-8000-000000000003')$$),
  '22023', 'a switched-off flag cannot be added (N1)');
select is(pg_temp.try_as(:a_manager, $$update public.customer_notes set delete_reason = 'Just because'
  where customer_id = 'd1d00000-0000-4000-8000-000000000001'$$), '42501',
  'a delete reason cannot be written without deleting (N2)');

-- ---------------------------------------------------------------------------
-- S2: merge leaves append-only (money) rows on the record they were written for
-- ---------------------------------------------------------------------------

create table public.zz_payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  customer_id uuid not null,
  amount numeric not null,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id)
);
-- Its rights are set here, not taken from the default table grants (the hosted project has
-- automatic grants off), so the test means the same everywhere (R6).
revoke all on public.zz_payments from public, anon, authenticated, service_role;
grant select on public.zz_payments to authenticated;
create trigger zz_payments_append_only before update or delete on public.zz_payments
  for each row execute function app.tg_refuse_change();
insert into public.zz_payments (tenant_id, customer_id, amount) values (:tenant_a, :c3, 500);

select is(pg_temp.value_as(:a_manager, $$select public.merge_customers_preview('d1d00000-0000-4000-8000-000000000002', 'd1d00000-0000-4000-8000-000000000003') #>> '{stays_linked,zz_payments}'$$),
  '1', 'the merge preview says which money rows stay on the old record (S2)');
select is(pg_temp.try_as(:a_manager, $$select public.merge_customers('d1d00000-0000-4000-8000-000000000002', 'd1d00000-0000-4000-8000-000000000003', 'Same person')$$),
  'ok', 'a customer with an append-only payment can still be merged (S2)');
select is((select customer_id::text from public.zz_payments), 'd1d00000-0000-4000-8000-000000000003',
  'the payment row is untouched: it still names the record it was written for (S2)');
select ok(:c3::uuid = any (app.customer_family_ids(:tenant_a, :c2)) and :c2::uuid = any (app.customer_family_ids(:tenant_a, :c2)),
  'the kept customer''s family includes the merged record, so totals follow the link (S2)');
select is(pg_temp.value_as(:a_manager, $$select (select sum(amount) from public.zz_payments p
  where p.customer_id = any (app.customer_family_ids('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002')))::text$$),
  '500', 'a total for the kept customer counts the payment through the merged-into link (S2)');
drop table public.zz_payments;

-- ---------------------------------------------------------------------------
-- B1, S6: files. Records first (random names only), uploads only for active customers, removal
-- queued in the same change as the erase, and confirmed only once storage no longer has the file.
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002',
          'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/1111-Anita-Varghese-prescription.jpg',
          'Anita Varghese prescription.jpg', 'image/jpeg', 10)$$),
  '42501', 'a stored path cannot carry the original file name (B1)');
select is(pg_temp.try_as(:a_reception, $$insert into storage.objects (bucket_id, name)
  values ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000001.jpg')$$),
  '42501', 'a file cannot be uploaded without its record (S6)');
select is(pg_temp.try_as(:a_reception, $$insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002',
          'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000001.jpg',
          'Anita Varghese prescription.jpg', 'image/jpeg', 10)$$), 'ok', 'the record comes first, under a random name');
select is(pg_temp.try_as(:a_manager, $$insert into storage.objects (bucket_id, name)
  values ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000001.jpg')$$),
  '42501', 'only the person who added the record uploads its file (S6)');
select is(pg_temp.try_as(:a_reception, $$insert into storage.objects (bucket_id, name)
  values ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000001.jpg')$$),
  'ok', 'then its file is uploaded');
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from storage.objects where bucket_id = 'attachments'$$), '0',
  'field staff without the customer cannot read customer files (S8)');

-- A second file on the record merged into c2 earlier (c3), already soft-deleted to the recycle bin.
insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes, deleted_at, delete_reason)
values (:tenant_a, :c3, :folder3 || '0e000000-0000-4000-8000-000000000001.pdf', 'Rasheed report.pdf', 'application/pdf', 10, now(), 'Wrong file');
insert into storage.objects (bucket_id, name) values ('attachments', :folder3 || '0e000000-0000-4000-8000-000000000001.pdf');
-- A file of another customer, which must not be touched.
insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
values (:tenant_a, :c1, :folder1 || '0f000000-0000-4000-8000-000000000001.jpg', 'other.jpg', 'image/jpeg', 10);
insert into storage.objects (bucket_id, name) values ('attachments', :folder1 || '0f000000-0000-4000-8000-000000000001.jpg');

select is(pg_temp.value_as(:a_owner, $$select (public.anonymise_customer('d1d00000-0000-4000-8000-000000000002', 'Asked to be forgotten', 'REMOVE') -> 'storage_paths')::text$$) is not null,
  true, 'the Owner removes c2''s personal details');
select is((select count(*) from public.file_removals where customer_id in (:c2, :c3) and status = 'pending'), 2::bigint,
  'both files (the record''s own and the merged record''s recycled one) are queued in the same change (B1)');
select is((select count(*) from public.attachments where customer_id in (:c2, :c3)
           and (file_name is not null or storage_path !~ '/[0-9a-f-]{36}\.[a-z]{3,4}$')), 0::bigint,
  'no erased file record keeps a name, in its name or its path (B1)');
select is(pg_temp.try_as(:a_reception, $$insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002',
          'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000002.jpg',
          'new.jpg', 'image/jpeg', 10)$$), '42501', 'no new file record for a removed customer');
select is(pg_temp.try_as(:a_owner, $$insert into storage.objects (bucket_id, name)
  values ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/0d000000-0000-4000-8000-000000000009.jpg')$$),
  '42501', 'no upload into a removed customer''s folder (S6)');

select is(pg_temp.value_as(:b_owner, $$select count(*)::text from public.file_removals$$), '1',
  'another tenant''s Owner sees only their own queued removals');
select is(pg_temp.try_as(:a_reception, $$select public.open_file_removals()$$), '42501',
  'a receptionist cannot see the removal queue');
select is(pg_temp.value_as(:a_owner, $$select count(*)::text from public.open_file_removals('d1d00000-0000-4000-8000-000000000002')$$), '2',
  'the Owner sees what is still waiting for this customer');

-- The server tries; the file is still there (a silent storage failure): it is not marked removed.
select is(pg_temp.value_as(:a_owner, $$select public.confirm_file_removal(id, 'Network error') from public.file_removals
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), 'pending',
  'a removal is not confirmed while storage still holds the file (B1)');
select is((select attempts::text || '/' || last_error from public.file_removals where customer_id = :c2), '1/Network error',
  'the attempt and its error are kept, visible (B1)');
update public.file_removals set attempts = 4 where customer_id = :c2;
select is(pg_temp.value_as(:a_owner, $$select public.confirm_file_removal(id) from public.file_removals
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), 'failed', 'after 5 tries it shows as failed (B1)');

-- Storage deletes (the API runs them with this setting): only queued files, only with the right.
select set_config('storage.allow_delete_query', 'true', true);
select is(pg_temp.value_as(:a_reception, $$with d as (delete from storage.objects where bucket_id = 'attachments' returning 1)
  select count(*)::text from d$$), '0', 'a receptionist cannot delete any file (S8)');
select is(pg_temp.value_as(:a_owner, $$with d as (delete from storage.objects
  where name = 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000001/0f000000-0000-4000-8000-000000000001.jpg'
  returning 1) select count(*)::text from d$$), '0', 'the Owner cannot delete a file that is not queued for removal (S8)');
select is(pg_temp.value_as(:a_owner, $$with d as (delete from storage.objects
  where name like 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-00000000000_/%' returning 1)
  select count(*)::text from d$$), '2', 'the Owner deletes exactly the two queued files (S8)');
select is(pg_temp.value_as(:a_owner, $$select string_agg(public.confirm_file_removal(id), ',') from public.file_removals
  where customer_id in ('d1d00000-0000-4000-8000-000000000002', 'd1d00000-0000-4000-8000-000000000003')$$), 'removed,removed',
  'once storage no longer has them, both are confirmed removed (B1)');
select is((select count(*) from storage.objects where name like :folder2 || '%' or name like :folder3 || '%'), 0::bigint,
  'no file remains in the folders of the removed customer or of the record merged into it (B1)');
select is((select count(*) from storage.objects where name = :folder1 || '0f000000-0000-4000-8000-000000000001.jpg'), 1::bigint,
  'another customer''s file is untouched');
select is((select count(*) from public.file_removals where customer_id in (:c2, :c3) and status <> 'removed'), 0::bigint,
  'nothing is left waiting');
select is(pg_temp.try_as(:a_owner, $$update public.file_removals set status = 'removed', removed_at = now()$$), '42501',
  'nobody marks a removal done by hand');

-- R2: an upload link handed out before the removal can still deliver a file afterwards. The
-- sweep puts that file back on the list, and only the right people can run it.
select storage_path as late_path from public.file_removals where customer_id = :c2 limit 1 \gset
insert into storage.objects (bucket_id, name) values ('attachments', :'late_path');
select is(pg_temp.try_as(:a_reception, $$select public.reopen_late_file_removals()$$), '42501',
  'a receptionist cannot run the late-file sweep (R2)');
select is(pg_temp.value_as(:b_owner, $$select public.reopen_late_file_removals()::text$$), '0',
  'another tenant''s Owner does not touch this tenant''s files (R2)');
select is(pg_temp.value_as(:a_owner, $$select public.reopen_late_file_removals('d1d00000-0000-4000-8000-000000000002')::text$$), '1',
  'a file that arrived after its removal is put back on the list (R2)');
select is(pg_temp.value_as(:a_owner, $$select count(*)::text from public.open_file_removals('d1d00000-0000-4000-8000-000000000002')$$), '1',
  'and it waits to be deleted again (R2)');
delete from storage.objects where bucket_id = 'attachments' and name = :'late_path';
select is(pg_temp.value_as(:a_owner, $$select string_agg(public.confirm_file_removal(id), ',') from public.file_removals
  where customer_id = 'd1d00000-0000-4000-8000-000000000002' and status <> 'removed'$$), 'removed',
  'once deleted again it is confirmed removed (R2)');

-- R3: only listed Google Maps hosts
select ok(not app.is_map_link('https://www.google.xyz/maps/place/x/@9.98,76.28,17z')
          and not app.is_map_link('https://maps.google.ru/?q=9.98,76.28')
          and not app.is_map_link('https://google.co.evil/maps?q=9.98,76.28'),
  'a Google-looking host that is not on the list is refused (R3)');
select ok(app.is_map_link('https://www.google.ae/maps/place/x/@25.2,55.27,17z')
          and app.is_map_link('https://www.google.co.in/maps/@9.98,76.28,17z')
          and app.is_map_link('https://maps.google.com/?q=9.98,76.28')
          and app.is_map_link('https://maps.app.goo.gl/abc'),
  'listed Google Maps hosts are accepted (R3)');

-- ---------------------------------------------------------------------------
-- R1: "this is the server" is decided by the database role, never by the token's role claim
-- ---------------------------------------------------------------------------

-- A signed-in session whose token has no role claim is still a signed-in user.
create function pg_temp.value_no_claim(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('request.jwt.claims',
    (current_setting('request.jwt.claims')::jsonb - 'role')::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

select is(pg_temp.value_no_claim(:a_reception, $$select count(*)::text from public.open_file_removals()$$), '42501',
  'a receptionist without a role claim is not treated as the server (R1)');
select is(pg_temp.value_no_claim(:a_owner, $$select count(*)::text from public.open_file_removals()$$), '1',
  'an Owner without a role claim sees only their own tenant''s queue (1 of 2), not every tenant''s (R1)');
select is(pg_temp.value_no_claim(:a_owner, $$select app.mobile_in_use('e2000000-0000-4000-8000-000000000000', '9811100001', null)::text$$),
  'false', 'mobile_in_use answers nothing about another tenant without a role claim (R1)');
select is(pg_temp.value_no_claim(:a_owner, $$select coalesce(app.customer_status('e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000001'), 'none')$$),
  'none', 'customer_status answers nothing about another tenant without a role claim (R1)');
select is((select count(*)::text from public.open_file_removals()), '2',
  'the database itself (not a signed-in role) still sees every tenant''s queue');

-- ---------------------------------------------------------------------------
-- S5: the pin code never reaches the activity log, so nothing survives anonymise there
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001', 'Pin test', '682031')$$), 'ok',
  'an address with pin code 682031 is added');
select pg_temp.end_open_work('d1d00000-0000-4000-8000-000000000001');
select is(pg_temp.try_as(:a_owner, $$select public.anonymise_customer('d1d00000-0000-4000-8000-000000000001', 'Asked to be forgotten', 'REMOVE')$$),
  'ok', 'and the customer is removed');
-- Record ids and parts of a second are random: one can hold these six digits by chance, so they are taken out first.
create function pg_temp.has_pin(p jsonb) returns boolean language sql as $$
  select regexp_replace(p::text, '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|(?<=:[0-9]{2})\.[0-9]+', '', 'g') like '%682031%'
$$;
select ok(pg_temp.has_pin('{"a": "Pin test 682031"}') and pg_temp.has_pin('{"pin_code": 682031}')
          and not pg_temp.has_pin('{"id": "68203100-0000-4000-8000-000000000001", "at": "2026-12-26T22:14:05.682031+00:00"}'),
  'the check below sees a pin code, and not a random id or a time');
select is((select count(*) from public.activity_log where pg_temp.has_pin(old_values) or pg_temp.has_pin(new_values)),
  0::bigint, 'the pin code appears nowhere in the activity log (S5)');

select * from finish();
rollback;
