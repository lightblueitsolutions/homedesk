-- P1 field 3/3: the 30-day limit on location (Phase 1 section 8.4; Playbook 10.5 item 4).
-- Tier C (destructive: deletes location rows; compliance data).
--
-- Location rows (latest points and history) are deleted 30 days after they were recorded, and
-- unknown-code records of the tracking page after a day. A scheduled database job runs it every
-- night; the run is safe to repeat. Each run that deletes anything writes one activity-log line
-- per company with the count (never the coordinates).

create or replace function app.run_location_retention(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total integer := 0;
  v_row   record;
begin
  for v_row in
    with gone as (
      delete from public.location_points p where p.recorded_at < p_now - interval '30 days'
      returning p.tenant_id
    )
    select tenant_id, count(*)::integer as n from gone group by tenant_id
  loop
    perform app.log_activity(v_row.tenant_id, 'field.location.retention_deleted', 'location_points', null, null,
                             null, jsonb_build_object('rows', v_row.n, 'older_than_days', 30));
    v_total := v_total + v_row.n;
  end loop;
  delete from field_private.tracking_misses m where m.missed_at < p_now - interval '1 day';
  return v_total;
end;
$$;

comment on function app.run_location_retention(timestamptz) is
  'Deletes location rows older than 30 days (and old unknown-code records). Run nightly by pg_cron; safe to repeat.';

revoke execute on function app.run_location_retention(timestamptz) from public, anon, authenticated;
grant execute on function app.run_location_retention(timestamptz) to service_role;

-- Every night at 02:15 UTC (07:45 in India). Re-running this migration replaces the job.
select cron.schedule('homedesk-location-retention', '15 2 * * *', $$select app.run_location_retention()$$);
