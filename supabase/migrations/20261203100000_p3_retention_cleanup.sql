-- P3-M5 step 16: retention clean-up (Phase 3 section 16; Tier C list item 12, destructive).
-- Cards TC-P3M5-01 to TC-P3M5-05. Decisions DL-1700 to DL-1711.
--
-- Every night one run goes through every company and:
--   1. Erases job photos and proof photos older than the company's "photo months" (default 12),
--      but only on jobs that have ended (Completed or Cancelled) (DL-1701, DL-1702). The record keeps
--      no name and each file is queued for removal from storage in the same change, exactly like
--      removing a customer's personal details (Phase 1 anonymise, DL-053): the existing nightly file
--      removal deletes the file and confirms it is really gone.
--   2. Deletes location rows older than the company's "location history days" (default 30). A
--      company can shorten this, never lengthen it past 30 days, because staff consented to 30 days
--      of history (Phase 1 section 8.4; DL-1703).
--   3. Writes one summary line per company to the activity log (counts only, never coordinates or
--      file paths) and stamps last_run_at (DL-1705). Each erased photo also leaves the attachments
--      table's own row log entries (paths hidden), as every attachment change does.
--
-- Never touched by this run (section 16): invoice attachments, money records, points, the activity
-- log, staff documents. Customer photos, verification photos and order uploads are kept too: the
-- section names job photos and proof photos only; checklist photos (step 11) are job photos too
-- (DL-1701, for Ibrahim to confirm).
--
-- A failure in one company is recorded for that company and the run goes on with the next one, so
-- one bad row never stops the clean-up of every other company (Playbook: scheduled jobs log every
-- run and report a failed one) (DL-1706). The run is safe to repeat.

-- ---------------------------------------------------------------------------
-- 1. Finding old photos fast: the run looks at files not yet erased, by purpose and age.
-- ---------------------------------------------------------------------------

create index if not exists attachments_retention_idx on public.attachments (tenant_id, purpose, created_at)
  where erased_at is null;

-- ---------------------------------------------------------------------------
-- 2. The run's own stamp is not a settings change: only the two limits are logged row by row.
-- ---------------------------------------------------------------------------

drop trigger if exists retention_settings_activity on public.retention_settings;
create trigger retention_settings_activity
  after insert or update of photo_months, location_history_days on public.retention_settings
  for each row execute function app.tg_activity_log('platform.retention_settings');

-- Staff consented to at most 30 days of location history (Phase 1 section 8.4), so the company may
-- shorten the history, never lengthen it (DL-1703). The column keeps its wider check from the
-- schema step; this rule narrows it for every writer.
alter table public.retention_settings
  add constraint retention_settings_location_days_max check (location_history_days between 7 and 30);

-- ---------------------------------------------------------------------------
-- 3. The pieces of one company's run.
-- ---------------------------------------------------------------------------

-- The company's limits (defaults when a company has no row yet).
create or replace function app.retention_limits(p_tenant_id uuid, out photo_months smallint, out location_days smallint)
language sql stable
set search_path = ''
as $$
  select coalesce((select r.photo_months from public.retention_settings r where r.tenant_id = p_tenant_id), 12::smallint),
         least(coalesce((select r.location_history_days from public.retention_settings r where r.tenant_id = p_tenant_id),
                        30::smallint), 30::smallint)
$$;

-- Erases one company's job photos and proof photos older than the limit, on ended jobs only, and
-- queues each file for removal from storage. Files already in the recycle bin are included (they
-- are old photos too; the recycle bin refuses to bring back an erased file). Returns the count.
create or replace function app.retention_erase_photos(p_tenant_id uuid, p_before timestamptz) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  with old as (
    select a.id from public.attachments a
    join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
    where a.tenant_id = p_tenant_id
      and a.purpose in ('job_photo', 'proof_of_delivery', 'checklist_photo')
      and a.erased_at is null
      and a.created_at < p_before
      and (j.completed_at is not null or j.cancelled_at is not null)
    for no key update of a skip locked
  ), erased as (
    update public.attachments f set file_name = null, erased_at = now()
    from old where f.tenant_id = p_tenant_id and f.id = old.id
    returning f.id, f.customer_id, f.storage_path
  ), queued as (
    insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
    select p_tenant_id, e.id, e.customer_id, e.storage_path, null from erased e
    on conflict (bucket, storage_path) do nothing
    returning 1
  )
  select (select count(*) from erased)::integer into v_count;
  return v_count;
end;
$$;

-- Deletes one company's location rows older than the limit. Returns the count.
create or replace function app.retention_delete_locations(p_tenant_id uuid, p_before timestamptz) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  with gone as (
    delete from public.location_points p where p.tenant_id = p_tenant_id and p.recorded_at < p_before
    returning 1
  )
  select count(*)::integer into v_count from gone;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The nightly run.
-- ---------------------------------------------------------------------------

create or replace function app.run_retention_cleanup(p_now timestamptz default now()) returns jsonb
language plpgsql volatile security definer
set search_path = ''
set lock_timeout = '2s'
as $$
declare
  v_tenant   uuid;
  v_limits   record;
  v_photos   integer;
  v_points   integer;
  v_total_ph integer := 0;
  v_total_lp integer := 0;
  v_failed   integer := 0;
begin
  -- Only one run at a time (a second start, by hand or a late schedule, does nothing).
  if not pg_try_advisory_xact_lock(hashtextextended('homedesk-retention-cleanup', 0)) then
    return jsonb_build_object('skipped', true);
  end if;
  for v_tenant in select t.id from public.tenants t order by t.created_at, t.id
  loop
    begin
      select * into v_limits from app.retention_limits(v_tenant);
      v_photos := app.retention_erase_photos(v_tenant, p_now - make_interval(months => v_limits.photo_months));
      v_points := app.retention_delete_locations(v_tenant, p_now - make_interval(days => v_limits.location_days));
      perform app.log_activity(v_tenant, 'platform.retention.run', 'retention_settings', null, null, null,
        jsonb_build_object('photos_erased', v_photos, 'location_rows_deleted', v_points,
                           'photo_months', v_limits.photo_months, 'location_days', v_limits.location_days));
      update public.retention_settings r set last_run_at = p_now where r.tenant_id = v_tenant;
      v_total_ph := v_total_ph + v_photos;
      v_total_lp := v_total_lp + v_points;
    exception when others then
      -- This company's step is undone; the failure is recorded for it and the run goes on.
      v_failed := v_failed + 1;
      perform app.log_activity(v_tenant, 'platform.retention.failed', 'retention_settings', null, null, null,
        jsonb_build_object('error_code', sqlstate));
    end;
  end loop;
  -- Tracking-page records of unknown codes are kept one day (Phase 1, unchanged).
  delete from field_private.tracking_misses m where m.missed_at < p_now - interval '1 day';
  return jsonb_build_object('photos_erased', v_total_ph, 'location_rows_deleted', v_total_lp,
                            'companies_failed', v_failed);
end;
$$;

comment on function app.run_retention_cleanup(timestamptz) is
  'Nightly: erases ended jobs'' old job, checklist and proof photos (queued for storage removal) and deletes old location rows, per company limits; one activity-log summary per company. Safe to repeat.';

-- The Phase 1 name stays for anything that still calls it: it now runs the whole clean-up and
-- returns the number of location rows deleted.
create or replace function app.run_location_retention(p_now timestamptz default now()) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  return coalesce((app.run_retention_cleanup(p_now) ->> 'location_rows_deleted')::integer, 0);
end;
$$;

comment on function app.run_location_retention(timestamptz) is
  'Phase 1 name of the nightly clean-up; runs app.run_retention_cleanup and returns the location rows deleted.';

revoke execute on function app.retention_limits(uuid), app.retention_erase_photos(uuid, timestamptz),
  app.retention_delete_locations(uuid, timestamptz), app.run_retention_cleanup(timestamptz),
  app.run_location_retention(timestamptz)
from public, anon, authenticated;
grant execute on function app.run_retention_cleanup(timestamptz), app.run_location_retention(timestamptz) to service_role;

-- One nightly job replaces the Phase 1 location job: 02:15 UTC (07:45 in India), after the file
-- removal of the evening before has finished, so tonight's queue is removed tomorrow evening.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'homedesk-location-retention') then
    perform cron.unschedule('homedesk-location-retention');
  end if;
end;
$$;
select cron.schedule('homedesk-retention-cleanup', '15 2 * * *', $$select app.run_retention_cleanup()$$);

-- ---------------------------------------------------------------------------
-- 5. The Owner's settings door (server only, like every other settings screen).
-- ---------------------------------------------------------------------------

-- A whole number from the screen within a range, else a refusal with the rule key.
create or replace function app.retention_whole(p_args jsonb, p_key text, p_min integer, p_max integer, p_rule text)
returns smallint
language plpgsql immutable
set search_path = ''
as $$
begin
  if jsonb_typeof(p_args -> p_key) is distinct from 'number'
     or (p_args ->> p_key) !~ '^[0-9]+$'
     or (p_args ->> p_key)::numeric not between p_min and p_max then
    perform app.admin_fail(p_rule, 'Not valid.', '23514');
  end if;
  return (p_args ->> p_key)::smallint;
end;
$$;

-- What a change of limits would remove at the next run, counted for this company (no names).
create or replace function app.retention_counts(p_tenant_id uuid, p_photo_months smallint, p_location_days smallint,
                                                p_now timestamptz default now())
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'photos', (select count(*) from public.attachments a
               join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
               where a.tenant_id = p_tenant_id and a.purpose in ('job_photo', 'proof_of_delivery', 'checklist_photo')
                 and a.erased_at is null and a.created_at < p_now - make_interval(months => p_photo_months)
                 and (j.completed_at is not null or j.cancelled_at is not null)),
    'location_rows', (select count(*) from public.location_points p
                      where p.tenant_id = p_tenant_id
                        and p.recorded_at < p_now - make_interval(days => least(p_location_days, 30::smallint))))
$$;

create or replace function public.retention_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v        jsonb := coalesce(p_args, '{}'::jsonb);
  v_tenant uuid;
  v_photo  smallint;
  v_days   smallint;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  -- Deleting a company's records is the Owner's call alone (section 16; DL-1704).
  if not coalesce(app.is_owner(), false) then
    perform app.admin_fail('not_allowed', 'Only the Owner changes the clean-up.', '42501');
  end if;
  v_tenant := app.current_tenant_id();
  v_photo := app.retention_whole(v, 'photo_months', 3, 120, 'photo_months_invalid');
  v_days := app.retention_whole(v, 'location_history_days', 7, 30, 'location_days_invalid');
  case p_action
    when 'preview' then
      return jsonb_build_object('ok', true, 'data', app.retention_counts(v_tenant, v_photo, v_days));
    when 'save_settings' then
      insert into public.retention_settings (tenant_id, photo_months, location_history_days)
      values (v_tenant, v_photo, v_days)
      on conflict (tenant_id) do update
        set photo_months = excluded.photo_months, location_history_days = excluded.location_history_days
        where (public.retention_settings.photo_months, public.retention_settings.location_history_days)
              is distinct from (excluded.photo_months, excluded.location_history_days);
      return jsonb_build_object('ok', true, 'data', app.retention_counts(v_tenant, v_photo, v_days));
    else
      perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return null;
end;
$$;

comment on function public.retention_action(uuid, inet, text, jsonb) is
  'Server only: the Owner sees what the nightly clean-up would remove and changes the photo and location limits, as the person of a live session.';

revoke execute on function app.retention_whole(jsonb, text, integer, integer, text),
  app.retention_counts(uuid, smallint, smallint, timestamptz) from public, anon, authenticated;
revoke execute on function public.retention_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.retention_action(uuid, inet, text, jsonb) to service_role;

-- ===========================================================================
-- File removal queue order (review S1): a customer's removal (DL-053) comes before retention's
-- photos, which are queued by the database itself (no person). Same function as Phase 1 otherwise.
-- ===========================================================================

create or replace function public.open_file_removals(p_customer_id uuid default null, p_limit integer default 100)
returns table (id uuid, customer_id uuid, storage_path text, status text, attempts integer, last_error text,
               last_attempt_at timestamptz)
language plpgsql stable
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  -- The server's scheduled job (server key) or the database itself; never a signed-in user.
  v_server boolean := not app.invoker_is_untrusted();
begin
  if not v_server and (v_tenant is null or not app.has_permission('customers.anonymise')) then
    raise exception 'You cannot remove personal details.' using errcode = '42501';
  end if;
  return query
    select r.id, r.customer_id, r.storage_path, r.status, r.attempts, r.last_error, r.last_attempt_at
    from public.file_removals r
    where r.status <> 'removed'
      and (v_server or r.tenant_id = v_tenant)
      and (p_customer_id is null or r.customer_id = p_customer_id
           or r.customer_id in (select c.id from public.customers c
                                where c.tenant_id = r.tenant_id and c.merged_into_customer_id = p_customer_id))
    order by (r.created_by is null), r.created_at, r.id
    limit least(greatest(coalesce(p_limit, 100), 1), 500);
end;
$$;
