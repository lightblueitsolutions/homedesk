-- Standard v4.1 step 13: the audit trail (sections 10.2 and 10.3). Cards TC-P9M13-01 to 04.
-- Decisions DL-2920 to DL-2928.
--
-- 1. Every new activity log row keeps the name of the person who acted, as it was then, and the
--    device they used (the session's short device label, never the full browser string).
-- 2. Faster reads per person and per branch (indexes ordered by time).
-- 3. The activity page filters by branch and by module, and a per-person page shows what the
--    person did and what was done to their account.
-- 4. Download of the activity log, only with its own permission, and every download is itself logged.
-- 5. Everyone sees their own sign-in history (time, device, address) in My profile.
--
-- Activity log rows are never changed: old rows keep an empty name and device (DL-2921).

-- ===========================================================================
-- 1. Name snapshot and device
-- ===========================================================================

alter table public.activity_log
  add column actor_display_name text check (char_length(actor_display_name) <= 200),
  add column user_agent text check (char_length(user_agent) <= 200);

comment on column public.activity_log.actor_display_name is
  'The acting person''s name when the row was written (standard 10.2). Filled by the database, never by the caller.';
comment on column public.activity_log.user_agent is
  'The acting session''s short device label, e.g. "Chrome on Windows" (standard 10.2; DL-2920). Filled by the database.';

-- Fills both from the database's own reading of the session, whatever the caller sent. Runs before
-- activity_log_via (triggers fire in name order).
create or replace function app.tg_activity_log_actor() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_session uuid;
begin
  new.actor_display_name := null;
  new.user_agent := null;
  if new.actor_kind = 'staff' and new.created_by is not null then
    select sp.full_name into new.actor_display_name
    from public.staff_profiles sp
    where sp.tenant_id = new.tenant_id and sp.id = new.created_by;
  elsif new.actor_kind = 'super_admin' and new.actor_user_id is not null then
    select pa.full_name into new.actor_display_name
    from public.platform_admins pa
    where pa.user_id = new.actor_user_id;
  end if;
  begin
    v_session := nullif(auth.jwt() ->> 'session_id', '')::uuid;
  exception when others then
    v_session := null;
  end;
  if v_session is not null and new.actor_kind <> 'system' then
    select left(s.device_label, 200) into new.user_agent
    from app_auth.sessions s
    where s.session_id = v_session and s.user_id = new.actor_user_id;
  end if;
  new.actor_display_name := left(new.actor_display_name, 200);
  return new;
end;
$$;

create trigger activity_log_actor before insert on public.activity_log
  for each row execute function app.tg_activity_log_actor();

-- ===========================================================================
-- 2. Indexes: per person and per branch, newest first; "done to this person's account"
-- ===========================================================================

-- The person a log row is about, when it is about a staff account: the staff record itself, or a
-- row of a table that belongs to one person (their branches, managed branches, photo, documents,
-- driver profile). Null otherwise.
create or replace function app.activity_subject_staff(p_record_type text, p_record_id uuid, p_new jsonb, p_old jsonb)
returns uuid
language plpgsql immutable
set search_path = ''
as $$
declare
  v text;
begin
  if p_record_type = 'staff_profiles' then
    return p_record_id;
  end if;
  -- Never change this list in place: the stored column below depends on it (add a new column instead).
  if p_record_type not in ('staff_branches', 'branch_managers', 'staff_photos', 'staff_documents',
                           'driver_profile_assignments') then
    return null;
  end if;
  v := coalesce(p_new ->> 'staff_id', p_old ->> 'staff_id');
  if v ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return v::uuid;
  end if;
  return null;
end;
$$;
comment on function app.activity_subject_staff(text, uuid, jsonb, jsonb) is
  'The staff account an activity log row is about, or null (standard 10.3 per-person trail).';

drop index if exists public.activity_log_actor_idx;
create index activity_log_actor_idx on public.activity_log (tenant_id, created_by, created_at desc, id desc);
drop index if exists public.activity_log_branch_idx;
create index activity_log_branch_idx on public.activity_log (tenant_id, branch_id, created_at desc, id desc);
-- Stored once per row, so the per-person trail can use a plain index under row level security (a
-- function call in the condition would not be used as an index condition there; review B1).
-- Adding it computes the value for existing rows; no row's recorded facts change.
alter table public.activity_log
  add column subject_staff_id uuid
  generated always as (app.activity_subject_staff(record_type, record_id, new_values, old_values)) stored;
comment on column public.activity_log.subject_staff_id is
  'The staff account this row is about, if any (standard 10.3 per-person trail). Computed by the database.';
create index activity_log_subject_idx on public.activity_log (tenant_id, subject_staff_id, created_at desc, id desc)
  where subject_staff_id is not null;

-- ===========================================================================
-- 3. The activity page: branch and module filters, and one person's trail
-- ===========================================================================

drop function if exists public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer);

-- One page of the log as the signed-in person (row level security decides what they see).
--   p_staff_id        rows this person did
--   p_about_staff_id  rows this person did OR rows about their account (the per-person tab)
--   p_branch_id       rows of one branch
--   p_module          the first part of the action (jobs, money, access...)
create or replace function public.activity_log_page(
  p_staff_id uuid default null, p_record_type text default null, p_record_id uuid default null,
  p_action text default null, p_from date default null, p_to date default null,
  p_before timestamptz default null, p_before_id uuid default null, p_limit integer default 50,
  p_branch_id uuid default null, p_module text default null, p_about_staff_id uuid default null
) returns setof public.activity_log
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  v_tz     text;
  v_limit  integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_tenant uuid := (select app.current_tenant_id());
  v_from   timestamptz;
  v_to     timestamptz;
  v_bid    uuid := coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid);
begin
  if p_module is not null and p_module !~ '^[a-z_]{1,40}$' then
    return;
  end if;
  v_tz := coalesce((select ts.time_zone from public.tenant_settings ts where ts.tenant_id = v_tenant), 'UTC');
  v_from := case when p_from is not null then p_from::timestamp at time zone v_tz end;
  v_to := case when p_to is not null then (p_to + 1)::timestamp at time zone v_tz end;

  if p_about_staff_id is null then
    return query
    select l.*
    from public.activity_log l
    where (p_staff_id is null or l.created_by = p_staff_id)
      and (p_record_type is null or l.record_type = p_record_type)
      and (p_record_id is null or l.record_id = p_record_id)
      and (p_action is null or left(l.action, char_length(p_action)) = p_action)
      and (p_module is null or split_part(l.action, '.', 1) = p_module)
      and (p_branch_id is null or l.branch_id = p_branch_id)
      and (v_from is null or l.created_at >= v_from)
      and (v_to is null or l.created_at < v_to)
      and (p_before is null or (l.created_at, l.id) < (p_before, v_bid))
    order by l.created_at desc, l.id desc
    limit v_limit;
    return;
  end if;

  -- The per-person trail: two index-ordered halves, merged (a row in both shows once).
  return query
  select x.*
  from (
    (select l.*
     from public.activity_log l
     where l.tenant_id = v_tenant and l.created_by = p_about_staff_id
       and (p_staff_id is null or l.created_by = p_staff_id)
       and (p_record_type is null or l.record_type = p_record_type)
       and (p_record_id is null or l.record_id = p_record_id)
       and (p_action is null or left(l.action, char_length(p_action)) = p_action)
       and (p_module is null or split_part(l.action, '.', 1) = p_module)
       and (p_branch_id is null or l.branch_id = p_branch_id)
       and (v_from is null or l.created_at >= v_from)
       and (v_to is null or l.created_at < v_to)
       and (p_before is null or (l.created_at, l.id) < (p_before, v_bid))
     order by l.created_at desc, l.id desc
     limit v_limit)
    union
    (select l.*
     from public.activity_log l
     where l.tenant_id = v_tenant
       and l.subject_staff_id = p_about_staff_id
       and (p_staff_id is null or l.created_by = p_staff_id)
       and (p_record_type is null or l.record_type = p_record_type)
       and (p_record_id is null or l.record_id = p_record_id)
       and (p_action is null or left(l.action, char_length(p_action)) = p_action)
       and (p_module is null or split_part(l.action, '.', 1) = p_module)
       and (p_branch_id is null or l.branch_id = p_branch_id)
       and (v_from is null or l.created_at >= v_from)
       and (v_to is null or l.created_at < v_to)
       and (p_before is null or (l.created_at, l.id) < (p_before, v_bid))
     order by l.created_at desc, l.id desc
     limit v_limit)
  ) x
  order by x.created_at desc, x.id desc
  limit v_limit;
end;
$$;
comment on function public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer, uuid, text, uuid) is
  'Activity log screen and per-person trail: one page with filters, as the signed-in person (row level security applies).';

revoke execute on function public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer, uuid, text, uuid)
from public, anon;
grant execute on function public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer, uuid, text, uuid)
to authenticated, service_role;
revoke execute on function app.activity_subject_staff(text, uuid, jsonb, jsonb) from public, anon;
grant execute on function app.activity_subject_staff(text, uuid, jsonb, jsonb) to authenticated, service_role;

-- ===========================================================================
-- 4. Download of the activity log: its own permission, and logged
-- ===========================================================================

insert into public.permission_keys (key, module, sort_order) values
  ('access.export_activity_log', 'access', 405)
on conflict (key) do nothing;

-- Called by the download route (server key) before it reads the rows as the person. Checks the
-- person may download and writes one log row with the filters used. Answers {ok, time_zone}.
create or replace function public.activity_export_begin(p_session_id uuid, p_ip inet, p_filters jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_f      jsonb := coalesce(p_filters, '{}'::jsonb);
  v_keep   jsonb := '{}'::jsonb;
  v_key    text;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_tenant := app.current_tenant_id();
  if v_tenant is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if app.session_is_ai_connector() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if not (app.is_owner() or (app.has_permission('access.view_activity_log')
                              and app.has_permission('access.export_activity_log'))) then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if jsonb_typeof(v_f) <> 'object' then
    raise exception 'Not valid.' using errcode = '22023', hint = 'value_invalid';
  end if;
  -- Only short, known filter values go into the log row.
  foreach v_key in array array['who', 'type', 'record', 'action', 'from', 'to', 'branch', 'module', 'about'] loop
    if jsonb_typeof(v_f -> v_key) = 'string' and char_length(v_f ->> v_key) <= 80 then
      v_keep := v_keep || jsonb_build_object(v_key, v_f ->> v_key);
    end if;
  end loop;
  perform app.log_activity(v_tenant, 'access.activity_log.exported', 'activity_log', null, null, null,
                           jsonb_build_object('filters', v_keep));
  return jsonb_build_object('ok', true,
    'time_zone', coalesce((select ts.time_zone from public.tenant_settings ts where ts.tenant_id = v_tenant), 'UTC'));
end;
$$;
comment on function public.activity_export_begin(uuid, inet, jsonb) is
  'Server only: checks the person may download the activity log and logs the download with its filters (standard 10.1, 10.3).';
revoke execute on function public.activity_export_begin(uuid, inet, jsonb) from public, anon, authenticated;
grant execute on function public.activity_export_begin(uuid, inet, jsonb) to service_role;

-- ===========================================================================
-- 5. My sign-in history
-- ===========================================================================

-- The signed-in person's own sign-ins, newest first: when, from which device and address, and
-- whether that session is still live. Never anyone else's.
create or replace function public.my_sign_ins(p_limit integer default 30)
returns table (started_at timestamptz, last_seen_at timestamptz, ended_at timestamptz, ended_reason text,
               ip_address inet, device_label text, is_current boolean, is_ai_connector boolean)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_user    uuid := app.session_user_id();
  v_session uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid;
begin
  if v_user is null then
    return;
  end if;
  return query
  select s.created_at, s.last_seen_at, s.revoked_at, s.revoked_reason, s.ip_address, s.device_label,
         s.session_id = v_session, coalesce(s.is_ai_connector, false)
  from app_auth.sessions s
  where s.user_id = v_user
  order by s.created_at desc
  limit least(greatest(coalesce(p_limit, 30), 1), 100);
end;
$$;
comment on function public.my_sign_ins(integer) is
  'My profile: the signed-in person''s own sign-in history (standard 10.3).';
revoke execute on function public.my_sign_ins(integer) from public, anon;
grant execute on function public.my_sign_ins(integer) to authenticated, service_role;

create index if not exists sessions_user_time_idx on app_auth.sessions (user_id, created_at desc);

revoke execute on function app.tg_activity_log_actor() from public, anon, authenticated;
