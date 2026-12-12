-- Standard 6.1 section 9.4: the clock's date switch (DL-3400..DL-3403, card TC-P10M94-01).
-- Covers: existing companies keep the date on, new companies start off, only the Owner switches
-- it, a repeat with the same one-time key saves once, the audit trail records it, the other
-- company is never touched, and the one-time-key list kept every name it had.
begin;
\ir _fixtures.psql

select plan(12);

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

-- The migration switches the date on for every company that existed when it ran. The test
-- companies are created later by the fixtures (so they get the new-company default), so set
-- them up as existing companies first; the backfill itself is checked on the hosted database.
update public.tenant_settings set clock_show_date = true where tenant_id in (:tenant_a, :tenant_b);
select is((select bool_and(clock_show_date) from public.tenant_settings where tenant_id in (:tenant_a, :tenant_b)),
          true, 'existing companies (date on) are set up for the checks below');
select is((select column_default from information_schema.columns
           where table_schema = 'public' and table_name = 'tenant_settings' and column_name = 'clock_show_date'),
          'false', 'new companies start with the date off (standard 9.4 default)');

select is(pg_temp.as_person(:a_manager, 'select public.set_company_display(false)'), 'not_allowed',
          'a manager cannot switch it');
select is((select clock_show_date from public.tenant_settings where tenant_id = :tenant_a), true,
          'still on after the refusal');
select is(pg_temp.as_person(:a_owner, 'select public.set_company_display(null)'), 'value_invalid',
          'on or off is required');

\set k1 '''7a000000-0000-4000-8000-0000000094a1'''
select is(pg_temp.as_person(:a_owner, format(
          'select public.keyed_rpc(''set_company_display'', ''{"p_clock_show_date": false}'', %L)', :k1)),
          'ok', 'the Owner switches it off through the one-time-key door');
select is((select clock_show_date from public.tenant_settings where tenant_id = :tenant_a), false,
          'off for company A');
select is((select clock_show_date from public.tenant_settings where tenant_id = :tenant_b), true,
          'company B untouched');
select is(pg_temp.as_person(:a_owner, format(
          'select public.keyed_rpc(''set_company_display'', ''{"p_clock_show_date": true}'', %L)', :k1)),
          'ok', 'a repeat with the same key answers without saving again');
select is((select clock_show_date from public.tenant_settings where tenant_id = :tenant_a), false,
          'the repeat did not switch it back');

select ok(exists (select 1 from public.activity_log
                  where tenant_id = :tenant_a and action like 'platform.tenant_settings%'
                    and (new_values ->> 'clock_show_date') = 'false'),
          'the change is in the audit trail');

select ok(array['set_my_rail_tone', 'reorder_workspace_stages', 'create_customer', 'set_company_display']
            <@ app.request_key_rpc_functions(),
          'the one-time-key list kept its names and added the new door');

select * from finish();
rollback;
