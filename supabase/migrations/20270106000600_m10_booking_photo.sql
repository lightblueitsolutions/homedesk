-- M10: a customer adds photos to a request on the public booking page (DL-6420, card TC-P22M10-02).
-- Off until a branch switches it on. The photo comes after the request, from the same 30-minute session that
-- sent it, so nothing is ever stored for a request that was not made. No record that exists is changed.
set local lock_timeout = '5s';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'booking photo: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

alter table public.booking_links add column is_photo_on boolean not null default false;
comment on column public.booking_links.is_photo_on is 'Customers may add up to 3 photos to a request on the booking page (DL-6420).';

alter table booking_private.events drop constraint events_kind_check;
alter table booking_private.events add constraint events_kind_check check (kind in ('miss', 'send', 'check', 'photo'));

-- A place for each photo before it is stored, so that one that never arrives in full is found and deleted.
-- It goes with the order and the company when those are removed.
create table booking_private.photos (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete cascade,
  job_id        uuid not null,
  storage_path  text not null unique,
  size_bytes    integer check (size_bytes between 1 and 4194304),
  attachment_id uuid,
  created_at    timestamptz not null default now(),
  check (attachment_id is null or size_bytes is not null),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete cascade,
  foreign key (tenant_id, attachment_id) references public.attachments (tenant_id, id) on delete cascade
);
create index photos_job_idx on booking_private.photos (tenant_id, job_id);
create index photos_attachment_idx on booking_private.photos (tenant_id, attachment_id);
create index photos_created_idx on booking_private.photos (created_at);
alter table booking_private.photos enable row level security;
revoke all on booking_private.photos from public, anon, authenticated;

-- A visitor's session of the last day stood in the way of a removal too; it now goes with the company.
alter table booking_private.sessions
  -- One visit starts at most 12 photos, so that nobody uses up those of everybody else (DL-6424).
  add column photo_tries smallint not null default 0,
  drop constraint sessions_tenant_id_fkey,
  add constraint sessions_tenant_id_fkey foreign key (tenant_id) references public.tenants (id) on delete cascade,
  drop constraint sessions_tenant_id_booking_link_id_fkey,
  add constraint sessions_tenant_id_booking_link_id_fkey foreign key (tenant_id, booking_link_id) references public.booking_links (tenant_id, id) on delete cascade,
  drop constraint sessions_tenant_id_otp_id_fkey,
  add constraint sessions_tenant_id_otp_id_fkey foreign key (tenant_id, otp_id) references public.sms_otps (tenant_id, id) on delete cascade;

-- The order this session's request made, while a photo may still be added to it.
create function app.booking_photo_job(p_session booking_private.sessions, p_request_key uuid) returns public.jobs
language sql stable security definer
set search_path = ''
as $$
  select j.* from public.booking_requests r
  join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
  where r.tenant_id = p_session.tenant_id and r.request_key = p_request_key and r.otp_id = p_session.otp_id
    and j.completed_at is null and j.cancelled_at is null
$$;
revoke all on function app.booking_photo_job(booking_private.sessions, uuid) from public, anon, authenticated;

-- May one more photo come, and where does it go? 3 for each request, 40 an hour from one internet address,
-- 300 a day for one link. Asked before the photo itself is read, so a stranger cannot make the server read one.
create function public.booking_photo_start(p_token text, p_ip inet, p_request_key uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_s   booking_private.sessions;
  v_job public.jobs;
  v_id  uuid := gen_random_uuid();
  v_path text;
begin
  v_s := app.booking_session(p_token);
  if v_s.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  if not (select l.is_photo_on from public.booking_links l where l.tenant_id = v_s.tenant_id and l.id = v_s.booking_link_id) then
    return jsonb_build_object('state', 'off');
  end if;
  -- One at a time for an address and for a link, so that photos sent side by side are all counted.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.booking_photo_ip:' || coalesce(app.booking_ip_key(p_ip)::text, ''), 0));
  perform pg_advisory_xact_lock(hashtextextended('homedesk.booking_photo_link:' || v_s.booking_link_id, 0));
  if app.booking_count('photo', p_ip, null, interval '1 hour') >= 40
     or app.booking_count('photo', null, v_s.booking_link_id, interval '1 day') >= 300 then
    return jsonb_build_object('state', 'busy');
  end if;
  -- One at a time for a request, so the limit of 3 holds when photos are sent side by side.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.booking_photo:' || p_request_key, 0));
  v_job := app.booking_photo_job(v_s, p_request_key);
  if v_job.id is null then
    return jsonb_build_object('state', 'invalid');
  end if;
  -- One that is still on its way counts for 10 minutes; one that failed gives its place back at once.
  if (select count(*) from booking_private.photos p
      where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id
        and (p.attachment_id is not null or p.created_at > now() - interval '10 minutes')) >= 3 then
    return jsonb_build_object('state', 'limit');
  end if;
  update booking_private.sessions s set photo_tries = s.photo_tries + 1 where s.id = v_s.id and s.photo_tries < 12;
  if not found then
    return jsonb_build_object('state', 'busy');
  end if;
  perform app.booking_note('photo', p_ip, v_s.booking_link_id);
  v_path := v_job.tenant_id || '/customers/' || v_job.customer_id || '/jobs/' || v_job.id || '/' || v_id || '.jpg';
  insert into booking_private.photos (id, tenant_id, job_id, storage_path)
  values (v_id, v_job.tenant_id, v_job.id, v_path);
  return jsonb_build_object('state', 'ok', 'id', v_id, 'path', v_path);
end;
$$;

-- The server stored the photo: it becomes a file of the order.
create function public.booking_photo_saved(p_token text, p_photo_id uuid, p_size_bytes integer) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_s     booking_private.sessions;
  v_photo booking_private.photos;
  v_job   public.jobs;
  v_id    uuid;
begin
  v_s := app.booking_session(p_token);
  if v_s.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  select p.* into v_photo from booking_private.photos p
  where p.id = p_photo_id and p.tenant_id = v_s.tenant_id for update;
  -- The order is locked, so that a request refused at this very moment leaves no photo behind.
  select j.* into v_job from public.jobs j where j.tenant_id = v_s.tenant_id and j.id = v_photo.job_id for no key update;
  if v_photo.id is null or not exists (select 1 from public.booking_requests r
       where r.tenant_id = v_s.tenant_id and r.job_id = v_photo.job_id and r.otp_id = v_s.otp_id) then
    return jsonb_build_object('state', 'invalid');
  end if;
  if v_photo.attachment_id is not null then
    return jsonb_build_object('state', 'ok');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    return jsonb_build_object('state', 'invalid');
  end if;
  if p_size_bytes is null or p_size_bytes not between 1 and 4194304 then
    return jsonb_build_object('state', 'too_big');
  end if;
  if not app.order_upload_is_stored(v_photo.storage_path, p_size_bytes) then
    return jsonb_build_object('state', 'failed');
  end if;
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
  values (v_job.tenant_id, v_job.customer_id, v_job.id, 'order_upload', v_photo.storage_path, 'Photo from the customer.jpg',
          'image/jpeg', p_size_bytes, null)
  returning id into v_id;
  update booking_private.photos p set attachment_id = v_id, size_bytes = p_size_bytes where p.id = v_photo.id;
  return jsonb_build_object('state', 'ok');
end;
$$;

-- The photo did not arrive: its place is free again, and what may be left of it in the store is deleted. One that
-- is on the order after all (only the answer got lost) is 'kept'.
create function public.booking_photo_dropped(p_token text, p_photo_id uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_s booking_private.sessions := app.booking_session(p_token);
begin
  with lost as (
    delete from booking_private.photos p
    where p.id = p_photo_id and p.tenant_id = v_s.tenant_id and p.attachment_id is null
      and exists (select 1 from public.booking_requests r where r.tenant_id = p.tenant_id and r.job_id = p.job_id and r.otp_id = v_s.otp_id)
    returning p.tenant_id, p.storage_path
  )
  insert into app.p4_storage_removals (tenant_id, bucket, path)
  select l.tenant_id, 'attachments', l.storage_path from lost l
  on conflict (bucket, path) do nothing;
  return jsonb_build_object('state', case when exists (
    select 1 from booking_private.photos p join public.booking_requests r on r.tenant_id = p.tenant_id and r.job_id = p.job_id and r.otp_id = v_s.otp_id
    where p.id = p_photo_id and p.tenant_id = v_s.tenant_id and p.attachment_id is not null) then 'kept' else 'dropped' end);
end;
$$;
revoke all on function public.booking_photo_start(text, inet, uuid), public.booking_photo_saved(text, uuid, integer), public.booking_photo_dropped(text, uuid) from public, anon, authenticated;
grant execute on function public.booking_photo_start(text, inet, uuid), public.booking_photo_saved(text, uuid, integer), public.booking_photo_dropped(text, uuid) to service_role;
comment on function public.booking_photo_start(text, inet, uuid) is
  'Booking page: may this customer add one more photo to the request they just sent, and where (DL-6420). Server only.';
comment on function public.booking_photo_saved(text, uuid, integer) is
  'Booking page: the photo is stored, so it becomes a file of the order (DL-6420). Server only.';
comment on function public.booking_photo_dropped(text, uuid) is
  'Booking page: the photo did not arrive, so its place is free again (DL-6424). Server only.';

-- A request that is refused (cancelled as a lead, or before any work on it) takes the customer's photos along.
create function app.tg_booking_photos_refused() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if not coalesce(old.is_pending_lead, false)
     and old.stage_id is distinct from app.jobs_tag_stage(old.tenant_id, old.workspace_id, 'new') then
    return null;
  end if;
  with gone as (
    update public.attachments a set file_name = null, erased_at = now()
    from booking_private.photos p
    where p.tenant_id = new.tenant_id and p.job_id = new.id and p.attachment_id = a.id
      and a.tenant_id = p.tenant_id and a.erased_at is null
    returning a.id, a.customer_id, a.storage_path
  )
  insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
  select new.tenant_id, g.id, g.customer_id, g.storage_path, null from gone g
  on conflict (bucket, storage_path) do nothing;
  return null;
end;
$$;
revoke all on function app.tg_booking_photos_refused() from public, anon, authenticated;
create trigger jobs_booking_photos_refused after update of cancelled_at on public.jobs
  for each row when (new.order_source = 'booking_link' and old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_booking_photos_refused();

-- A photo that never arrived in full is deleted from the store after an hour, by the run that deletes files.
select pg_temp.swap('app.run_booking_cleanup()', '  delete from booking_private.sessions s where s.expires_at < now() - interval ''1 day'';',
  '  delete from booking_private.sessions s where s.expires_at < now() - interval ''1 day'';
  with lost as (
    delete from booking_private.photos p where p.attachment_id is null and p.created_at < now() - interval ''1 hour''
    returning p.tenant_id, p.storage_path
  )
  insert into app.p4_storage_removals (tenant_id, bucket, path)
  select l.tenant_id, ''attachments'', l.storage_path from lost l
  on conflict (bucket, path) do nothing;');

-- The switch: on the settings screen, in its save, and on the public page.
select pg_temp.swap('app.booking_save_link(jsonb)', 'daily_limit_per_mobile = v_limit
', 'daily_limit_per_mobile = v_limit,
      is_photo_on = coalesce((p ->> ''photos_on'')::boolean, is_photo_on)
');
select pg_temp.swap('public.booking_settings()', '''daily_limit_per_mobile'', l.daily_limit_per_mobile)', '''daily_limit_per_mobile'', l.daily_limit_per_mobile,
                                           ''photos_on'', l.is_photo_on)');
select pg_temp.swap('app.booking_public_view(public.booking_links)', '    ''booking_ahead_days'', p_link.booking_ahead_days,
', '    ''booking_ahead_days'', p_link.booking_ahead_days,
    ''photos'', p_link.is_photo_on,
');

-- The staff's own files: a photo from the customer is not the file the work asks for, takes none of its places, and
-- can be removed also when the work needs a file.
create function app.is_customer_photo(p_tenant_id uuid, p_attachment_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$ select exists (select 1 from booking_private.photos p where p.tenant_id = p_tenant_id and p.attachment_id = p_attachment_id) $$;
revoke all on function app.is_customer_photo(uuid, uuid) from public, anon, authenticated;
select pg_temp.swap('app.order_upload_count(uuid, uuid)', 'and a.purpose = ''order_upload''
', 'and a.purpose = ''order_upload''
    and not app.is_customer_photo(a.tenant_id, a.id)
');
select pg_temp.swap('app.add_order_upload(uuid, text, text, text, integer)', 'and a.purpose = ''order_upload''
        and a.deleted_at is null', 'and a.purpose = ''order_upload''
        and not app.is_customer_photo(a.tenant_id, a.id) and a.deleted_at is null');
select pg_temp.swap('app.remove_order_upload(uuid, text)', '  if v_stored then', '  if v_stored and not app.is_customer_photo(v_file.tenant_id, v_file.id) then');

-- The order page lists the files an order has, also where its work asks for none; then none is added there.
select pg_temp.swap('public.order_uploads(uuid)', '  v_me    uuid := app.current_staff_id();', '  v_me    uuid := app.current_staff_id();
  v_off   boolean := false;');
select pg_temp.swap('public.order_uploads(uuid)', '  if v_rule.id is null or not v_rule.is_on then
    return jsonb_build_object(''is_on'', false);
  end if;', '  if v_rule.id is null or not v_rule.is_on then
    if not exists (select 1 from public.attachments a where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id
                   and a.purpose = ''order_upload'' and a.deleted_at is null and a.erased_at is null) then
      return jsonb_build_object(''is_on'', false);
    end if;
    v_rule.is_mandatory := false;
    v_rule.file_kind := coalesce(v_rule.file_kind, ''photo'');
    v_rule.instruction := null;
    v_rule.max_files := coalesce(v_rule.max_files, 3);
    v_rule.max_file_mb := coalesce(v_rule.max_file_mb, 5);
    v_off := true;
  end if;');
select pg_temp.swap('public.order_uploads(uuid)', '               ''is_stored'',', '               ''from_customer'', app.is_customer_photo(a.tenant_id, a.id),
               ''is_stored'',');
select pg_temp.swap('public.order_uploads(uuid)', '''can_add'', v_edit,', '''can_add'', v_edit and not v_off,');

drop function pg_temp.swap(regprocedure, text, text);
