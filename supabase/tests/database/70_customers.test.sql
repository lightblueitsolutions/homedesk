-- Customers module (Phase 1 section 6): rules, permissions, merge, change of mobile, anonymise,
-- CSV import, search and file separation. The two-tenant read/insert/update/delete checks for the
-- customer tables run in 10_separation.test.sql (they cover every tenant table automatically).
begin;
\ir _fixtures.psql

\set c1 '''d1d00000-0000-4000-8000-000000000001'''
\set c2 '''d1d00000-0000-4000-8000-000000000002'''
\set c3 '''d1d00000-0000-4000-8000-000000000003'''
\set cb '''e2d00000-0000-4000-8000-000000000001'''
\set vip '''d1f10000-0000-4000-8000-000000000001'''
\set difficult '''d1f10000-0000-4000-8000-000000000002'''
\set late '''d1f10000-0000-4000-8000-000000000003'''

select plan(92);

-- Runs a statement as a user and returns the error code, or 'ok'.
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

-- Runs a query as a user and returns its single value as text.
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
-- One customer per mobile per tenant (acceptance 6.5 line 1); numbers are normalised.
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name)
  values ('d1000000-0000-4000-8000-000000000000', '9811100001', 'Duplicate')$$), '23505',
  'a second customer with the same mobile is refused in the same tenant');
select is(pg_temp.try_as(:a_reception, $$insert into public.customers (tenant_id, mobile, name)
  values ('d1000000-0000-4000-8000-000000000000', '+91 98111 00001', 'Duplicate')$$), '23505',
  'the same mobile written with +91 and spaces is still the same mobile');
select is((select count(*) from public.customers where mobile = '+919811100001'), 2::bigint,
  'the same mobile exists once in each of the two tenants');
select is(pg_temp.value_as(:a_reception, $$select customer_id::text || '/' || is_existing::text
  from public.create_customer('098111 00002', 'Someone Else')$$),
  'd1d00000-0000-4000-8000-000000000002/true',
  'create_customer with an existing mobile opens the existing customer instead');
select is(pg_temp.value_as(:a_reception, $$select is_existing::text from public.create_customer(
  '+91 90000 11111', 'New Person', 'phone', 'd1b00000-0000-4000-8000-000000000001', null, 'not_given', null,
  '{"address_text": "3 New Road", "pin_code": "682016"}')$$), 'false', 'create_customer adds a new customer');
select is((select mobile from public.customers where name = 'New Person'), '+919000011111',
  'the mobile is stored as a +country number (standard 12.4)');
select is((select count(*) from public.customer_addresses a join public.customers c on c.id = a.customer_id
           where c.name = 'New Person' and a.is_default), 1::bigint, 'the first address becomes the default');

-- ---------------------------------------------------------------------------
-- Who can do what (section 4.6)
-- ---------------------------------------------------------------------------

select is(pg_temp.value_as(:a_verifier, 'select count(*)::text from public.customers'), '4',
  'a verifier sees the customers of the tenant');
select is(pg_temp.try_as(:a_verifier, $$insert into public.customers (tenant_id, mobile, name)
  values ('d1000000-0000-4000-8000-000000000000', '9811199999', 'Not allowed')$$), '42501',
  'a verifier cannot add customers');
select is(pg_temp.value_as(:a_field1, 'select count(*)::text from public.customers'), '0',
  'field staff see only their own jobs'' customers (none yet)');
select is(pg_temp.value_as(:a_field1, 'select count(*)::text from public.customer_addresses'), '0',
  'field staff see no addresses of other customers');
select is(pg_temp.try_as(:a_cashier, $$update public.customers set name = 'Anita V.' where id = 'd1d00000-0000-4000-8000-000000000001'$$),
  'ok', 'a cashier can edit a customer name');
select is(pg_temp.try_as(:a_cashier, $$update public.customers set mobile = '+919811100099' where id = 'd1d00000-0000-4000-8000-000000000001'$$),
  '42501', 'nobody changes a mobile with a plain edit');
select is(pg_temp.try_as(:a_owner, $$update public.customers set status = 'merged' where id = 'd1d00000-0000-4000-8000-000000000001'$$),
  '42501', 'even the Owner cannot set a status by hand');
select is(pg_temp.try_as(:a_owner, $$delete from public.customers where id = 'd1d00000-0000-4000-8000-000000000003'$$),
  '42501', 'customers can never be deleted');
select is(pg_temp.try_as(:a_owner, $$delete from public.customer_notes$$), '42501', 'notes can never be hard-deleted');
select is(pg_temp.try_as(:a_owner, $$delete from public.customer_flags$$), '42501', 'flags can never be hard-deleted');
select is(pg_temp.try_as(:a_owner, $$delete from public.customer_addresses$$), '42501', 'addresses can never be hard-deleted');
select is(pg_temp.try_as(:a_owner, $$delete from public.attachments$$), '42501', 'file records can never be hard-deleted');
select is(pg_temp.try_as(:a_reception, $$insert into public.flag_types (tenant_id, name)
  values ('d1000000-0000-4000-8000-000000000000', 'Receptionist flag')$$), '42501',
  'only Manage settings maintains the flag list');

-- ---------------------------------------------------------------------------
-- Flags: a receptionist adds but cannot remove (acceptance 6.5 line 3)
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002', 'd1f10000-0000-4000-8000-000000000002')$$),
  'ok', 'a receptionist can add a flag');
select is(pg_temp.try_as(:a_reception, $$update public.customer_flags set remove_reason = 'No longer true'
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), '42501', 'a receptionist cannot remove a flag');
select is(pg_temp.try_as(:a_reception, $$insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002', 'd1f10000-0000-4000-8000-000000000002')$$),
  '23505', 'the same flag cannot be on a customer twice');
select is(pg_temp.try_as(:a_manager, $$update public.customer_flags set remove_reason = null, removed_at = now()
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), '23514', 'removing a flag needs a reason');
select is(pg_temp.try_as(:a_manager, $$update public.customer_flags set remove_reason = 'No longer true'
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), 'ok', 'a branch manager can remove a flag');
select ok((select removed_at is not null and removed_by = :a_manager from public.customer_flags
           where customer_id = :c2 and flag_type_id = :difficult),
  'a removed flag keeps who removed it and when');
select is(pg_temp.try_as(:a_manager, $$update public.customer_flags set remove_reason = 'Again'
  where customer_id = 'd1d00000-0000-4000-8000-000000000002'$$), '42501', 'a removed flag cannot change again');

-- ---------------------------------------------------------------------------
-- Notes: author edits within 24 hours; others cannot; deletes go to the recycle bin
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customer_notes (tenant_id, customer_id, body)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002', 'Ring the bell twice')$$),
  'ok', 'staff who can see a customer can add a note');
select is(pg_temp.try_as(:a_reception, $$update public.customer_notes set body = 'Ring the bell three times'
  where body = 'Ring the bell twice'$$), 'ok', 'the author can edit their note');
select is(pg_temp.try_as(:a_cashier, $$update public.customer_notes set body = 'Changed by someone else'
  where body = 'Ring the bell three times'$$), '42501', 'someone else cannot edit the note');
alter table public.customer_notes disable trigger customer_notes_row_defaults;
update public.customer_notes set created_at = now() - interval '25 hours' where body = 'Ring the bell three times';
alter table public.customer_notes enable trigger customer_notes_row_defaults;
select is(pg_temp.try_as(:a_reception, $$update public.customer_notes set body = 'Too late'
  where body = 'Ring the bell three times'$$), '42501', 'the author cannot edit a note after 24 hours');
select is(pg_temp.try_as(:a_owner, $$update public.customer_notes set deleted_at = now(), delete_reason = 'Wrong customer'
  where body = 'Ring the bell three times'$$), 'ok', 'the Owner can delete a note (to the recycle bin)');
select ok((select deleted_by = :a_owner and deleted_at is not null from public.customer_notes
           where body = 'Ring the bell three times'), 'a deleted note keeps who deleted it');

-- ---------------------------------------------------------------------------
-- Addresses: location from the map link, else the pin code centre (acceptance 6.5 line 2)
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'WhatsApp place', '682002',
          'https://maps.google.com/maps?q=9.955123%2C76.259876&z=17&hl=en')$$), 'ok', 'an address with a WhatsApp location link is saved');
select is((select latitude::text || ',' || longitude::text || ',' || location_source from public.customer_addresses
           where address_text = 'WhatsApp place'), '9.955123,76.259876,map_link',
  'a WhatsApp location link fills latitude and longitude');
select is(pg_temp.try_as(:a_reception, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'Google place', '682002',
          'https://www.google.com/maps/place/Some+Place/@9.9612345,76.2712345,17z/data=!3d9.9612399!4d76.2712399')$$),
  'ok', 'an address with a Google Maps link is saved');
select is((select latitude::text || ',' || longitude::text || ',' || location_source from public.customer_addresses
           where address_text = 'Google place'), '9.961240,76.271240,map_link',
  'a Google Maps link fills latitude and longitude (the pin itself, not the map centre)');
select is((select latitude::text || ',' || longitude::text || ',' || location_source from public.customer_addresses
           where id = 'd1d10000-0000-4000-8000-000000000002'), '10.028100,76.308600,pincode_centre',
  'a pin code alone uses the pin code centre');
select is(pg_temp.try_as(:a_reception, $$update public.customer_addresses set is_default = true where address_text = 'Google place'$$),
  'ok', 'another address can be made the default');
select is((select string_agg(address_text, ',') from public.customer_addresses where customer_id = :c3 and is_default),
  'Google place', 'making one address default clears the others');
select is(pg_temp.try_as(:a_reception, $$update public.customer_addresses set deleted_at = now()
  where address_text = 'WhatsApp place'$$), '23514', 'deleting an address needs a reason');
select is(pg_temp.try_as(:a_field1, $$insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003', 'Field staff', '682002')$$),
  '42501', 'field staff cannot add addresses');

-- ---------------------------------------------------------------------------
-- Search (directory and global search) and lookup by mobile
-- ---------------------------------------------------------------------------

select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from public.find_customers('98111000')$$),
  'Anita V.,Rahul Menon,Fathima Rasheed', 'search by mobile prefix');
select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from public.find_customers('menon')$$),
  'Rahul Menon', 'search by part of the name, any case');
select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from public.find_customers('682020')$$),
  'Anita V.', 'search by pin code');
select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from public.find_customers('%')$$),
  null, 'a wildcard character is searched as plain text');
select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from public.find_customers(null, null, 'd1f10000-0000-4000-8000-000000000001')$$),
  'Anita V.', 'filter by flag');
select is(pg_temp.value_as(:b_owner, $$select count(*)::text from public.find_customers('98111000')$$), '1',
  'search never returns another tenant''s customers');
select is(pg_temp.value_as(:a_reception, $$select (public.customer_by_mobile('9811100001') -> 'flags' -> 0 ->> 'name')$$),
  'VIP', 'lookup by mobile returns the customer card with flags');
select is(pg_temp.value_as(:a_field1, $$select public.customer_by_mobile('9811100001')::text$$), null,
  'lookup by mobile shows nothing to someone who cannot see the customer');

-- ---------------------------------------------------------------------------
-- Change mobile: Branch Manager and Owner, reason, logged; an existing number offers Merge
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_reception, $$select public.change_customer_mobile('d1d00000-0000-4000-8000-000000000003', '9811100033', 'New number')$$),
  '42501', 'a receptionist cannot change a mobile');
select is(pg_temp.try_as(:a_manager, $$select public.change_customer_mobile('d1d00000-0000-4000-8000-000000000003', '9811100033', '')$$),
  '23514', 'changing a mobile needs a reason');
select is(pg_temp.try_as(:a_manager, $$select public.change_customer_mobile('d1d00000-0000-4000-8000-000000000003', '9811100002', 'Typo')$$),
  '23505', 'a mobile that belongs to another customer is refused (the screen offers Merge)');
select is(pg_temp.try_as(:a_manager, $$select public.change_customer_mobile('d1d00000-0000-4000-8000-000000000003', '9811100033', 'Customer has a new number')$$),
  'ok', 'a branch manager changes a mobile with a reason');
select is((select new_values ->> 'mobile' from public.activity_log where action = 'customers.customer.mobile_changed'),
  '******0033', 'the change is logged with the number masked');
select is(pg_temp.try_as(:b_owner, $$select public.change_customer_mobile('d1d00000-0000-4000-8000-000000000003', '9811100044', 'Other tenant')$$),
  'P0002', 'another tenant''s Owner cannot change the mobile');
select ok(not exists (select 1 from public.activity_log
                      where record_type = 'customers' and (new_values::text like '%98111%' or old_values::text like '%98111%'
                                                           or new_values::text like '%Rasheed%')),
  'the activity log never holds a customer''s name or full number');

-- ---------------------------------------------------------------------------
-- Merge: everything moves; the other record becomes "Merged into" and read-only (acceptance line 4)
-- ---------------------------------------------------------------------------

-- Give the duplicate (c2) things to move: a flag the kept record already has, a new flag, a photo.
insert into public.customer_flags (tenant_id, customer_id, flag_type_id) values (:tenant_a, :c2, :vip), (:tenant_a, :c2, :late);
insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
values (:tenant_a, :c2, 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000002/x.jpg', 'x.jpg', 'image/jpeg', 10);

create temp table before_merge as
  select (app.customer_reference_counts(:tenant_a, :c1)) as keep_counts,
         (app.customer_reference_counts(:tenant_a, :c2)) as merge_counts;

select is(pg_temp.try_as(:a_reception, $$select public.merge_customers('d1d00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'Same person')$$),
  '42501', 'a receptionist cannot merge');
select is(pg_temp.value_as(:a_manager, $$select (public.merge_customers_preview('d1d00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002') -> 'moves' ->> 'customer_addresses')$$),
  '1', 'the merge preview says what moves');
select is(pg_temp.try_as(:a_manager, $$select public.merge_customers('d1d00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'Same person, old number')$$),
  'ok', 'a branch manager merges two records');
select is((select status || '/' || merged_into_customer_id::text from public.customers where id = :c2),
  'merged/d1d00000-0000-4000-8000-000000000001', 'the other record becomes Merged into the kept one');
select ok((select bool_and(((b.keep_counts ->> k)::int + (b.merge_counts ->> k)::int)
                           = (app.customer_reference_counts(:tenant_a, :c1) ->> k)::int)
           from before_merge b, jsonb_object_keys(b.keep_counts) k),
  'every record of the duplicate now belongs to the kept customer (totals match before and after)');
select is((app.customer_reference_counts(:tenant_a, :c2) - 'customers')::text,
  (select jsonb_object_agg(k, 0)::text from jsonb_object_keys(app.customer_reference_counts(:tenant_a, :c2)) k),
  'nothing is left on the merged record');
select is((select count(*) from public.customer_flags where customer_id = :c1 and flag_type_id = :vip and removed_at is null),
  1::bigint, 'a flag both records had is kept once');
select is((select count(*) from public.customer_addresses where customer_id = :c1 and is_default), 1::bigint,
  'the kept record still has exactly one default address');
select is(pg_temp.try_as(:a_owner, $$update public.customers set name = 'Changed' where id = 'd1d00000-0000-4000-8000-000000000002'$$),
  '42501', 'a merged record is read-only');
select is(pg_temp.value_as(:a_reception, $$select public.customer_by_mobile('9811100002') ->> 'id'$$),
  'd1d00000-0000-4000-8000-000000000001', 'the merged record''s old number finds the kept customer');
select ok(exists (select 1 from public.activity_log where action = 'customers.customer.merged'
                  and record_id = :c2 and new_values ->> 'merged_into_customer_id' = :c1),
  'the merge is logged with both ids');
select is(pg_temp.try_as(:a_manager, $$select public.merge_customers('d1d00000-0000-4000-8000-000000000003', 'd1d00000-0000-4000-8000-000000000002', 'Again')$$),
  '42501', 'a merged record cannot be merged again');

-- ---------------------------------------------------------------------------
-- Anonymise: Owner only, typed REMOVE; personal details gone, other records stay (acceptance line 5)
-- ---------------------------------------------------------------------------

select is(pg_temp.try_as(:a_manager, $$select public.anonymise_customer('d1d00000-0000-4000-8000-000000000001', 'Asked to be forgotten', 'REMOVE')$$),
  '42501', 'a branch manager cannot anonymise');
select is(pg_temp.try_as(:a_owner, $$select public.anonymise_customer('d1d00000-0000-4000-8000-000000000001', 'Asked to be forgotten', 'remove')$$),
  '23514', 'anonymise needs the word REMOVE typed exactly');
select pg_temp.end_open_work(:c1);
create temp table before_anon as select app.customer_reference_counts(:tenant_a, :c1) as counts;
select is(pg_temp.value_as(:a_owner, $$select jsonb_array_length(public.anonymise_customer('d1d00000-0000-4000-8000-000000000001', 'Asked to be forgotten', 'REMOVE') -> 'storage_paths')::text$$),
  '3', 'the Owner anonymises; all three stored photos, the one of a bill too, are handed back for removal from the bucket');
select is((select name || '/' || coalesce(mobile, '-') || '/' || coalesce(alternate_phone, '-') || '/' || status
           from public.customers where id = :c1), 'Removed Patient/-/-/anonymised',
  'name becomes "Removed <customer label>" and the numbers are gone');
select is((select count(*) from public.customer_addresses where customer_id = :c1
           and (address_text <> 'Removed' or map_link is not null or landmark is not null or pin_code is not null or latitude is not null)),
  0::bigint, 'addresses are erased');
select is((select count(*) from public.customer_notes where customer_id = :c1 and (body <> '' or erased_at is null)),
  0::bigint, 'notes are erased');
select is((select count(*) from public.attachments where customer_id = :c1 and (file_name is not null or erased_at is null)),
  0::bigint, 'photo records are erased');
select is((select name || '/' || coalesce(mobile, '-') from public.customers where id = :c2), 'Removed Patient/-',
  'a record merged into the removed customer earlier is cleared too');
select is(app.customer_reference_counts(:tenant_a, :c1) - 'file_removals', (select counts - 'file_removals' from before_anon),
  'every record linked to the customer is kept (jobs and money stay)');
select is(pg_temp.try_as(:a_owner, $$update public.customer_addresses set address_text = 'Back'
  where customer_id = 'd1d00000-0000-4000-8000-000000000001'$$), '42501', 'erased addresses cannot be filled in again');

-- ---------------------------------------------------------------------------
-- CSV import: 1,000 rows with 10 bad rows imports 990 and reports 10 (acceptance line 6)
-- ---------------------------------------------------------------------------

create temp table import_file as
  select jsonb_agg(r order by line) as rows from (
    select i + 1 as line, jsonb_build_object('line', i + 1, 'mobile', (9700000000 + i)::text, 'name', 'Imported ' || i,
           'address', 'House ' || i, 'pin_code', '682016', 'flags', case when i % 100 = 0 then 'vip; Difficult address' else '' end,
           'notes', case when i % 50 = 0 then 'From the old system' end) as r
    from generate_series(1, 989) i
    union all
    -- An existing customer: only empty fields are filled, nothing is overwritten.
    select 990, jsonb_build_object('line', 990, 'mobile', '98111 00033', 'name', 'Different Name', 'alternate_phone', '9811155555')
    union all
    select 990 + i, jsonb_build_object('line', 990 + i,
             'mobile', case when i <= 4 then 'abc' when i = 5 then '9700000001' else (9600000000 + i)::text end,
             'name', case when i in (6, 7) then '' else 'Bad ' || i end,
             'address', case when i in (8, 9) then 'No pin' end,
             'flags', case when i = 10 then 'No such flag' end) as r
    from generate_series(1, 10) i
  ) x;
grant select on import_file to authenticated;
create temp table count_before as select count(*) as n from public.customers where tenant_id = :tenant_a;

select is(pg_temp.try_as(:a_reception, $$select public.import_customers((select rows from import_file), false)$$),
  '42501', 'a receptionist cannot import');
select is(pg_temp.value_as(:a_manager, $$select (r ->> 'new') || '/' || (r ->> 'updated') || '/' || jsonb_array_length(r -> 'errors')
  from public.import_customers((select rows from import_file), true) r$$), '989/1/10',
  'the preview shows New, Update and Errors');
select is((select count(*) from public.customers where tenant_id = :tenant_a), (select n from count_before),
  'the preview saves nothing');
select is(pg_temp.value_as(:a_manager, $$select (r ->> 'new') || '/' || (r ->> 'updated') || '/' ||
  (select string_agg(e ->> 'line', ',' order by (e ->> 'line')::int) from jsonb_array_elements(r -> 'errors') e)
  from public.import_customers((select rows from import_file), false) r$$), '989/1/991,992,993,994,995,996,997,998,999,1000',
  'the import saves 990 rows and reports the 10 bad rows by line');
select is((select count(*) from public.customers where tenant_id = :tenant_a), (select n + 989 from count_before),
  '989 new customers are added');
select is((select name || '/' || alternate_phone from public.customers where id = :c3), 'Fathima Rasheed/+919811155555',
  'an existing customer keeps their name; the empty alternate phone is filled');
select is((select count(*) from public.customer_flags f join public.customers c on c.id = f.customer_id
           where c.name like 'Imported %' and f.removed_at is null), 18::bigint, 'flags in the file are added (case does not matter)');
select is((select count(*) from public.customer_addresses a join public.customers c on c.id = a.customer_id
           where c.name like 'Imported %' and a.location_source = 'pincode_centre'), 989::bigint,
  'imported addresses get their location from the pin code');
select is(pg_temp.try_as(:a_manager, $$select public.import_customers(
  (select jsonb_agg(jsonb_build_object('mobile', (9500000000 + i)::text, 'name', 'X')) from generate_series(1, 5001) i), true)$$),
  '22023', 'a file with more than 5,000 rows is refused');

-- ---------------------------------------------------------------------------
-- Files: a user of one tenant cannot read or add files in another tenant's folder
-- ---------------------------------------------------------------------------

insert into storage.objects (bucket_id, name) values
  ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000003/a.jpg'),
  ('attachments', 'e2000000-0000-4000-8000-000000000000/customers/e2d00000-0000-4000-8000-000000000001/b.jpg');
select is(pg_temp.value_as(:a_reception, $$select string_agg(name, ',') from storage.objects where bucket_id = 'attachments'$$),
  'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000003/a.jpg',
  'a user sees only their own tenant''s files');
select is(pg_temp.value_as(:b_owner, $$select count(*)::text from storage.objects
  where name like 'd1000000-0000-4000-8000-000000000000/%'$$), '0', 'the other tenant''s Owner cannot see them');
select is(pg_temp.try_as(:b_owner, $$insert into storage.objects (bucket_id, name)
  values ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000003/evil.jpg')$$),
  '42501', 'nobody can upload into another tenant''s folder');
select is(pg_temp.try_as(:a_reception, $$insert into public.attachments (tenant_id, customer_id, storage_path, file_name, mime_type, size_bytes)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003',
          'e2000000-0000-4000-8000-000000000000/customers/e2d00000-0000-4000-8000-000000000001/b.jpg', 'b.jpg', 'image/jpeg', 10)$$),
  '42501', 'a file record cannot point into another tenant''s folder');

select * from finish();
rollback;
