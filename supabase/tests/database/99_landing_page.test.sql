-- Landing page per person (DL-1930 to DL-1935, cards TC-P3M41-01 to 03).
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.direct_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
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
end;
$$;

-- the list itself
select ok((select count(*) from public.landing_pages where portal = 'staff') > 5, 'the list has staff screens');
select ok((select count(*) from public.landing_pages where portal = 'field') > 1, 'and field screens');
select throws_ok($q$insert into public.landing_pages (key, portal, path) values ('bad', 'staff', 'https://evil.example')$q$,
  '23514', null, 'an address must be a plain path on this site');
select ok(not has_function_privilege('anon', 'public.set_my_landing_page(text)', 'execute'), 'signed-out visitors cannot save one');
select ok(not has_function_privilege('anon', 'public.my_landing_path()', 'execute'), 'nor read one');
select ok((select relrowsecurity from pg_class where oid = 'public.landing_pages'::regclass), 'row level security is on');

-- an office person
select is(pg_temp.value_as(:a_reception, $q$select public.my_landing_path()$q$), null, 'nothing chosen: no landing address');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_landing_page('home')$q$), 'ok', 'a person chooses a screen their role may open');
select is(pg_temp.value_as(:a_reception, $q$select public.my_landing_path()$q$), '/', 'and it is read back');
select is((select count(*)::int from public.staff_profiles where landing_page is not null), 1, 'saved for them and nobody else');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_landing_page('nonsense')$q$), '22023', 'a name not on the list is refused');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_landing_page('field-home')$q$), '42501', 'a field screen is refused for an office person');
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_landing_page('money-close')$q$),
  '42501', 'a screen the role may not open is refused');
select is(pg_temp.value_as(:a_reception, $q$select public.my_landing_path()$q$), '/', 'a refused choice changes nothing');
select is(pg_temp.direct_as(:a_reception, $q$update public.staff_profiles set landing_page = 'dashboard' where id = 'd1c00000-0000-4000-8000-000000000001'$q$),
  'ok', 'a direct update of someone else''s profile');
select is((select landing_page from public.staff_profiles where id = :a_owner), null, 'changes nothing');

-- permission taken away after the choice: the old choice stops working
-- (a screen needing a permission the Reception role certainly lacks: closing the day)
select is((select count(*)::int from public.role_permissions rp join public.staff_profiles sp on sp.role_id = rp.role_id
           where sp.id = :a_reception and rp.permission_key = 'money.close_day' and rp.is_granted), 0, 'Reception cannot close the day');
update public.staff_profiles set landing_page = 'money-close' where id = :a_reception;
select is(pg_temp.value_as(:a_reception, $q$select public.my_landing_path()$q$), null, 'a choice the role can no longer open is ignored');

-- clearing
select is(pg_temp.direct_as(:a_reception, $q$select public.set_my_landing_page(null)$q$), 'ok', 'a person can clear it');
select is((select landing_page from public.staff_profiles where id = :a_reception), null, 'back to the usual home');

-- field staff
select is(pg_temp.direct_as(:a_field1, $q$select public.set_my_landing_page('field-cash')$q$), 'ok', 'field staff choose a field screen');
select is(pg_temp.value_as(:a_field1, $q$select public.my_landing_path()$q$), '/field/cash', 'read back');
select is(pg_temp.direct_as(:a_field1, $q$select public.set_my_landing_page('home')$q$), '42501', 'but not an office screen');
select is(pg_temp.value_as(:a_field1, $q$select count(*)::text from public.my_landing_choices()$q$)::int,
  (select count(*)::int from public.landing_pages lp where portal = 'field' and (permission_key is null or exists (
     select 1 from public.role_permissions rp join public.staff_profiles sp on sp.role_id = rp.role_id
     where sp.id = :a_field1 and rp.permission_key = lp.permission_key and rp.is_granted))), 'the choices list matches the role');

-- only the person's own function changes the choice (review S1)
select is(pg_temp.direct_as(:a_reception, $q$update public.staff_profiles set landing_page = 'home' where id = 'd1c00000-0000-4000-8000-000000000003'$q$),
  '42501', 'a person cannot write their own choice straight into the table');
select is(pg_temp.direct_as(:a_owner, $q$update public.staff_profiles set landing_page = 'home' where id = 'd1c00000-0000-4000-8000-000000000003'$q$),
  '42501', 'someone who manages staff cannot set another person''s landing page');
select is(pg_temp.direct_as(:a_owner, $q$update public.staff_profiles set rail_tone = 'light' where id = 'd1c00000-0000-4000-8000-000000000003'$q$),
  '42501', 'nor their menu colour');
select is((select landing_page from public.staff_profiles where id = :a_reception), null, 'nothing changed');

-- a module that is switched off
select is(pg_temp.direct_as(:a_owner, $q$select public.set_my_landing_page('leads-mine')$q$), 'ok', 'the Owner picks My leads while Leads is on');
select is(pg_temp.value_as(:a_owner, $q$select public.my_landing_path()$q$), '/leads', 'and lands there');
insert into public.tenant_module_overrides (tenant_id, module_key, override_state) values (:tenant_a, 'leads', 'off');
select is(pg_temp.value_as(:a_owner, $q$select public.my_landing_path()$q$), null, 'Leads switched off: the choice is ignored');
select is(pg_temp.value_as(:a_owner, $q$select count(*)::text from public.my_landing_choices() where key = 'leads-mine'$q$), '0', 'and no longer offered');
select is(pg_temp.direct_as(:a_owner, $q$select public.set_my_landing_page('leads-mine')$q$), '42501', 'and cannot be chosen');
delete from public.tenant_module_overrides where tenant_id = :tenant_a and module_key = 'leads';

-- owner and other company
select is(pg_temp.direct_as(:a_owner, $q$select public.set_my_landing_page('dashboard')$q$), 'ok', 'the Owner may choose any office screen');
select is(pg_temp.value_as(:b_owner, $q$select public.my_landing_path()$q$), null, 'another company''s Owner sees no one else''s choice');

select * from finish();
rollback;
