-- Android driver app (Ibrahim, 13 Dec 2026): the phone records the driver's location every 30 seconds
-- while a job is in progress, also with the screen locked or the app closed, keeps the points on the
-- phone when there is no signal and sends them later. Tier C (schema; compliance data: location).
-- Cards TC-P12M1-01..04, DL-4200..4212.
--
-- What this migration adds:
--   1. driver_location_points: the 30-second trail sent by the app. Required tenant_id, row level
--      security on. Nobody can write to it directly: a point is added only by the reviewed door
--      below, only for the person who sent it and only for the job they are doing. Points can never
--      be changed. They are removed only by HomeDesk's own clean-up (30 days, or at once when the
--      company switches history off or the driver withdraws consent), exactly as location history
--      today (Playbook 10.5 item 4).
--   2. An upload pass for the phone: the signed-in driver's app asks for it when a job is in progress.
--      It names the company, the person, the job and the HomeDesk session, is signed with the
--      database's private key, and is checked again on every upload. It stops working when the
--      driver signs out (or is signed out everywhere, disabled, suspended or locked), when the job
--      ends, or after 14 hours. It is never stored.
--   3. The upload door (server key only): validates every point, keeps the trail when the company
--      keeps location history and the driver agreed (DL-4203, decision card pending), and moves the
--      job's "latest point" so the dispatch map and the customer's tracking link keep working.
--   4. The 30-day clean-up and the two "history switched off" triggers now also clear the trail.

-- ---------------------------------------------------------------------------
-- 1. The table
-- ---------------------------------------------------------------------------

create table public.driver_location_points (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references public.tenants (id) on delete restrict,
  job_id           uuid not null,
  branch_id        uuid not null,
  -- The driver whose phone recorded the point.
  staff_id         uuid not null,
  -- The phone's own id for the point: a point sent twice (weak signal, retry) is saved once.
  client_point_id  uuid not null,
  latitude         numeric(9, 6) not null check (latitude between -90 and 90),
  longitude        numeric(9, 6) not null check (longitude between -180 and 180),
  -- How precise the phone says the point is, in metres.
  accuracy_m       integer check (accuracy_m between 0 and 100000),
  -- When the phone recorded it (it may arrive later, after a time without signal).
  recorded_at      timestamptz not null,
  created_at       timestamptz not null default now(),
  created_by       uuid,
  unique (tenant_id, id),
  unique (tenant_id, staff_id, client_point_id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index driver_location_points_job_idx on public.driver_location_points (tenant_id, job_id, recorded_at);
create index driver_location_points_branch_idx on public.driver_location_points (tenant_id, branch_id, recorded_at desc);
create index driver_location_points_staff_idx on public.driver_location_points (tenant_id, staff_id, recorded_at desc);
create index driver_location_points_created_by_idx on public.driver_location_points (tenant_id, created_by);
-- The daily 30-day clean-up.
create index driver_location_points_recorded_idx on public.driver_location_points (recorded_at);

comment on table public.driver_location_points is
  'The 30-second trail from the Android driver app while a job is in progress. Added only by the upload '
  'door, for the sender and their job; never changed; deleted after 30 days or when history is switched '
  'off or consent withdrawn. Never in the activity log.';

-- Row defaults (created_by is the driver, set by the door) but no updated_at: rows never change.
-- Not in the activity log: the log is kept forever and would defeat the 30-day limit (as location_points).
create trigger driver_location_points_row_defaults before insert on public.driver_location_points
  for each row execute function app.tg_row_defaults('no_updated_at');

-- Points never change. Only HomeDesk's own clean-up (trusted functions) removes them; a signed-in
-- user cannot, even if a grant were ever added by mistake.
create or replace function app.tg_driver_points_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' or tg_op = 'TRUNCATE' or app.is_untrusted() then
    raise exception 'Location points can never be changed or deleted.' using errcode = '42501';
  end if;
  return old;
end;
$$;

create trigger driver_location_points_guard before update or delete on public.driver_location_points
  for each row execute function app.tg_driver_points_guard();
create trigger driver_location_points_no_truncate before truncate on public.driver_location_points
  for each statement execute function app.tg_driver_points_guard();

alter table public.driver_location_points enable row level security;
revoke all on public.driver_location_points from public, anon, authenticated, service_role;
grant select on public.driver_location_points to authenticated;
grant select on public.driver_location_points to service_role;

-- Who sees the trail: as location history (Phase 1 section 8.4 "Shown", review S2 of PR 11): the
-- driver themselves, the Owner and branch managers of the job's branch. Dispatchers see only the
-- job's latest point (location_points). Super admin: accepted risk (Build Brief 3.7).
create policy driver_location_points_select on public.driver_location_points for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.field_manager_branch_ids())::uuid[])))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- 2. Shared rules
-- ---------------------------------------------------------------------------

-- Is the person the tracked person of the job (the company driver, else the assigned staff when
-- there is no driver)? The same rule as app.field_current_job, without "still open".
create or replace function app.driver_app_tracks(p_job public.jobs, p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_job.driver_staff_id = p_staff_id
      or (p_job.driver_staff_id is null and p_job.external_driver_id is null
          and exists (select 1 from public.job_assignments a where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id
                      and a.staff_id = p_staff_id and a.assignment_role = 'assigned' and a.removed_at is null))
$$;

-- Is the full trail kept for this person? DL-4203 (decision card to Ibrahim, 13 Dec 2026): as
-- location history today, only when the company keeps 30-day history AND the person agreed.
-- The live "latest point" is always kept while the job is in progress, as for the browser.
create or replace function app.driver_trail_kept(p_tenant_id uuid, p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select ts.is_location_history_kept and sp.has_location_history_consent
                   from public.tenant_settings ts
                   join public.staff_profiles sp on sp.tenant_id = ts.tenant_id and sp.id = p_staff_id
                   where ts.tenant_id = p_tenant_id), false)
$$;

-- The signing key of upload passes: derived from the database's private random key
-- (app.request_secrets, owner-only), with its own label so it can never sign anything else.
create or replace function app.driver_app_pass_key() returns bytea
language sql stable security definer
set search_path = ''
as $$
  select extensions.hmac(convert_to('homedesk-driver-app-pass-v1', 'UTF8'), s.secret, 'sha256')
  from app.request_secrets s where s.id = 1
$$;

create or replace function app.driver_app_b64url(p bytea) returns text
language sql immutable
set search_path = ''
as $$
  select rtrim(translate(replace(encode(p, 'base64'), E'\n', ''), '+/', '-_'), '=')
$$;

create or replace function app.driver_app_unb64url(p text) returns bytea
language sql immutable
set search_path = ''
as $$
  select decode(translate(p, '-_', '+/') || repeat('=', (4 - length(p) % 4) % 4), 'base64')
$$;

-- ---------------------------------------------------------------------------
-- 3. The pass: asked for by the signed-in driver's app (server route, session door)
-- ---------------------------------------------------------------------------

-- Gives the phone an upload pass for the job the person is doing now. Only for the tracked person
-- of an open In progress job started within 12 hours (the browser rule, app.field_record_location).
create or replace function app.driver_app_issue_pass(p_job_id uuid) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me      uuid := app.current_staff_id();
  v_tenant  uuid := app.current_tenant_id();
  v_session uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
  v_job     public.jobs;
  v_payload text;
begin
  if v_me is null or v_session is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  if p_job_id is null or app.field_current_job(v_tenant, v_me) is distinct from p_job_id then
    perform app.jobs_fail('not_tracking', 'This job is not being tracked from your phone.', '42501');
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.started_at < now() - interval '12 hours' then
    perform app.jobs_fail('not_tracking', 'This job is not being tracked from your phone.', '42501');
  end if;
  v_payload := app.driver_app_b64url(convert_to(
    concat_ws('|', 'v1', v_tenant, v_me, p_job_id, v_session, floor(extract(epoch from now()))::bigint), 'UTF8'));
  -- Who started tracking on which job, never where (no coordinates in the activity log).
  perform app.log_activity(v_tenant, 'field.driver_app.tracking_started', 'jobs', p_job_id, null, null,
                           jsonb_build_object('job_number', v_job.job_number));
  return jsonb_build_object(
    'pass', v_payload || '.' || app.driver_app_b64url(extensions.hmac(convert_to(v_payload, 'UTF8'), app.driver_app_pass_key(), 'sha256')),
    'job_id', p_job_id,
    'interval_seconds', 30,
    'trail_kept', app.driver_trail_kept(v_tenant, v_me));
end;
$$;

-- The session door for the signed-in app (same pattern as public.field_action): acts as the caller's
-- live HomeDesk session and records the verified visitor address.
create or replace function public.driver_app_action(p_session_id uuid, p_ip inet, p_action text, p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_job uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_action is distinct from 'issue_pass' then
    raise exception 'Unknown action.' using errcode = '22023', hint = 'value_invalid';
  end if;
  begin
    v_job := (p_payload ->> 'job_id')::uuid;
  exception when others then
    v_job := null;
  end;
  if v_job is null then
    raise exception 'Unknown job.' using errcode = '22023', hint = 'value_invalid';
  end if;
  return app.driver_app_issue_pass(v_job);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The upload door: the phone's background service (server route, server key only)
-- ---------------------------------------------------------------------------

-- Checks a pass and returns its parts, or raises 42501 'pass_invalid' / 'signed_out'.
-- An idled phone session keeps its pass (DL-4205), but anything that ends ALL of a person's
-- sessions after the pass was made must still stop it. Those paths only touch sessions that are
-- still open, so an already-idle phone session is not re-marked: look for the other traces they
-- leave instead (review B1, DL-4212). Any new "end every session" path must leave one of these.
create or replace function app.driver_app_revoked_since(p_tenant uuid, p_staff uuid, p_user uuid,
                                                        p_since timestamptz)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
           -- another session of the person ended by an "every device" action (signing out of one
           -- other device, or that device idling, does not count)
           select 1 from app_auth.sessions s
           where s.user_id = p_user and s.revoked_at >= p_since
             and s.revoked_reason in ('signed_out_everywhere', 'password_changed',
                                      'email_changed', 'locked', 'disabled', 'suspended'))
      or exists (
           -- sign out everywhere, end my other sessions, password or email change (also by emailed
           -- link), lock,
           -- deactivation, suspension: each writes one of these to the activity log
           select 1 from public.activity_log a
           where a.tenant_id = p_tenant and a.record_type = 'staff_profiles' and a.record_id = p_staff
             and a.created_at >= p_since
             and (a.action in ('access.staff.signed_out_everywhere', 'access.session.ended_others',
                               'access.staff.password_changed', 'access.one_time_link.used',
                               'access.staff.locked',
                               'access.staff.disabled', 'access.staff.suspended')
                  or (a.action = 'access.staff.updated' and a.new_values ? 'email')));
$$;

comment on function app.driver_app_revoked_since(uuid, uuid, uuid, timestamptz) is
  'Driver app: true when every session of the person was ended after the given time (DL-4212).';

create or replace function app.driver_app_check_pass(p_pass text,
  out tenant_id uuid, out staff_id uuid, out job_id uuid, out session_id uuid, out issued_at timestamptz)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_parts   text[];
  v_fields  text[];
  v_given   bytea;
  v_s       app_auth.sessions;
  v_status  text;
begin
  if p_pass is null or char_length(p_pass) > 400 or p_pass !~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{43}$' then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'pass_invalid';
  end if;
  v_parts := string_to_array(p_pass, '.');
  begin
    v_given := app.driver_app_unb64url(v_parts[2]);
    v_fields := string_to_array(convert_from(app.driver_app_unb64url(v_parts[1]), 'UTF8'), '|');
  exception when others then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'pass_invalid';
  end;
  -- Compared as fingerprints of the two signatures, so the time taken says nothing about the key.
  if extensions.digest(v_given, 'sha256') is distinct from extensions.digest(
       extensions.hmac(convert_to(v_parts[1], 'UTF8'), app.driver_app_pass_key(), 'sha256'), 'sha256')
     or cardinality(v_fields) <> 6 or v_fields[1] <> 'v1' then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'pass_invalid';
  end if;
  tenant_id := v_fields[2]::uuid;
  staff_id := v_fields[3]::uuid;
  job_id := v_fields[4]::uuid;
  session_id := v_fields[5]::uuid;
  issued_at := to_timestamp(v_fields[6]::bigint);
  if issued_at < now() - interval '14 hours' or issued_at > now() + interval '5 minutes' then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'signed_out';
  end if;
  -- The session must still be the person's: not signed out (or out everywhere, disabled, locked,
  -- password changed), at most 7 days old, not past its daily end. Going idle with the phone in a
  -- pocket is not signing out (DL-4205): the trip goes on being recorded.
  select * into v_s from app_auth.sessions s where s.session_id = driver_app_check_pass.session_id;
  if v_s.session_id is null or v_s.tenant_id is distinct from tenant_id or v_s.staff_id is distinct from staff_id
     or (v_s.revoked_at is not null and v_s.revoked_reason is distinct from 'idle')
     or v_s.created_at < now() - interval '7 days'
     or (v_s.ends_at is not null and v_s.ends_at < now()) then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'signed_out';
  end if;
  if v_s.revoked_reason = 'idle'
     and app.driver_app_revoked_since(tenant_id, staff_id, v_s.user_id, issued_at) then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'signed_out';
  end if;
  select sp.status into v_status from public.staff_profiles sp
  where sp.tenant_id = driver_app_check_pass.tenant_id and sp.id = driver_app_check_pass.staff_id;
  if v_status is distinct from 'active' then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'signed_out';
  end if;
end;
$$;

-- Saves up to 120 points from the phone. Each point: {"id": uuid, "latitude", "longitude",
-- "accuracy_m", "recorded_at"}. A point is accepted when it was recorded while the job was in
-- progress (from its start to its end, at most 12 hours) and not in the future; others are skipped
-- and counted. The phone stops tracking when job_open comes back false.
create or replace function public.driver_app_upload(p_pass text, p_points jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_pass     record;
  v_job      public.jobs;
  v_tag      text;
  v_open     boolean;
  v_tracks   boolean;
  v_kept     boolean;
  v_until    timestamptz;
  v_p        jsonb;
  v_id       uuid;
  v_lat      numeric;
  v_lng      numeric;
  v_acc      integer;
  v_at       timestamptz;
  v_accepted integer := 0;
  v_saved    integer := 0;
  v_skipped  integer := 0;
  v_rows     integer;
  v_l_lat    numeric;
  v_l_lng    numeric;
  v_l_acc    integer;
  v_l_at     timestamptz;
begin
  select * into v_pass from app.driver_app_check_pass(p_pass);
  if p_points is null or jsonb_typeof(p_points) <> 'array' or jsonb_array_length(p_points) > 120 then
    raise exception 'Too many points.' using errcode = '22023', hint = 'value_invalid';
  end if;
  -- The upload counts as the driver's own action (created_by, the company's paused-state guard).
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select sp.user_id from public.staff_profiles sp
                              where sp.tenant_id = v_pass.tenant_id and sp.id = v_pass.staff_id),
                      'role', 'service_role', 'session_id', v_pass.session_id)::text, true);

  select * into v_job from public.jobs j where j.tenant_id = v_pass.tenant_id and j.id = v_pass.job_id
  for no key update;
  if v_job.id is null or v_job.started_at is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'pass_invalid';
  end if;
  select s.tag into v_tag from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
  v_tracks := app.driver_app_tracks(v_job, v_pass.staff_id);
  v_open := v_tracks and v_tag = 'in_progress' and v_job.completed_at is null and v_job.cancelled_at is null
            and v_job.started_at >= now() - interval '12 hours'
            and app.field_current_job(v_pass.tenant_id, v_pass.staff_id) = v_job.id;
  -- Points are taken up to the job's end; a job still open takes points up to now.
  v_until := least(coalesce(v_job.completed_at, v_job.cancelled_at, now()), v_job.started_at + interval '12 hours');
  v_kept := v_tracks and app.driver_trail_kept(v_pass.tenant_id, v_pass.staff_id);

  for v_p in select value from jsonb_array_elements(p_points) loop
    begin
      v_id  := (v_p ->> 'id')::uuid;
      v_lat := (v_p ->> 'latitude')::numeric;
      v_lng := (v_p ->> 'longitude')::numeric;
      v_acc := nullif(v_p ->> 'accuracy_m', '')::numeric::integer;
      v_at  := (v_p ->> 'recorded_at')::timestamptz;
    exception when others then
      v_id := null;
    end;
    if v_id is null or v_lat is null or v_lng is null or v_at is null
       or v_lat not between -90 and 90 or v_lng not between -180 and 180
       or (v_lat = 0 and v_lng = 0)   -- a phone with no fix yet reports 0,0 (review N1)
       or (v_acc is not null and v_acc not between 0 and 100000)
       or not v_tracks
       or v_at < v_job.started_at - interval '1 minute' or v_at > v_until + interval '1 minute'
       or v_at > now() + interval '1 minute' then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    v_accepted := v_accepted + 1;
    if v_kept then
      insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id, client_point_id,
                                                 latitude, longitude, accuracy_m, recorded_at, created_by)
      values (v_job.tenant_id, v_job.id, v_job.branch_id, v_pass.staff_id, v_id,
              round(v_lat, 6), round(v_lng, 6), v_acc, least(v_at, now()), v_pass.staff_id)
      on conflict (tenant_id, staff_id, client_point_id) do nothing;
      get diagnostics v_rows = row_count;
      v_saved := v_saved + v_rows;
    end if;
    -- A rough fix (worse than 500 m) is kept in the trail but does not move the map pin (review N1).
    if (v_acc is null or v_acc <= 500) and (v_l_at is null or v_at > v_l_at) then
      v_l_lat := v_lat; v_l_lng := v_lng; v_l_acc := v_acc; v_l_at := least(v_at, now());
    end if;
  end loop;

  -- The job's latest point (dispatch map, customer tracking link), only while it is still open and
  -- only forward in time, as the browser does (app.field_record_location).
  if v_open and v_l_at is not null then
    insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude,
                                        accuracy_m, recorded_at)
    values (v_job.tenant_id, v_job.id, v_job.branch_id, v_pass.staff_id, true, round(v_l_lat, 6),
            round(v_l_lng, 6), v_l_acc, v_l_at)
    on conflict (tenant_id, job_id) where is_latest do update
      set staff_id = excluded.staff_id, latitude = excluded.latitude, longitude = excluded.longitude,
          accuracy_m = excluded.accuracy_m, recorded_at = excluded.recorded_at
      where public.location_points.recorded_at < excluded.recorded_at;
  end if;

  return jsonb_build_object('accepted', v_accepted, 'saved', v_saved, 'skipped', v_skipped,
                            'job_open', v_open, 'trail_kept', v_kept);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Clean-up: the trail follows the location history rules
-- ---------------------------------------------------------------------------

-- The nightly retention run (P3 step 16): also the app's trail, with the same company limit.
create or replace function app.retention_delete_locations(p_tenant_id uuid, p_before timestamptz) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
  v_trail integer;
begin
  with gone as (
    delete from public.location_points p where p.tenant_id = p_tenant_id and p.recorded_at < p_before
    returning 1
  )
  select count(*)::integer into v_count from gone;
  with gone as (
    delete from public.driver_location_points p where p.tenant_id = p_tenant_id and p.recorded_at < p_before
    returning 1
  )
  select count(*)::integer into v_trail from gone;
  return v_count + v_trail;
end;
$$;

-- The 30-day field run (P1 field 3/3) keeps its own clean-up of location_points; the trail is
-- cleared by the nightly retention run above and, as a safety net, here too.
create or replace function app.driver_trail_cleanup(p_now timestamptz default now()) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_rows  integer := 0;
  v_one   record;
begin
  -- One activity-log line per company with how many points went (review S3), never which ones.
  for v_one in
    with gone as (
      delete from public.driver_location_points p where p.recorded_at < p_now - interval '30 days'
      returning p.tenant_id
    )
    select g.tenant_id, count(*)::integer as n from gone g group by g.tenant_id
  loop
    perform app.log_activity(v_one.tenant_id, 'field.driver_app.trail_cleaned', 'driver_location_points', null, null,
                             null, jsonb_build_object('points_deleted', v_one.n, 'older_than_days', 30));
    v_rows := v_rows + v_one.n;
  end loop;
  return v_rows;
end;
$$;

-- The retention screen's preview ("what a change would remove") counts the trail too (review S3).
-- Kept as 20261203100000 otherwise.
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
                        and p.recorded_at < p_now - make_interval(days => least(p_location_days, 30::smallint)))
                   + (select count(*) from public.driver_location_points d
                      where d.tenant_id = p_tenant_id
                        and d.recorded_at < p_now - make_interval(days => least(p_location_days, 30::smallint))))
$$;

-- Consent withdrawn: the person's kept history goes at once (as 20261123010300), trail included.
create or replace function app.tg_field_consent_withdrawn() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_rows  integer;
  v_trail integer;
begin
  with d as (delete from public.location_points p where p.tenant_id = new.tenant_id and p.staff_id = new.id and not p.is_latest
             returning 1)
  select count(*) into v_rows from d;
  with d as (delete from public.driver_location_points p where p.tenant_id = new.tenant_id and p.staff_id = new.id
             returning 1)
  select count(*) into v_trail from d;
  perform app.log_activity(new.tenant_id, 'field.location.history_deleted', 'staff_profiles', new.id, null, null,
                           jsonb_build_object('reason', 'consent_withdrawn', 'rows', v_rows, 'trail_rows', v_trail));
  return new;
end;
$$;

-- The company switched history off: all kept history goes at once (as 20261123010300), trail included.
create or replace function app.tg_field_history_switched_off() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_rows  integer;
  v_trail integer;
begin
  with d as (delete from public.location_points p where p.tenant_id = new.tenant_id and not p.is_latest returning 1)
  select count(*) into v_rows from d;
  with d as (delete from public.driver_location_points p where p.tenant_id = new.tenant_id returning 1)
  select count(*) into v_trail from d;
  perform app.log_activity(new.tenant_id, 'field.location.history_deleted', 'tenant_settings', new.tenant_id, null, null,
                           jsonb_build_object('reason', 'company_switched_off', 'rows', v_rows, 'trail_rows', v_trail));
  return new;
end;
$$;

-- Daily at 02:20 UTC, after the field clean-up (02:15).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'homedesk-driver-trail-cleanup';
    perform cron.schedule('homedesk-driver-trail-cleanup', '20 2 * * *', 'select app.driver_trail_cleanup()');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Rights
-- ---------------------------------------------------------------------------

revoke execute on function app.tg_driver_points_guard(), app.driver_app_tracks(public.jobs, uuid),
  app.driver_trail_kept(uuid, uuid), app.driver_app_pass_key(), app.driver_app_b64url(bytea),
  app.driver_app_unb64url(text), app.driver_app_issue_pass(uuid), app.driver_app_check_pass(text),
  app.driver_app_revoked_since(uuid, uuid, uuid, timestamptz), app.driver_trail_cleanup(timestamptz),
  app.retention_delete_locations(uuid, timestamptz), app.retention_counts(uuid, smallint, smallint, timestamptz)
  from public, anon, authenticated, service_role;
revoke execute on function public.driver_app_action(uuid, inet, text, jsonb), public.driver_app_upload(text, jsonb)
  from public, anon, authenticated;
-- Only HomeDesk's server (server key) calls the two doors; signed-in browsers cannot.
grant execute on function public.driver_app_action(uuid, inet, text, jsonb), public.driver_app_upload(text, jsonb)
  to service_role;

-- The company's paused-state write guard (Phase 4) and the Support twin of the Super admin read rule.
select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();
