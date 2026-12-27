-- The financial year of a company (standard 2.3, DL-5865). A company that never chose a month follows the usual one of its
-- country, so no company's row changes. The country list is the product's own and gets the usual month of each country.
-- A long read must not make every page wait behind this: rather fail and go again.
set local lock_timeout = '5s';

alter table public.region_countries add column financial_year_start_month smallint not null default 1
  constraint region_countries_financial_year_check check (financial_year_start_month between 1 and 12);
update public.region_countries set financial_year_start_month = case
    when code in ('IN', 'LK', 'GB', 'NZ') then 4
    when code = 'ZA' then 3
    else 7 end
where code in ('IN', 'LK', 'GB', 'NZ', 'ZA', 'BD', 'NP', 'PK', 'AU');
comment on column public.region_countries.financial_year_start_month is 'The month a financial year usually starts in this country: only what the company profile offers first.';

alter table public.tenant_settings add column financial_year_start_month smallint
  constraint tenant_settings_financial_year_check check (financial_year_start_month between 1 and 12);
comment on column public.tenant_settings.financial_year_start_month is 'The month the company''s financial year starts. Null: the usual month of its country. Read with app.financial_year_start.';

-- The first day of the financial year a day belongs to.
create function app.financial_year_start(p_tenant uuid, p_day date) returns date
language sql stable
set search_path = ''
as $$
  select (date_trunc('month', p_day) - make_interval(months => (extract(month from p_day)::integer - m.start_month + 12) % 12))::date
  from (select coalesce(
          (select coalesce(ts.financial_year_start_month, c.financial_year_start_month)
           from public.tenant_settings ts left join public.region_countries c on c.code = ts.country_code
           where ts.tenant_id = p_tenant), 1)::integer as start_month) m
$$;
revoke all on function app.financial_year_start(uuid, date) from public, anon, authenticated;

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'financial year: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
-- A page opened before this change sends no month: what is stored stays.
select pg_temp.swap('app.admin_save_company_settings(jsonb)',
$a$  -- Standard 2.3 / 12.5 (step 6): the registered address$a$,
$a$  if p ->> 'financial_year_start_month' is not null
     and p ->> 'financial_year_start_month' !~ '^([1-9]|1[0-2])$' then
    perform app.admin_fail('value_invalid', 'Choose the month the financial year starts.', '22023');
  end if;
  -- Standard 2.3 / 12.5 (step 6): the registered address$a$);
select pg_temp.swap('app.admin_save_company_settings(jsonb)',
$a$      number_format = v_number,
$a$, $a$      number_format = v_number,
      financial_year_start_month = coalesce((p ->> 'financial_year_start_month')::smallint, financial_year_start_month),
$a$);
select pg_temp.swap('app.report_filters(text, jsonb)',
$a$      when 'this_year' then date_trunc('year', v_today)::date
$a$, $a$      when 'this_year' then date_trunc('year', v_today)::date
      when 'this_financial_year' then app.financial_year_start(v_tenant, v_today)
$a$);
drop function pg_temp.swap(regprocedure, text, text);
