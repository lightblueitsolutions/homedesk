-- The financial year of a company (standard 2.3, DL-5865): its start month follows the country until the Owner chooses
-- another one, only the Owner changes it, and the reports can show "this financial year".
begin;
\ir _fixtures.psql
select no_plan();

create function pg_temp.door(p_session uuid, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.58'::inet, 'save_company_settings', p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;
create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
create function pg_temp.args(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object(
    'display_name', 'Test Company A', 'customer_label_singular', 'Customer', 'customer_label_plural', 'Customers',
    'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'idle_sign_out_minutes', 60,
    'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000,
    'cancellation_control', 'any_staff_with_reason',
    'support_name', 'Help Desk A', 'support_email', 'help@a.test', 'support_phone', '+919800000101',
    'country_code', 'IN', 'state_code', 'IN-KL', 'time_format', '24h', 'date_format', 'YYYY-MM-DD',
    'number_format', 'comma_dot') || p_extra
$$;
create function pg_temp.month_of(p_tenant uuid) returns smallint language sql as $$
  select financial_year_start_month from public.tenant_settings where tenant_id = p_tenant $$;
create function pg_temp.period(p_user uuid, p_filters jsonb) returns text language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v := app.report_filters('jobs_by_workspace', p_filters);
  return (v ->> 'from') || ' ' || (v ->> 'to');
end;
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager;
select set_config('request.jwt.claims', '', true);

-- ======================================================================== the usual month of a country
select is((select financial_year_start_month from public.region_countries where code = 'IN'), 4::smallint, 'India starts in April');
select is((select count(*)::integer from public.region_countries where financial_year_start_month not between 1 and 12), 0, 'every country has a month');
select ok(pg_temp.month_of(:tenant_a) is null, 'a company that never chose keeps no month of its own');
select is(app.financial_year_start(:tenant_a, date '2026-12-27'), date '2026-04-01', 'so it follows its country');
select is(app.financial_year_start(:tenant_a, date '2027-03-31'), date '2026-04-01', 'the last day of the year still belongs to it');
select is(app.financial_year_start(:tenant_a, date '2027-04-01'), date '2027-04-01', 'and the next day starts the new one');

-- ======================================================================== the Owner's choice
select is(pg_temp.door((select manager from s), pg_temp.args('{"financial_year_start_month": 7}')), 'not_allowed', 'a manager cannot change it');
select is(pg_temp.door((select owner from s), pg_temp.args('{"financial_year_start_month": 13}')), 'value_invalid', 'there is no month 13');
select is(pg_temp.door((select owner from s), pg_temp.args('{"financial_year_start_month": 0}')), 'value_invalid', 'and none before January');
select is(pg_temp.door((select owner from s), pg_temp.args('{"financial_year_start_month": 7}')), 'ok', 'the Owner sets July');
select is(pg_temp.month_of(:tenant_a), 7::smallint, 'July is kept');
select is(app.financial_year_start(:tenant_a, date '2026-06-30'), date '2025-07-01', 'the year is counted from July');
select is(pg_temp.door((select owner from s), pg_temp.args()), 'ok', 'a page opened before this change saves without it');
select is(pg_temp.month_of(:tenant_a), 7::smallint, 'and leaves the month as it was');
select ok(pg_temp.month_of(:tenant_b) is null, 'the other company is not touched');
select ok(exists (select 1 from public.activity_log l where l.tenant_id = :tenant_a and l.record_type = 'tenant_settings'
  and l.new_values ->> 'financial_year_start_month' = '7'), 'the change stands in the Audit Trail');

-- ======================================================================== the reports
update public.tenant_settings set financial_year_start_month = extract(month from now() at time zone time_zone) where tenant_id = :tenant_a;
select is(pg_temp.period(:a_owner, '{"period": "this_financial_year"}'),
  (select date_trunc('month', now() at time zone time_zone)::date || ' ' || (now() at time zone time_zone)::date from public.tenant_settings where tenant_id = :tenant_a),
  'a financial year that started this month: from its first day until today');
update public.tenant_settings set financial_year_start_month = extract(month from (now() at time zone time_zone) + interval '1 month') where tenant_id = :tenant_a;
select is(split_part(pg_temp.period(:a_owner, '{"period": "this_financial_year"}'), ' ', 1),
  (select (date_trunc('month', now() at time zone time_zone) - interval '11 months')::date::text from public.tenant_settings where tenant_id = :tenant_a),
  'one that starts next month: the year that began eleven months ago');

select * from finish();
rollback;
