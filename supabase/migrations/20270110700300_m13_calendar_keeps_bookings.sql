-- The appointments calendar keeps what was booked (DL-5951, findings of 27 December). It drew the open
-- hours of the branch and looked for bookings inside them, so when a day became a holiday, or the hours
-- got shorter, its bookings disappeared, while the customers still expected somebody. Now a booking
-- outside the hours, or partly outside, has its own line, marked, in its place of the day. In a slot that it
-- reaches into it still counts as booked, as for a new booking, but is not named twice. On a holiday no hour
-- is open, so every booking has such a line; that takes the place of the lines kept since 20270109100500.
-- Nothing is free outside the hours. Changes no row.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

select pg_temp.change_function('public.appointments_calendar(uuid,uuid,date,integer)',
$find$extract(isodow from v_day)::smallint and h.is_open
      ;$find$,
$put$extract(isodow from v_day)::smallint and h.is_open
      and not app.is_holiday(v_tenant, p_branch_id, v_day);$put$);
select pg_temp.change_function('public.appointments_calendar(uuid,uuid,date,integer)',
$find$    if app.is_holiday(v_tenant, p_branch_id, v_day) then
      v_slots := (select coalesce(jsonb_agg(x || jsonb_build_object('capacity', x -> 'booked') order by n), '[]')
                  from jsonb_array_elements(v_slots) with ordinality u(x, n) where (x ->> 'booked')::integer > 0);
    end if;
$find$, '');
select pg_temp.change_function('public.appointments_calendar(uuid,uuid,date,integer)',
$find$                              and s.slot_ends_at > v_start and s.released_at is null), '[]'::jsonb));$find$,
$put$                              and s.slot_ends_at > v_start and s.released_at is null
                              and s.slot_starts_at >= (v_day + v_open) at time zone v_tz
                              and s.slot_ends_at <= (v_day + v_shut) at time zone v_tz), '[]'::jsonb));$put$);
select pg_temp.change_function('public.appointments_calendar(uuid,uuid,date,integer)',
$find$    v_out := v_out || jsonb_build_object('day', v_day, 'slots', v_slots);
$find$,
$put$    -- Booked, but no longer (or not wholly) inside the hours of that day.
    select coalesce(jsonb_agg(z.slot order by (z.slot ->> 'starts_at')::timestamptz), '[]'::jsonb) into v_slots
    from (
      select e.slot from jsonb_array_elements(v_slots) e (slot)
      union all
      select jsonb_build_object(
        'starts_at', b.slot_starts_at,
        'label', to_char(b.slot_starts_at at time zone v_tz, 'HH24:MI'),
        'capacity', count(*),
        'is_outside', true,
        'booked', count(*),
        'jobs', coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
                         filter (where j.id is not null), '[]'::jsonb))
      from public.appointment_slots b
      left join public.jobs j on j.tenant_id = b.tenant_id and j.id = b.job_id
      where b.tenant_id = v_tenant and b.branch_id = p_branch_id and b.workspace_id = p_workspace_id and b.released_at is null
        and b.slot_starts_at >= v_day::timestamp at time zone v_tz
        and b.slot_starts_at < (v_day + 1)::timestamp at time zone v_tz
        and not (coalesce(b.slot_starts_at >= (v_day + v_open) at time zone v_tz
                          and b.slot_ends_at <= (v_day + v_shut) at time zone v_tz, false)
                 and exists (select 1 from jsonb_array_elements(v_slots) o (slot)
                        where (o.slot ->> 'starts_at')::timestamptz < b.slot_ends_at
                          and (o.slot ->> 'starts_at')::timestamptz + make_interval(mins => v_set.slot_minutes) > b.slot_starts_at))
      group by b.slot_starts_at
    ) z;
    v_out := v_out || jsonb_build_object('day', v_day, 'slots', v_slots);
$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
