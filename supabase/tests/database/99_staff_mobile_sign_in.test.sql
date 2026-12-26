-- A staff mobile number that already signs somebody in elsewhere is refused (DL-5254, TC-P22M4-14).
-- Covers: adding a person, changing a number and re-activating a person, on the staff page and by a direct
-- write; the refusal does not say who or where; companies where mobile sign-in is off; deactivated holders; a number that is not changed.
begin;
\ir _fixtures.psql

select plan(28);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- A save on the staff page as the server runs it: 'ok' or the refusal key.
create function pg_temp.save(p_user uuid, p_mobile text, p_staff uuid default null, p_name text default 'some.one') returns text
language plpgsql as $$
declare v_hint text; v_state text; v_args jsonb;
begin
  select jsonb_build_object('staff_id', s.id, 'full_name', coalesce(s.full_name, 'Some One'),
           'username', coalesce(s.username, p_name), 'mobile', p_mobile,
           'email', coalesce(s.email, coalesce(s.username, p_name) || '@test.invalid'),
           'role_id', coalesce(s.role_id, r.id),
           'branch_ids', coalesce((select jsonb_agg(sb.branch_id) from public.staff_branches sb where sb.staff_id = s.id and sb.is_active),
                                  jsonb_build_array(b.id)))
  into v_args
  from public.staff_profiles me
  join public.roles r on r.tenant_id = me.tenant_id and r.base_key = 'receptionist'
  join lateral (select x.id from public.branches x where x.tenant_id = me.tenant_id and x.is_active order by x.id limit 1) b on true
  left join public.staff_profiles s on s.id = p_staff
  where me.id = p_user;
  perform pg_temp.login_as(p_user);
  perform public.admin_action(pg_temp.sid(), '198.51.100.55'::inet, 'save_staff', v_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end;
end;
$$;

create function pg_temp.act(p_user uuid, p_action text, p_staff uuid) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.access_action(pg_temp.sid(), '198.51.100.55'::inet, p_action, p_staff, 'A good reason');
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end;
end;
$$;

update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id in (:tenant_a, :tenant_b);
update public.staff_profiles set mobile = '+919811100377' where id = :b_field;
select is(app.auth_find_staff('+919811100377'), :b_field::uuid, 'the number signs in one person of company B');

select is(pg_temp.save(:a_owner, '98111 00377'), 'mobile_not_usable', 'company A cannot add a person with it');
select is((select count(*)::int from public.staff_profiles where username = 'some.one'), 0, 'and nobody is added');
select is(pg_temp.save(:a_owner, '+919811100377', :a_reception), 'mobile_not_usable', 'nor give it to a person it has');
select is(pg_temp.save(:a_manager, '+919811100377', :a_field1), 'mobile_not_usable', 'nor can a manager');
select is(app.auth_find_staff('+919811100377'), :b_field::uuid, 'the person of company B still signs in with it');
select throws_ok(format('update public.staff_profiles set mobile = %L where id = %L', '+919811100377', :a_reception),
  '23514', 'This mobile number cannot be used for sign-in here.', 'the words name nobody and no company');

-- A signed-in person writing the table directly meets the same rule.
create function pg_temp.direct(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v_hint := 'ok';
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    v_hint := coalesce(nullif(v_hint, ''), v_state || ' ' || sqlerrm);
  end;
  perform set_config('role', 'none', true);
  return v_hint;
end;
$$;
select is(pg_temp.direct(:a_owner, format('update public.staff_profiles set mobile = %L where id = %L', '+919811100377', :a_reception)),
  'mobile_not_usable', 'a direct change is refused');
select is(pg_temp.direct(:a_owner, format('update public.staff_profiles set mobile = %L where id = %L', '9811100377', :a_reception)),
  'mobile_not_usable', 'also when it is written without the country code');
select is(pg_temp.direct(:a_owner, format(
    'insert into public.staff_profiles (tenant_id, full_name, username, mobile, email, role_id) select tenant_id, %L, %L, %L, %L, role_id from public.staff_profiles where id = %L',
    'Direct One', 'direct.one', '+919811100377', 'direct.one@test.invalid', :a_reception)),
  'mobile_not_usable', 'and a direct new person');
select is(app.auth_find_staff('+919811100377'), :b_field::uuid, 'the number still signs in the person of company B');

-- Somebody who may not save the person learns nothing: the answer is the same for a used and a free number.
create function pg_temp.direct_new(p_user uuid, p_tenant uuid, p_mobile text) returns text language sql as $$
  select pg_temp.direct(p_user, format(
    'insert into public.staff_profiles (tenant_id, full_name, username, mobile, email, role_id) values (%L, %L, %L, %L, %L, (select r.id from public.roles r where r.tenant_id = %L and r.base_key = %L))',
    p_tenant, 'Probe One', 'probe.one', p_mobile, 'probe.one@test.invalid', p_tenant, 'field_staff')) $$;
select matches(pg_temp.direct_new(:a_field1, :tenant_a, '+919811100377'), '^42501 .*row-level security', 'a field person gets no answer about a used number');
select is(pg_temp.direct_new(:a_field1, :tenant_a, '+919811100377'), pg_temp.direct_new(:a_field1, :tenant_a, '+919811100382'),
  'the same as for a free one');
select matches(pg_temp.direct_new(:a_owner, :tenant_b, '+919811100377'), '^42501 .*row-level security', 'nor does an Owner who writes another company''s id');
select is(pg_temp.direct_new(:a_owner, :tenant_b, '+919811100377'), pg_temp.direct_new(:a_owner, :tenant_b, '+919811100382'),
  'the same as for a free one');
select is(pg_temp.direct(:a_owner, format('update public.staff_profiles set mobile = %L where id = %L', '+919811100381', :a_reception)),
  'ok', 'a direct change to a free number goes through as before');

select is(pg_temp.save(:a_owner, '+919811100378', :a_reception), 'ok', 'a free number is saved');
select is(app.auth_find_staff('+919811100378'), :a_reception::uuid, 'and signs the person in');

-- Only where both companies let people sign in with a mobile number.
update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id = :tenant_b;
select is(pg_temp.save(:a_owner, '+919811100377', :a_reception), 'ok', 'where company B has it off, the number is free to use');
select is(app.auth_find_staff('+919811100377'), :a_reception::uuid, 'and signs in the person of company A');

-- Two people have it already (from before this rule): other changes to the person still save.
update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id = :tenant_b;
select is(app.auth_find_staff('+919811100377'), null, 'both on: the number signs in neither, as before');
select is(pg_temp.save(:a_owner, '+919811100377', :a_reception), 'ok', 'a number that is not changed does not stop a save');
select is(pg_temp.save(:a_owner, '+919811100379', :a_reception), 'ok', 'and it can be changed to a free one');

update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id = :tenant_a;
select is(pg_temp.save(:a_owner, '+919811100377', :a_reception), 'ok', 'a company that has it off is not asked');
update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id = :tenant_a;

-- Re-activating brings the number back into use.
select is(pg_temp.act(:a_owner, 'disable', :a_reception), 'ok', 'the person is deactivated');
select is(pg_temp.act(:a_owner, 'reenable', :a_reception), 'mobile_not_usable',
  'and cannot come back with a number that signs somebody in elsewhere');
select is(pg_temp.save(:a_owner, '+919811100380', :a_reception), 'ok', 'with another number first');
select is(pg_temp.act(:a_owner, 'reenable', :a_reception), 'ok', 'they come back');

select * from finish();
rollback;
