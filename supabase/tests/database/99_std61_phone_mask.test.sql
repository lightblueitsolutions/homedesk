-- Standard 6.1 section 12.6: "Hide phone numbers on screen" (DL-3470..DL-3472, card TC-P10M126-01).
-- Covers: off for every company, only the Owner switches it, each switch can change alone, the
-- other company is never touched, stored numbers do not change, and the audit trail records it.
begin;
\ir _fixtures.psql

select plan(10);

create function pg_temp.as_person(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql;
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('role', 'none', true);
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create temp table before_numbers as
select id, mobile from public.customers where tenant_id = :tenant_a;

-- The fixture companies are created after the migrations, so give company A the date on (as an
-- existing company has) to show that switching masking leaves it alone.
update public.tenant_settings set clock_show_date = true where tenant_id = :tenant_a;
select is((select bool_or(mask_phones) from public.tenant_settings), false,
          'every company starts with numbers shown in full');
select is(pg_temp.as_person(:a_manager, 'select public.set_company_display(p_mask_phones => true)'),
          'not_allowed', 'a manager cannot switch it');
select is(pg_temp.as_person(:a_owner, 'select public.set_company_display()'), 'value_invalid',
          'at least one switch is required');

\set k1 '''7a000000-0000-4000-8000-00000000126a'''
select is(pg_temp.as_person(:a_owner, format(
          'select public.keyed_rpc(''set_company_display'', ''{"p_mask_phones": true}'', %L)', :k1)),
          'ok', 'the Owner switches masking on through the one-time-key door');
select is((select mask_phones from public.tenant_settings where tenant_id = :tenant_a), true,
          'on for company A');
select is((select clock_show_date from public.tenant_settings where tenant_id = :tenant_a), true,
          'the clock date switch was left as it was');
select is((select mask_phones from public.tenant_settings where tenant_id = :tenant_b), false,
          'company B untouched');
select is(pg_temp.as_person(:a_owner, 'select public.set_company_display(p_clock_show_date => false)'),
          'ok', 'the clock switch changes alone');
select is((select mask_phones from public.tenant_settings where tenant_id = :tenant_a), true,
          'masking stayed on');

select ok(not exists (select 1 from public.customers c join before_numbers b using (id)
                      where c.mobile is distinct from b.mobile)
          and exists (select 1 from public.activity_log
                      where tenant_id = :tenant_a and (new_values ->> 'mask_phones') = 'true'),
          'stored numbers unchanged and the change is in the audit trail');

select * from finish();
rollback;
