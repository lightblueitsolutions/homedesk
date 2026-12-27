-- Holidays of the whole company (standard 8.11, DL-5868). They stand in the same list as the holidays of a location: a row
-- without a location counts at every location. One rule says whether a day is a holiday, and every reader asks it.
-- A long read must not make every page wait behind this: rather fail and go again.
set local lock_timeout = '5s';

alter table public.branch_holidays alter column branch_id drop not null;
alter table public.branch_holidays
  add column is_yearly boolean not null default false,
  add column ends_on   date,
  add constraint branch_holidays_yearly_check check (ends_on is null or (is_yearly and ends_on >= holiday_on));
create unique index branch_holidays_company_day_key on public.branch_holidays (tenant_id, holiday_on) where branch_id is null;
comment on column public.branch_holidays.branch_id is 'The location that is closed. Null: the whole company.';
comment on column public.branch_holidays.is_yearly is 'Comes back on the same day and month every year, from holiday_on.';
comment on column public.branch_holidays.ends_on is 'The last day a yearly holiday counts. Null: it goes on.';

create function app.is_holiday(p_tenant uuid, p_branch uuid, p_day date) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  return exists (
    select 1 from public.branch_holidays x
    where x.tenant_id = p_tenant and (x.branch_id is null or x.branch_id = p_branch)
      and (x.holiday_on = p_day
           or (x.is_yearly and x.holiday_on < p_day and (x.ends_on is null or x.ends_on >= p_day)
               and extract(month from x.holiday_on) = extract(month from p_day)
               and extract(day from x.holiday_on) = extract(day from p_day))));
end;
$$;
comment on function app.is_holiday(uuid, uuid, date) is 'The one rule for a holiday: a day of the company or of this location, once or every year. Without a location: a day of the company.';
revoke all on function app.is_holiday(uuid, uuid, date) from public, anon;
grant execute on function app.is_holiday(uuid, uuid, date) to authenticated, service_role;

-- ---------------------------------------------------------------- every reader asks it
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'company holidays: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.branch_is_open_on(uuid, date)',
$a$         and not exists (select 1 from public.branch_holidays x
                         where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id and x.holiday_on = p_day)$a$,
$a$         and not app.is_holiday(h.tenant_id, h.branch_id, p_day)$a$);
select pg_temp.swap('public.appointments_calendar(uuid, uuid, date, integer)',
$a$      and not exists (select 1 from public.branch_holidays x where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id
                                                              and x.holiday_on = v_day);$a$,
$a$      ;$a$);
-- An appointment that was booked before the day became a holiday stays in sight, with no free place beside it.
select pg_temp.swap('public.appointments_calendar(uuid, uuid, date, integer)',
$a$    v_out := v_out || jsonb_build_object('day', v_day, 'slots', v_slots);$a$,
$a$    if app.is_holiday(v_tenant, p_branch_id, v_day) then
      v_slots := (select coalesce(jsonb_agg(x || jsonb_build_object('capacity', x -> 'booked') order by n), '[]')
                  from jsonb_array_elements(v_slots) with ordinality u(x, n) where (x ->> 'booked')::integer > 0);
    end if;
    v_out := v_out || jsonb_build_object('day', v_day, 'slots', v_slots);$a$);
select pg_temp.swap('app.booking_day_slots(uuid, uuid, uuid, date)',
$a$    and not exists (select 1 from public.branch_holidays x
                    where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id and x.holiday_on = p_day);$a$,
$a$    and not app.is_holiday(h.tenant_id, h.branch_id, p_day);$a$);
select pg_temp.swap('app.branch_open_seconds(uuid, timestamptz, timestamptz)',
$a$    select h.is_open, h.opens_at, h.closes_at into r$a$, $a$    select h.tenant_id, h.is_open, h.opens_at, h.closes_at into r$a$);
select pg_temp.swap('app.branch_open_seconds(uuid, timestamptz, timestamptz)',
$a$       or exists (select 1 from public.branch_holidays x where x.branch_id = p_branch_id and x.holiday_on = v_day) then$a$,
$a$       or app.is_holiday(r.tenant_id, p_branch_id, v_day) then$a$);
select pg_temp.swap('app.branch_open_cutoff(uuid, timestamptz, bigint)',
$a$    select h.is_open, h.opens_at, h.closes_at into r$a$, $a$    select h.tenant_id, h.is_open, h.opens_at, h.closes_at into r$a$);
select pg_temp.swap('app.branch_open_cutoff(uuid, timestamptz, bigint)',
$a$       and not exists (select 1 from public.branch_holidays x where x.branch_id = p_branch_id and x.holiday_on = v_day) then$a$,
$a$       and not app.is_holiday(r.tenant_id, p_branch_id, v_day) then$a$);
select pg_temp.swap('app.branch_hours_add_holiday(jsonb)',
$a$  if exists (select 1 from public.branch_holidays x
             where x.tenant_id = v_tenant and x.branch_id = v_branch and x.holiday_on = v_on) then$a$,
$a$  if app.is_holiday(v_tenant, v_branch, v_on) then$a$);

-- ---------------------------------------------------------------- the Owner's changes
create function app.company_holidays_add(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date := app.tenant_today(app.current_tenant_id());
  v_rows   jsonb := p -> 'holidays';
  v_row    jsonb;
  v_on     date;
  v_name   text;
  v_booked integer;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes the holidays of the whole company.', '42501');
  end if;
  if v_rows is null or jsonb_typeof(v_rows) <> 'array' or jsonb_array_length(v_rows) not between 1 and 100 then
    perform app.admin_fail('value_invalid', 'Give 1 to 100 holidays.', '22023');
  end if;
  -- Two saves at the same moment cannot add the same day.
  perform pg_advisory_xact_lock(hashtext('company_holidays'), hashtext(v_tenant::text));
  for v_row in select x from jsonb_array_elements(v_rows) x loop
    if jsonb_typeof(v_row) <> 'object' then
      perform app.admin_fail('value_invalid', 'Not valid.', '22023');
    end if;
    if coalesce(v_row ->> 'holiday_on', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      perform app.admin_fail('date_invalid', 'Give the holiday date.', '22023');
    end if;
    v_on := (v_row ->> 'holiday_on')::date;
    v_name := app.admin_text(v_row, 'name');
    if v_on < v_today or v_on > v_today + 731 then
      perform app.admin_fail('date_out_of_range', 'A holiday is from today up to two years ahead.');
    end if;
    if v_name is null or char_length(v_name) > 80 then
      perform app.admin_fail('holiday_name_invalid', 'Give the holiday a name of up to 80 letters.');
    end if;
    if app.is_holiday(v_tenant, null, v_on) then
      perform app.admin_fail('holiday_exists', 'This day is already a holiday.');
    end if;
    insert into public.branch_holidays (tenant_id, holiday_on, name, is_yearly, created_by)
    values (v_tenant, v_on, v_name, coalesce((v_row ->> 'is_yearly')::boolean, false), app.current_staff_id());
  end loop;
  -- Nobody moves these by themselves, so whoever closes the day hears of them.
  select count(*) into v_booked
  from public.appointment_slots s
  join public.tenant_settings ts on ts.tenant_id = s.tenant_id
  where s.tenant_id = v_tenant and s.released_at is null and s.slot_starts_at > now()
    and app.is_holiday(v_tenant, null, (s.slot_starts_at at time zone ts.time_zone)::date)
    and exists (select 1 from jsonb_array_elements(v_rows) x
                where (x ->> 'holiday_on')::date = (s.slot_starts_at at time zone ts.time_zone)::date
                   or coalesce((x ->> 'is_yearly')::boolean, false)
                      and to_char((x ->> 'holiday_on')::date, 'MMDD') = to_char(s.slot_starts_at at time zone ts.time_zone, 'MMDD'));
  return jsonb_build_object('added', jsonb_array_length(v_rows), 'booked', v_booked);
end;
$$;

-- A day to come goes away. A yearly one that has begun ends yesterday, because the past keeps its holidays.
create function app.company_holiday_remove(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date := app.tenant_today(app.current_tenant_id());
  v_row    public.branch_holidays%rowtype;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes the holidays of the whole company.', '42501');
  end if;
  select * into v_row from public.branch_holidays x
  where x.id = nullif(p ->> 'holiday_id', '')::uuid and x.tenant_id = v_tenant and x.branch_id is null
  for update;
  if not found then
    perform app.admin_fail('holiday_not_found', 'This holiday is not on the list.');
  end if;
  if v_row.holiday_on < v_today then
    if not v_row.is_yearly or v_row.ends_on is not null then
      perform app.admin_fail('holiday_past', 'A past holiday stays on the list.');
    end if;
    update public.branch_holidays set ends_on = v_today - 1 where id = v_row.id;
    return jsonb_build_object('holiday_id', v_row.id);
  end if;
  perform app.log_activity(v_tenant, 'access.branch_holiday.removed', 'branch_holidays', v_row.id, null,
                           jsonb_build_object('holiday_on', v_row.holiday_on, 'name', v_row.name, 'is_yearly', v_row.is_yearly), null);
  delete from public.branch_holidays where id = v_row.id;
  return jsonb_build_object('holiday_id', v_row.id);
end;
$$;
revoke all on function app.company_holidays_add(jsonb), app.company_holiday_remove(jsonb) from public, anon, authenticated;
select pg_temp.swap('public.branch_hours_action(uuid, inet, text, jsonb)',
$a$    when 'remove_holiday' then v_out := app.branch_hours_remove_holiday(v);
$a$, $a$    when 'remove_holiday' then v_out := app.branch_hours_remove_holiday(v);
    when 'add_company_holidays' then v_out := app.company_holidays_add(v);
    when 'remove_company_holiday' then v_out := app.company_holiday_remove(v);
$a$);
drop function pg_temp.swap(regprocedure, text, text);

-- ---------------------------------------------------------------- everyone in the company sees the company's
do $$
declare
  -- The rule before the Support reads were folded into it; the last line of this file folds them in again.
  v_qual text := coalesce(
    (select f.source_qual from app.p4_support_folds f where f.tablename = 'branch_holidays' and f.policyname = 'branch_holidays_select'),
    (select pg_get_expr(polqual, polrelid) from pg_policy where polrelid = 'public.branch_holidays'::regclass and polname = 'branch_holidays_select'));
  v_own  text := '(branch_id = ANY (( SELECT app.named_branch_ids() AS visible_branch_ids)::uuid[]))';
begin
  if v_qual is null or (length(v_qual) - length(replace(v_qual, v_own, ''))) <> length(v_own) then
    raise exception 'The rule for reading holidays is not the expected one: %', v_qual;
  end if;
  execute format('alter policy branch_holidays_select on public.branch_holidays using (%s)', replace(v_qual, v_own, '((branch_id IS NULL) OR ' || v_own || ')'));
end;
$$;
select app.p4_mirror_support_reads();
