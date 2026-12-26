-- Phase 3 step 16: retention clean-up (Phase 3 section 16, cards TC-P3M5-01 to TC-P3M5-05). The
-- nightly run erases old job and proof photos of ended jobs (queued for storage removal) and deletes
-- old location rows, per company limits; it never touches customer photos, verification photos,
-- order uploads, money, points, the activity log or staff documents; one summary per company; the
-- Owner's settings door; two companies.
begin;
\ir _fixtures.psql

select no_plan();

-- One action through the server-only door, as the server calls it: 'ok', or the rule key (HINT),
-- else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.retention_action(v_session, '198.51.100.96'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
-- The same, returning the door's data.
create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.retention_action(v_session, '198.51.100.96'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;

-- A file row on a job, as the database owner (the job sheet adds real ones through its door).
create function pg_temp.file(p_job uuid, p_purpose text, p_age interval) returns uuid
language sql as $$
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes,
                                  created_at)
  select j.tenant_id, j.customer_id, j.id, p_purpose,
         j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/' || gen_random_uuid() || '.jpg',
         'photo.jpg', 'image/jpeg', 1000, now() - p_age
  from public.jobs j where j.id = p_job
  returning id
$$;
create function pg_temp.erased(p_id uuid) returns boolean
language sql as $$ select a.erased_at is not null and a.file_name is null from public.attachments a where a.id = p_id $$;
create function pg_temp.queued(p_id uuid) returns boolean
language sql as $$ select exists (select 1 from public.file_removals r where r.attachment_id = p_id and r.status = 'pending') $$;

-- The jobs: an ended one (Completed a year ago) and an open one, in each company.
create temp table j as
select (select id from public.jobs where tenant_id = :tenant_a and job_number like '%-970001') as a_done,
       (select id from public.jobs where tenant_id = :tenant_a and job_number = 'LS-000001') as a_open,
       (select id from public.jobs where tenant_id = :tenant_b and job_number like '%-970001') as b_done;
select ok((select a_done is not null and a_open is not null and b_done is not null from j), 'fixture jobs found');
select ok((select completed_at is not null from public.jobs where id = (select a_done from j)), 'the ended job is Completed');
select ok((select completed_at is null and cancelled_at is null from public.jobs where id = (select a_open from j)),
          'the open job has not ended');

-- ---------------------------------------------------------------------------
-- Defaults and the scheduled job.
-- ---------------------------------------------------------------------------
select is((select photo_months || '/' || location_days from app.retention_limits(:tenant_a)), '12/30',
          'every company starts with 12 months of photos and 30 days of location');
select ok(exists (select 1 from cron.job where jobname = 'homedesk-retention-cleanup' and schedule = '15 2 * * *'),
          'the clean-up is scheduled nightly');
select ok(not exists (select 1 from cron.job where jobname = 'homedesk-location-retention'),
          'the Phase 1 location job is replaced by the one clean-up');
select throws_ok($$update public.retention_settings set location_history_days = 31 where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$,
                 '23514', null, 'location history can never be longer than the 30 days staff agreed to');

-- ---------------------------------------------------------------------------
-- What the run erases and what it keeps.
-- ---------------------------------------------------------------------------
create temp table f as
select pg_temp.file((select a_done from j), 'job_photo', interval '13 months') as old_photo,
       pg_temp.file((select a_done from j), 'proof_of_delivery', interval '13 months') as old_proof,
       pg_temp.file((select a_done from j), 'job_photo', interval '11 months') as new_photo,
       pg_temp.file((select a_done from j), 'verification_photo', interval '13 months') as old_verify,
       pg_temp.file((select a_done from j), 'order_upload', interval '13 months') as old_upload,
       pg_temp.file((select a_open from j), 'job_photo', interval '13 months') as open_job_photo,
       pg_temp.file((select b_done from j), 'job_photo', interval '13 months') as b_old_photo;
-- A checklist photo (step 11) is a job photo too (review S2).
insert into public.photo_checklist_items (tenant_id, workspace_id, label, stage_id)
select j2.tenant_id, j2.workspace_id, 'Before', j2.stage_id from public.jobs j2 where j2.id = (select a_done from j);
create temp table f5 as
with a as (
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, checklist_item_id, storage_path, file_name,
                                  mime_type, size_bytes, created_at)
  select j2.tenant_id, j2.customer_id, j2.id, 'checklist_photo',
         (select i.id from public.photo_checklist_items i where i.tenant_id = j2.tenant_id and i.label = 'Before'),
         j2.tenant_id || '/customers/' || j2.customer_id || '/jobs/' || j2.id || '/' || gen_random_uuid() || '.jpg',
         'photo.jpg', 'image/jpeg', 1000, now() - interval '13 months'
  from public.jobs j2 where j2.id = (select a_done from j)
  returning id)
select id as checklist from a;
-- An old photo already in the recycle bin is erased too.
update public.attachments set deleted_at = now() - interval '1 month', delete_reason = 'Blurred'
where id = (select new_photo from f);
create temp table f2 as select pg_temp.file((select a_done from j), 'job_photo', interval '14 months') as binned;
update public.attachments set deleted_at = now() - interval '1 month', delete_reason = 'Blurred' where id = (select binned from f2);

-- Location rows: 31 days old (gone), 10 days old (kept at the default 30).
insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, recorded_at)
select j2.tenant_id, j2.id, j2.branch_id, lp.staff_id, false, 9.9, 76.2, now() - d
from public.jobs j2
join public.location_points lp on lp.tenant_id = j2.tenant_id and lp.job_id = j2.id and lp.is_latest
cross join (values (interval '31 days'), (interval '10 days')) v (d)
where j2.id in ((select a_open from j));

create temp table counts_before as
select (select count(*) from public.payments) as payments, (select count(*) from public.point_entries) as points,
       (select count(*) from public.activity_log) as log, (select count(*) from public.staff_documents) as docs,
       (select count(*) from public.attachments where purpose = 'customer_photo' and erased_at is null) as customer_photos;

-- The nightly run has no sign-in (it starts from the database's own schedule).
select set_config('request.jwt.claims', '', true);
create temp table run1 as select app.run_retention_cleanup() as r;

select ok(pg_temp.erased((select old_photo from f)) and pg_temp.queued((select old_photo from f)),
          'an old job photo of an ended job is erased and queued for removal from storage');
select ok(pg_temp.erased((select old_proof from f)) and pg_temp.queued((select old_proof from f)),
          'an old proof photo of an ended job is erased and queued');
select ok(pg_temp.erased((select binned from f2)), 'an old photo already in the recycle bin is erased too');
select ok(pg_temp.erased((select checklist from f5)) and pg_temp.queued((select checklist from f5)),
          'an old checklist photo of an ended job is erased and queued (review S2)');
-- A customer's removal (DL-053) is taken from the queue before retention's photos (review S1).
insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
select a.tenant_id, a.id, a.customer_id, a.storage_path || '.anon', (select sp.id from public.staff_profiles sp
                                                                     where sp.tenant_id = a.tenant_id limit 1)
from public.attachments a where a.id = (select old_verify from f);
select is((select r.storage_path from public.open_file_removals(null, 1) r), (select a.storage_path || '.anon'
           from public.attachments a where a.id = (select old_verify from f)),
          'a customer''s file removal comes first, before the older retention photos');
select ok(not pg_temp.erased((select new_photo from f)), 'a photo younger than the limit is kept');
select ok(not pg_temp.erased((select old_verify from f)), 'verification photos are never erased by the clean-up');
select ok(not pg_temp.erased((select old_upload from f)), 'order uploads are never erased by the clean-up');
select ok(not pg_temp.erased((select open_job_photo from f)), 'photos of a job that has not ended are kept');
select ok(pg_temp.erased((select b_old_photo from f)), 'the other company''s old photo is erased under its own limits');
select is((select count(*)::int from public.file_removals r join f on r.attachment_id in (f.old_photo, f.old_proof)
           where r.created_by is null), 2, 'the queued removals are the system''s, with no staff member');

select is((select count(*)::int from public.location_points where job_id = (select a_open from j)
           and recorded_at < now() - interval '30 days'), 0, 'location rows older than 30 days are deleted');
select is((select count(*)::int from public.location_points where job_id = (select a_open from j)
           and recorded_at > now() - interval '11 days' and recorded_at < now() - interval '9 days'), 1,
          'a 10-day-old location row is kept');

select is((select count(*) from public.payments), (select payments from counts_before), 'no money record is touched');
select is((select count(*) from public.point_entries), (select points from counts_before), 'no points are touched');
select is((select count(*) from public.staff_documents), (select docs from counts_before), 'no staff document is touched');
select is((select count(*) from public.attachments where purpose = 'customer_photo' and erased_at is null),
          (select customer_photos from counts_before), 'no customer photo is touched');
select ok((select count(*) from public.activity_log) > (select log from counts_before), 'the activity log only grows');

-- The summary.
select is((select new_values ->> 'photos_erased' from public.activity_log
           where tenant_id = :tenant_a and action = 'platform.retention.run' order by created_at desc, id desc limit 1),
          '4', 'company A''s summary counts its erased photos (job, proof, checklist, binned)');
select is((select new_values ->> 'location_rows_deleted' from public.activity_log
           where tenant_id = :tenant_a and action = 'platform.retention.run' order by created_at desc, id desc limit 1),
          '1', 'and its deleted location rows');
select is((select actor_kind from public.activity_log
           where tenant_id = :tenant_a and action = 'platform.retention.run' order by created_at desc, id desc limit 1),
          'system', 'the summary is written by the system');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_b and action = 'platform.retention.run'
             and created_at = now()), 1, -- this test's own run: the real nightly job may have left one too
          'company B gets its own summary');
select ok((select new_values::text !~ 'customers/' from public.activity_log
           where tenant_id = :tenant_a and action = 'platform.retention.run' order by created_at desc, id desc limit 1),
          'the summary holds counts only, never a file path');
select ok((select last_run_at is not null from public.retention_settings where tenant_id = :tenant_a),
          'the run stamps when it last ran');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and action = 'platform.retention_settings.updated'), 0,
          'the stamp is not logged as a settings change');
select is((select (r ->> 'companies_failed')::int from run1), 0, 'no company failed');

-- Safe to repeat.
select is((select (app.run_retention_cleanup() ->> 'photos_erased')::int), 0, 'a second run erases nothing more');
select is((select count(*)::int from public.file_removals r join f on r.attachment_id = f.old_photo), 1,
          'and queues nothing twice');

-- The Phase 1 name still works and returns the location rows it deleted.
select is((select app.run_location_retention()), 0, 'the Phase 1 name runs the clean-up');

-- ---------------------------------------------------------------------------
-- The Owner's settings door.
-- ---------------------------------------------------------------------------
select is(pg_temp.door(:a_manager, 'save_settings', '{"photo_months": 6, "location_history_days": 14}'), 'not_allowed',
          'a branch manager cannot change the clean-up');
select is(pg_temp.door(:a_cashier, 'preview', '{"photo_months": 6, "location_history_days": 14}'), 'not_allowed',
          'nor see what it would remove');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 2, "location_history_days": 14}'), 'photo_months_invalid',
          'photos are kept at least 3 months');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 121, "location_history_days": 14}'), 'photo_months_invalid',
          'and at most 120 months');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 6, "location_history_days": 31}'), 'location_days_invalid',
          'location history is at most 30 days');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 6, "location_history_days": 6}'), 'location_days_invalid',
          'and at least 7 days');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": "6", "location_history_days": 14}'), 'photo_months_invalid',
          'a number typed as text is refused');
select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 6.5, "location_history_days": 14}'), 'photo_months_invalid',
          'a part month is refused');
select is(pg_temp.door(:a_owner, 'remove_all', '{"photo_months": 6, "location_history_days": 14}'), 'value_invalid',
          'an unknown action is refused');

-- The preview counts what the next run would remove, without changing anything.
select is((select (pg_temp.door_data(:a_owner, 'preview', '{"photo_months": 3, "location_history_days": 7}') ->> 'location_rows')::int), 1,
          'the preview counts the 10-day-old location row a 7-day limit would delete');
select ok(not pg_temp.erased((select new_photo from f)), 'the preview changes nothing');
select is((select photo_months from public.retention_settings where tenant_id = :tenant_a), 12::smallint, 'the preview saves nothing');

select is(pg_temp.door(:a_owner, 'save_settings', '{"photo_months": 6, "location_history_days": 14}'), 'ok', 'the Owner saves new limits');
select is((select photo_months || '/' || location_history_days from public.retention_settings where tenant_id = :tenant_a), '6/14',
          'the limits are stored');
select is((select new_values ->> 'photo_months' from public.activity_log
           where tenant_id = :tenant_a and action like 'platform.retention_settings.%' order by created_at desc, id desc limit 1),
          '6', 'the change is in the activity log');
select is((select photo_months from public.retention_settings where tenant_id = :tenant_b), 12::smallint,
          'the other company''s limits are unchanged');

-- The next run uses the new limits: the 11-month-old photo (now in the recycle bin) and the 10-day
-- location row stay (10 < 14), a 7-month-old photo goes.
create temp table f3 as select pg_temp.file((select a_done from j), 'job_photo', interval '7 months') as seven;
select is((select (app.run_retention_cleanup() ->> 'photos_erased')::int), 2, 'the next run uses the Owner''s 6 months');
select ok(pg_temp.erased((select seven from f3)), 'a 7-month-old photo is now erased');

-- Users cannot write the settings table directly, or call the run.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$update public.retention_settings set photo_months = 3$$, '42501', null,
                 'the Owner cannot change the table directly');
select throws_ok($$select app.run_retention_cleanup()$$, '42501', null, 'a signed-in user cannot start the run');
select is((select count(*)::int from public.retention_settings), 1, 'the Owner reads their own company''s row only');
reset role;
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*)::int from public.retention_settings), 0, 'a branch manager reads no clean-up settings');
reset role;

-- One company's failure does not stop the others: company A's step fails (a forced error in its
-- summary), company B is still cleaned and A's failure is recorded.
create function pg_temp.boom() returns trigger language plpgsql as $$
begin
  if new.action = 'platform.retention.run' and new.tenant_id = 'd1000000-0000-4000-8000-000000000000' then
    raise exception 'forced';
  end if;
  return new;
end;
$$;
create trigger zz_boom before insert on public.activity_log for each row execute function pg_temp.boom();
create temp table f4 as select pg_temp.file((select b_done from j), 'job_photo', interval '13 months') as b2,
                               pg_temp.file((select a_done from j), 'job_photo', interval '13 months') as a2;
create temp table run3 as select app.run_retention_cleanup() as r;
drop trigger zz_boom on public.activity_log;
select is((select (r ->> 'companies_failed')::int from run3), 1, 'the run reports one company failed');
select ok(pg_temp.erased((select b2 from f4)), 'the other company is still cleaned');
select ok(not pg_temp.erased((select a2 from f4)), 'the failed company''s step is undone, nothing half-done');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and action = 'platform.retention.failed'), 1,
          'the failure is recorded for that company');

select * from finish();
rollback;
