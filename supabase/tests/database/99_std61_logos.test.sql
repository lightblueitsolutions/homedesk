-- Standard 6.1 §2.3 and §3.3: square company and location logos (card TC-P9M613-06, DL-3370..3374).
begin;
\ir _fixtures.psql

select plan(20);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  reset role;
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

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

\set co_path '''d1000000-0000-4000-8000-000000000000/company/AbCdEf123456.png'''
\set loc_path '''d1000000-0000-4000-8000-000000000000/locations/d1b00000-0000-4000-8000-000000000001/Loc12345678.webp'''
\set child_path '''d1000000-0000-4000-8000-000000000000/locations/d1b00000-0000-4000-8000-000000000002/Child1234567.jpg'''

-- 1. Uploading: only into one's own company folder, only for a logo one may change.
select is(pg_temp.try_as(:a_owner, format($$insert into storage.objects (bucket_id, name) values ('logos', %L)$$, :co_path)),
          'ok', 'the Super Admin uploads a company logo');
select is(pg_temp.try_as(:a_manager, $$insert into storage.objects (bucket_id, name)
          values ('logos', 'd1000000-0000-4000-8000-000000000000/company/Manager12345.png')$$),
          '42501', 'a manager cannot upload a company logo');
select is(pg_temp.try_as(:a_manager, format($$insert into storage.objects (bucket_id, name) values ('logos', %L)$$, :loc_path)),
          'ok', 'a location''s manager uploads its logo');
select is(pg_temp.try_as(:a_reception, $$insert into storage.objects (bucket_id, name)
          values ('logos', 'd1000000-0000-4000-8000-000000000000/locations/d1b00000-0000-4000-8000-000000000001/Recep1234567.png')$$),
          '42501', 'reception cannot upload a location logo');
select is(pg_temp.try_as(:b_owner, $$insert into storage.objects (bucket_id, name)
          values ('logos', 'd1000000-0000-4000-8000-000000000000/company/Other1234567.png')$$),
          '42501', 'another company''s Super Admin cannot upload into this company''s folder');
select is(pg_temp.try_as(:a_owner, $$insert into storage.objects (bucket_id, name)
          values ('logos', 'd1000000-0000-4000-8000-000000000000/company/x.gif')$$),
          '42501', 'an odd file name is refused');
select is(pg_temp.try_as(:a_owner, format($$update storage.objects set name = name || 'x' where name = %L$$, :co_path)),
          'ok', 'changing a stored logo is not refused outright but ...');
select is((select count(*) from storage.objects where name = :co_path)::int, 1, '... changes nothing (no rule allows it)');

-- 2. Reading: the company's own people only.
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from storage.objects where bucket_id = 'logos'$$),
          '2', 'everyone in the company can read its logos');
select is(pg_temp.value_as(:b_owner, $$select count(*)::text from storage.objects where bucket_id = 'logos'$$),
          '0', 'another company sees none of them');

-- 3. The door.
select is(pg_temp.value_as(:a_manager, format($$select public.save_logo('company', null, %L)$$, :co_path)),
          'not_allowed', 'a manager cannot set the company logo');
select is(pg_temp.value_as(:a_owner, format($$select public.save_logo('company', null, %L)$$, :co_path)),
          'ok', 'the Super Admin sets the company logo');
select is((select logo_path from public.tenant_settings where tenant_id = :tenant_a), :co_path, 'the company logo is saved');
select is(pg_temp.value_as(:a_owner, $$select public.save_logo('company', null,
          'd1000000-0000-4000-8000-000000000000/company/Missing12345.png')$$),
          'not_found', 'a file that was never uploaded is refused');
select is(pg_temp.value_as(:a_manager, format($$select public.save_logo('location', %L, %L)$$, :a_branch_parent, :loc_path)),
          'ok', 'the manager sets their location''s logo');
select is(pg_temp.value_as(:b_owner, format($$select public.save_logo('location', %L, null)$$, :a_branch_parent)),
          'not_allowed', 'another company cannot clear it');
select is(pg_temp.value_as(:a_owner, format($$select public.save_logo('location', %L, %L)$$, :a_branch_child, :loc_path)),
          'not_found', 'a location cannot point at another location''s file');
select is(pg_temp.try_as(:a_owner, format($$update public.branches set logo_path = %L where id = %L$$, :loc_path, :a_branch_child)),
          '23514', 'nor can a direct change (the column rule refuses it)');
select is(pg_temp.value_as(:a_owner, $$select public.save_logo('company', null, null)$$), 'ok', 'the Super Admin clears the company logo');
select ok(not has_function_privilege('anon', 'public.save_logo(text, uuid, text)', 'execute'), 'signed-out visitors cannot call the door');

select * from finish();
rollback;
