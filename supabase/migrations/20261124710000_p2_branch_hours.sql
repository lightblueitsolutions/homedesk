-- Phase 2 step 2: branch hours and holidays (Phase 2 document section 3). Decisions DL-500 to DL-509.
--
-- The tables, their read rules and the weekday defaults were made by step 1 (PR 27). This step adds:
--   1. Calendar helpers the later steps use (recurring orders move to the next open day, delay alerts
--      and the cash overdue timer count open hours only):
--        app.branch_is_open_on(branch, day)              open that day? (null when the branch is not visible)
--        app.branch_next_open_day(branch, from_day)      first open day on or after a day (null when none in a year)
--        app.branch_open_seconds(branch, from_at, to_at) open seconds between two moments
--      They run as the caller (row level security applies), so a signed-in person learns nothing about a
--      branch they cannot see; the server-only doors of later steps run as the database owner and read
--      every branch of their own company.
--   2. The server-only door public.branch_hours_action(session, ip, action, args), same design as
--      admin_action: acts as the person's live session, records the verified visitor address, and
--      checks every rule itself. Actions: save_week, add_holiday, remove_holiday.
--      Who: the Owner, or a manager of the branch or of its parent branch (section 3.1 "Edits: OW, BM").
--
-- Users keep read rights only on both tables; every change goes through the door.

-- ---------------------------------------------------------------------------
-- 1. Calendar helpers
-- ---------------------------------------------------------------------------

-- Is the branch open on this day? Closed on a holiday or a closed weekday. Null when the branch is not
-- visible to the caller (or does not exist).
create or replace function app.branch_is_open_on(p_branch_id uuid, p_day date) returns boolean
language sql stable
set search_path = ''
as $$
  select h.is_open
         and not exists (select 1 from public.branch_holidays x
                         where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id and x.holiday_on = p_day)
  from public.branch_hours h
  where h.branch_id = p_branch_id and h.weekday = extract(isodow from p_day)::smallint
$$;

comment on function app.branch_is_open_on(uuid, date) is
  'True when the branch is open on the day (open weekday, not a holiday); null when the branch is not visible.';

-- The first open day on or after p_from, looking at most one year ahead. Null when the branch is never
-- open in that year (the door refuses a week with no open day, so only holidays could cause it).
create or replace function app.branch_next_open_day(p_branch_id uuid, p_from date) returns date
language sql stable
set search_path = ''
as $$
  select d::date
  from generate_series(p_from, p_from + 366, interval '1 day') d
  where app.branch_is_open_on(p_branch_id, d::date)
  order by d
  limit 1
$$;

comment on function app.branch_next_open_day(uuid, date) is
  'First day on or after the given day when the branch is open, at most a year ahead; null when none.';

-- Seconds between p_from and p_to that fall inside the branch's opening times, in the company's
-- time zone (Phase 2 section 3.2: delay alerts and the cash overdue timer count open hours only).
-- Zero when p_to is not after p_from. Null when the branch is not visible. Looks at most 400 days back
-- from p_to, so one call stays small whatever it is given.
create or replace function app.branch_open_seconds(p_branch_id uuid, p_from timestamptz, p_to timestamptz)
returns bigint
language plpgsql stable
set search_path = ''
as $$
declare
  v_tz    text;
  v_from  timestamptz;
  v_total numeric := 0;
  v_day   date;
  v_open  timestamptz;
  v_close timestamptz;
  r       record;
begin
  select ts.time_zone into v_tz
  from public.branches b join public.tenant_settings ts on ts.tenant_id = b.tenant_id
  where b.id = p_branch_id;
  if v_tz is null or p_from is null or p_to is null then
    return null;
  end if;
  if p_to <= p_from then
    return 0;
  end if;
  v_from := greatest(p_from, p_to - interval '400 days');
  for v_day in
    select d::date from generate_series((v_from at time zone v_tz)::date, (p_to at time zone v_tz)::date, interval '1 day') d
  loop
    select h.is_open, h.opens_at, h.closes_at into r
    from public.branch_hours h
    where h.branch_id = p_branch_id and h.weekday = extract(isodow from v_day)::smallint;
    if not found or not r.is_open
       or exists (select 1 from public.branch_holidays x where x.branch_id = p_branch_id and x.holiday_on = v_day) then
      continue;
    end if;
    v_open := (v_day + r.opens_at) at time zone v_tz;
    v_close := (v_day + r.closes_at) at time zone v_tz;
    v_open := greatest(v_open, v_from);
    v_close := least(v_close, p_to);
    if v_close > v_open then
      v_total := v_total + extract(epoch from (v_close - v_open));
    end if;
  end loop;
  return floor(v_total)::bigint;
end;
$$;

comment on function app.branch_open_seconds(uuid, timestamptz, timestamptz) is
  'Seconds between two moments that fall inside the branch''s opening times (holidays and closed days count zero).';

-- ---------------------------------------------------------------------------
-- 2. The door and its actions
-- ---------------------------------------------------------------------------

-- The branch the caller may edit hours for: the Owner, or a manager of it or of its parent branch.
-- Refuses with not_allowed otherwise, including a branch of another company.
create or replace function app.branch_hours_branch(p_args jsonb) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_id uuid := nullif(p_args ->> 'branch_id', '')::uuid;
begin
  if v_id is null
     or not exists (select 1 from public.branches b where b.id = v_id and b.tenant_id = app.current_tenant_id())
     or not (app.is_owner() or app.manages_branch(v_id)) then
    perform app.admin_fail('not_allowed', 'You cannot change the hours of this branch.', '42501');
  end if;
  return v_id;
end;
$$;

-- A time from the screen: "HH:MM" (24-hour). Anything else is refused.
create or replace function app.branch_hours_time(p_value text) returns time
language plpgsql volatile
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    perform app.admin_fail('time_invalid', 'Give times as hours and minutes.');
  end if;
  return p_value::time;
end;
$$;

-- save_week: args branch_id, days = [{weekday 1-7, is_open, opens_at "HH:MM", closes_at "HH:MM"}] with
-- each weekday exactly once. A closed day keeps no times. At least one day must be open (DL-502).
-- Only rows that change are written, so the activity log shows real changes only.
create or replace function app.branch_hours_save_week(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_branch  uuid := app.branch_hours_branch(p);
  v_tenant  uuid := app.current_tenant_id();
  v_days    jsonb := p -> 'days';
  v_day     jsonb;
  v_weekday smallint;
  v_open    boolean;
  v_opens   time;
  v_closes  time;
  v_seen    smallint[] := '{}'::smallint[];
  v_any     boolean := false;
  v_changed integer := 0;
  v_n       integer;
begin
  if v_days is null or jsonb_typeof(v_days) <> 'array' or jsonb_array_length(v_days) <> 7 then
    perform app.admin_fail('week_invalid', 'Give all seven days of the week.', '22023');
  end if;
  -- Read the whole week first, so a refusal changes nothing.
  for v_day in select * from jsonb_array_elements(v_days) loop
    if jsonb_typeof(v_day) <> 'object' or jsonb_typeof(v_day -> 'is_open') <> 'boolean'
       or jsonb_typeof(v_day -> 'weekday') <> 'number' then
      perform app.admin_fail('week_invalid', 'Give all seven days of the week.', '22023');
    end if;
    v_weekday := (v_day ->> 'weekday')::smallint;
    if v_weekday not between 1 and 7 or v_weekday = any (v_seen) then
      perform app.admin_fail('week_invalid', 'Give all seven days of the week.', '22023');
    end if;
    v_seen := v_seen || v_weekday;
    if (v_day ->> 'is_open')::boolean then
      v_any := true;
      v_opens := app.branch_hours_time(v_day ->> 'opens_at');
      v_closes := app.branch_hours_time(v_day ->> 'closes_at');
      if v_opens >= v_closes then
        perform app.admin_fail('closes_before_opens', 'Closing time must be after opening time.');
      end if;
    end if;
  end loop;
  if not v_any then
    perform app.admin_fail('no_open_day', 'Keep at least one day open.');
  end if;

  for v_day in select * from jsonb_array_elements(v_days) loop
    v_weekday := (v_day ->> 'weekday')::smallint;
    v_open := (v_day ->> 'is_open')::boolean;
    v_opens := case when v_open then (v_day ->> 'opens_at')::time end;
    v_closes := case when v_open then (v_day ->> 'closes_at')::time end;
    update public.branch_hours h
    set is_open = v_open, opens_at = v_opens, closes_at = v_closes
    where h.tenant_id = v_tenant and h.branch_id = v_branch and h.weekday = v_weekday
      and (h.is_open, h.opens_at, h.closes_at) is distinct from (v_open, v_opens, v_closes);
    get diagnostics v_n = row_count;
    v_changed := v_changed + v_n;
  end loop;
  return jsonb_build_object('changed_days', v_changed);
end;
$$;

-- add_holiday: args branch_id, holiday_on (YYYY-MM-DD), name. From today (company time) up to two
-- years ahead (DL-503). One holiday per branch per day.
create or replace function app.branch_hours_add_holiday(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_branch uuid := app.branch_hours_branch(p);
  v_tenant uuid := app.current_tenant_id();
  v_today  date := app.tenant_today(app.current_tenant_id());
  v_on     date;
  v_name   text := app.admin_text(p, 'name');
  v_id     uuid;
begin
  if coalesce(p ->> 'holiday_on', '') !~ '^\d{4}-\d{2}-\d{2}$' then
    perform app.admin_fail('date_invalid', 'Give the holiday date.', '22023');
  end if;
  v_on := (p ->> 'holiday_on')::date;
  if v_on < v_today or v_on > v_today + 731 then
    perform app.admin_fail('date_out_of_range', 'A holiday is from today up to two years ahead.');
  end if;
  if v_name is null or char_length(v_name) > 80 then
    perform app.admin_fail('holiday_name_invalid', 'Give the holiday a name of up to 80 letters.');
  end if;
  if exists (select 1 from public.branch_holidays x
             where x.tenant_id = v_tenant and x.branch_id = v_branch and x.holiday_on = v_on) then
    perform app.admin_fail('holiday_exists', 'This day is already a holiday.');
  end if;
  insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name, created_by)
  values (v_tenant, v_branch, v_on, v_name, app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('holiday_id', v_id);
end;
$$;

-- remove_holiday: args branch_id, holiday_id. Only a holiday from today on (a past one is history that
-- timers already counted, DL-503). The removal is written to the activity log first.
create or replace function app.branch_hours_remove_holiday(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_branch uuid := app.branch_hours_branch(p);
  v_tenant uuid := app.current_tenant_id();
  v_row    public.branch_holidays%rowtype;
begin
  select * into v_row from public.branch_holidays x
  where x.id = nullif(p ->> 'holiday_id', '')::uuid and x.tenant_id = v_tenant and x.branch_id = v_branch
  for update;
  if not found then
    perform app.admin_fail('holiday_not_found', 'This holiday is not on the list.');
  end if;
  if v_row.holiday_on < app.tenant_today(v_tenant) then
    perform app.admin_fail('holiday_past', 'A past holiday stays on the list.');
  end if;
  perform app.log_activity(v_tenant, 'access.branch_holiday.removed', 'branch_holidays', v_row.id, v_branch,
                           jsonb_build_object('holiday_on', v_row.holiday_on, 'name', v_row.name), null);
  delete from public.branch_holidays where id = v_row.id;
  return jsonb_build_object('holiday_id', v_row.id);
end;
$$;

-- The door. Server key only: the server passes the session id from the caller's verified sign-in token
-- and the visitor address verified from the hosting platform's own headers.
create or replace function public.branch_hours_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'save_week' then v_out := app.branch_hours_save_week(v);
    when 'add_holiday' then v_out := app.branch_hours_add_holiday(v);
    when 'remove_holiday' then v_out := app.branch_hours_remove_holiday(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number, date or switch from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.branch_hours_action(uuid, inet, text, jsonb) is
  'Server only: change a branch''s weekly hours or holidays as the person of a live session, with the verified visitor address.';

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.branch_hours_branch(jsonb), app.branch_hours_time(text), app.branch_hours_save_week(jsonb),
  app.branch_hours_add_holiday(jsonb), app.branch_hours_remove_holiday(jsonb)
from public, anon, authenticated;

-- The calendar helpers run as the caller under row level security: signed-in people may use them.
revoke execute on function
  app.branch_is_open_on(uuid, date), app.branch_next_open_day(uuid, date),
  app.branch_open_seconds(uuid, timestamptz, timestamptz)
from public, anon;
grant execute on function
  app.branch_is_open_on(uuid, date), app.branch_next_open_day(uuid, date),
  app.branch_open_seconds(uuid, timestamptz, timestamptz)
to authenticated;

grant execute on all functions in schema app to service_role;

revoke execute on function public.branch_hours_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.branch_hours_action(uuid, inet, text, jsonb) to service_role;
