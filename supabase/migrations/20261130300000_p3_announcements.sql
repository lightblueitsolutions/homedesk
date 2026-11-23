-- Phase 3 step 13: announcements (Phase 3 section 11). Not Tier C by the plan: no money, login,
-- permission or compliance data. The tables, their permission key, read rules and database rules were
-- made by step 1 (announcements, announcement_reads, messaging.send_announcements). Decisions
-- DL-966 to DL-972.
--
-- This step adds, and only logic over those two tables:
--   1. app.ann_recipients(...)        who an announcement is addressed to (server side)
--   2. public.announcements_action()  the server-only door: send, withdraw, read, acknowledge
--   3. public.announcements_for_me()  what is addressed to the signed-in person (banner and list)
--   4. public.announcements_sent()    what the sender may follow, with counts
--   5. public.announcements_readers() who has read and acknowledged one announcement
--   6. public.announcements_audience() the branches and roles the sender may address
--   7. public.announcements_release_due() server only: the bell notices of announcements whose
--      start time has come
--
-- Nothing here changes the Phase 3 tables: no column is added.

-- ---------------------------------------------------------------------------
-- 1. Who an announcement is addressed to
-- ---------------------------------------------------------------------------

-- Active staff of the company whose role is in the role list (empty list = every role) and who work
-- at one of the branches (empty list = every branch). "Work at" follows the same rule as what a
-- person may see (app.visible_branch_ids): the Owner and roles with "See all branches", branches
-- they are assigned to, and branches they manage or whose parent branch they manage.
create or replace function app.ann_recipients(p_tenant_id uuid, p_branch_ids uuid[], p_role_ids uuid[])
returns table (staff_id uuid)
language sql stable security definer
set search_path = ''
as $$
  select sp.id
  from public.staff_profiles sp
  join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active'
    and (cardinality(coalesce(p_role_ids, '{}')) = 0 or sp.role_id = any (p_role_ids))
    and (cardinality(coalesce(p_branch_ids, '{}')) = 0
         or (r.is_built_in and r.base_key = 'owner')
         or exists (select 1 from public.role_permissions rp
                    where rp.tenant_id = sp.tenant_id and rp.role_id = r.id and r.is_active
                      and rp.permission_key = 'access.all_branches' and rp.is_granted)
         or exists (select 1 from public.staff_branches sb
                    where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id and sb.is_active
                      and sb.branch_id = any (p_branch_ids))
         or exists (select 1 from public.branch_managers bm
                    join public.branches b on b.tenant_id = bm.tenant_id and b.id = any (p_branch_ids)
                    where bm.tenant_id = sp.tenant_id and bm.staff_id = sp.id and bm.is_active
                      and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)))
$$;

comment on function app.ann_recipients(uuid, uuid[], uuid[]) is
  'Active staff an announcement is addressed to. Server side only.';

-- Is an announcement with these lists addressed to the signed-in person? The same test as the read
-- rule of the table.
create or replace function app.ann_is_for_me(p_branch_ids uuid[], p_role_ids uuid[]) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (cardinality(p_branch_ids) = 0 or p_branch_ids && (select app.visible_branch_ids())::uuid[])
     and (cardinality(p_role_ids) = 0 or (select app.current_role_id()) = any (p_role_ids))
$$;

-- The bell notices of one announcement for everyone it is addressed to except its sender.
create or replace function app.ann_notify(p_announcement_id uuid) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
  v_r uuid;
  v_n integer := 0;
begin
  select * into v_a from public.announcements a where a.id = p_announcement_id;
  if v_a.id is null then
    return 0;
  end if;
  for v_r in select staff_id from app.ann_recipients(v_a.tenant_id, v_a.branch_ids, v_a.role_ids) loop
    if v_r is distinct from v_a.created_by then
      perform app.notify(v_a.tenant_id, v_r, 'messaging.announcement', jsonb_build_object('title', v_a.title),
                         'announcements', v_a.id, '/announcements');
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end;
$$;

revoke execute on function app.ann_recipients(uuid, uuid[], uuid[]), app.ann_is_for_me(uuid[], uuid[]),
  app.ann_notify(uuid) from public, anon, authenticated;
grant execute on function app.ann_recipients(uuid, uuid[], uuid[]), app.ann_is_for_me(uuid[], uuid[]),
  app.ann_notify(uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 2. The door's actions
-- ---------------------------------------------------------------------------

-- Is this local date-time text ("2026-11-24T09:30") valid? Returns the moment in the company's
-- time zone, or null when the text is blank.
create or replace function app.ann_moment(p_text text, p_zone text) returns timestamptz
language plpgsql stable
set search_path = ''
as $$
begin
  if p_text is null or btrim(p_text) = '' then
    return null;
  end if;
  if btrim(p_text) !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?$' then
    perform app.admin_fail('dates_invalid', 'The date and time are not valid.');
  end if;
  begin
    return (btrim(p_text)::timestamp) at time zone p_zone;
  exception when others then
    perform app.admin_fail('dates_invalid', 'The date and time are not valid.');
  end;
  return null;
end;
$$;

-- Sends an announcement. Owner and roles with "Send announcements". Someone who may not see all
-- branches must pick branches, all of them their own.
create or replace function app.ann_send(p_args jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me       uuid := app.current_staff_id();
  v_tenant   uuid := app.current_tenant_id();
  v_title    text := btrim(coalesce(p_args ->> 'title', ''));
  v_message  text := btrim(coalesce(p_args ->> 'message', ''));
  v_branches uuid[];
  v_roles    uuid[];
  v_ack      boolean;
  v_zone     text;
  v_from     timestamptz;
  v_until    timestamptz;
  v_row      public.announcements;
  v_n        integer := 0;
begin
  if v_me is null or not app.has_permission('messaging.send_announcements') then
    perform app.admin_fail('not_allowed', 'You may not send announcements.', '42501');
  end if;
  if char_length(v_title) not between 1 and 120 or char_length(v_message) not between 1 and 4000 then
    perform app.admin_fail('value_invalid', 'Add a title and a message.', '22023');
  end if;
  if jsonb_typeof(p_args -> 'must_acknowledge') is distinct from 'boolean' then
    perform app.admin_fail('value_invalid', 'Must acknowledge is on or off.', '22023');
  end if;
  v_ack := (p_args ->> 'must_acknowledge')::boolean;

  select coalesce(array_agg(distinct x), '{}') into v_branches
  from unnest(app.admin_uuid_list(p_args -> 'branch_ids')) x;
  select coalesce(array_agg(distinct x), '{}') into v_roles
  from unnest(app.admin_uuid_list(p_args -> 'role_ids')) x;
  if cardinality(v_branches) > 100 or cardinality(v_roles) > 100 then
    perform app.admin_fail('audience_invalid', 'Too many branches or roles.');
  end if;
  if (select count(*) from public.branches b where b.tenant_id = v_tenant and b.id = any (v_branches)) <> cardinality(v_branches)
     or (select count(*) from public.roles r where r.tenant_id = v_tenant and r.id = any (v_roles)) <> cardinality(v_roles) then
    perform app.admin_fail('audience_invalid', 'Pick branches and roles of your company.');
  end if;
  -- Without "See all branches" the announcement goes to the person's own branches only.
  if not app.has_permission('access.all_branches')
     and (cardinality(v_branches) = 0 or not v_branches <@ (select app.visible_branch_ids())::uuid[]) then
    perform app.admin_fail('branch_not_allowed', 'Pick the branches you work in.', '42501');
  end if;

  select coalesce(ts.time_zone, 'Asia/Kolkata') into v_zone from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_zone := coalesce(v_zone, 'Asia/Kolkata');
  v_from := coalesce(app.ann_moment(p_args ->> 'show_from', v_zone), now());
  v_until := coalesce(app.ann_moment(p_args ->> 'show_until', v_zone), v_from + interval '7 days');
  if v_until <= v_from or v_until <= now() or v_until > v_from + interval '366 days' then
    perform app.admin_fail('dates_invalid', 'The end must be after the start, and still to come.');
  end if;

  -- A second tap on Send: the same words from the same person within two minutes is the same one.
  select * into v_row from public.announcements a
  where a.tenant_id = v_tenant and a.created_by = v_me and a.title = v_title and a.message = v_message
    and a.branch_ids = v_branches and a.role_ids = v_roles and a.withdrawn_at is null
    and a.created_at > now() - interval '2 minutes'
  order by a.created_at desc limit 1;
  if v_row.id is not null then
    return jsonb_build_object('id', v_row.id, 'repeat', true, 'notified', 0);
  end if;

  insert into public.announcements (tenant_id, title, message, branch_ids, role_ids, must_acknowledge, show_from, show_until, created_by)
  values (v_tenant, v_title, v_message, v_branches, v_roles, v_ack, v_from, v_until, v_me)
  returning * into v_row;

  -- The bell goes out now when it is showing now; a later start is released when its time comes.
  if v_from <= now() + interval '1 minute' then
    v_n := app.ann_notify(v_row.id);
  end if;
  return jsonb_build_object('id', v_row.id, 'repeat', false, 'notified', v_n);
end;
$$;

-- Takes an announcement down. Its sender, or the Owner. Everyone's copy disappears; the read list
-- stays.
create or replace function app.ann_withdraw(p_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
begin
  select * into v_a from public.announcements a where a.id = p_id and a.tenant_id = app.current_tenant_id();
  if v_a.id is null then
    perform app.admin_fail('not_found', 'Announcement not found.', 'P0002');
  end if;
  if not (v_a.created_by = app.current_staff_id() or app.is_owner()) then
    perform app.admin_fail('not_allowed', 'Only its sender or the Owner can take an announcement down.', '42501');
  end if;
  if v_a.withdrawn_at is null then
    update public.announcements set withdrawn_at = now() where id = v_a.id;
  end if;
end;
$$;

-- "I have read this" (acknowledge) or a plain read. Only for announcements addressed to the person
-- and not taken down. A repeat changes nothing: the first receipt stands. An announcement that must
-- be acknowledged only takes an acknowledgement; a plain read of it is ignored.
create or replace function app.ann_receipt(p_id uuid, p_ack boolean) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
  v_me uuid := app.current_staff_id();
begin
  select * into v_a from public.announcements a
  where a.id = p_id and a.tenant_id = app.current_tenant_id() and a.withdrawn_at is null and a.show_from <= now();
  if v_a.id is null or v_me is null or not app.ann_is_for_me(v_a.branch_ids, v_a.role_ids) then
    perform app.admin_fail('not_found', 'Announcement not found.', 'P0002');
  end if;
  if v_a.must_acknowledge and not p_ack then
    return;
  end if;
  insert into public.announcement_reads (tenant_id, announcement_id, staff_id, is_acknowledged, created_by)
  values (v_a.tenant_id, v_a.id, v_me, v_a.must_acknowledge, v_me)
  on conflict (tenant_id, announcement_id, staff_id) do nothing;
end;
$$;

revoke execute on function app.ann_moment(text, text), app.ann_send(jsonb), app.ann_withdraw(uuid),
  app.ann_receipt(uuid, boolean) from public, anon, authenticated;
grant execute on function app.ann_moment(text, text), app.ann_send(jsonb), app.ann_withdraw(uuid),
  app.ann_receipt(uuid, boolean) to service_role;

create or replace function public.announcements_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb := '{}'::jsonb;
  v_id  uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  begin
    v_id := nullif(v ->> 'announcement_id', '')::uuid;
  exception when others then
    perform app.admin_fail('value_invalid', 'Announcement not valid.', '22023');
  end;

  case p_action
    when 'send' then
      v_out := app.ann_send(v);
    when 'withdraw' then
      perform app.ann_withdraw(v_id);
    when 'read' then
      perform app.ann_receipt(v_id, false);
    when 'acknowledge' then
      perform app.ann_receipt(v_id, true);
    else
      perform app.admin_fail('value_invalid', 'Unknown announcement action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.announcements_action(uuid, inet, text, jsonb) is
  'Server only: runs one announcement action as the person of a live session, logging the verified visitor address.';

revoke execute on function public.announcements_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.announcements_action(uuid, inet, text, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- 3. Reads for the screens (run as the signed-in person)
-- ---------------------------------------------------------------------------

-- What is addressed to me: the banner (showing and not yet read) and the list (the last 90 days).
create or replace function public.announcements_for_me() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_me uuid := app.current_staff_id();
begin
  if v_me is null then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(x.j order by x.show_from desc, x.id)
    from (
      select a.id, a.show_from,
             jsonb_build_object(
               'id', a.id, 'title', a.title, 'message', a.message, 'must_acknowledge', a.must_acknowledge,
               'show_from', a.show_from, 'show_until', a.show_until,
               'is_showing', a.show_until > now(),
               'sender', (select sp.full_name from public.staff_profiles sp where sp.tenant_id = a.tenant_id and sp.id = a.created_by),
               'read_at', rd.created_at, 'is_acknowledged', coalesce(rd.is_acknowledged, false)) as j
      from public.announcements a
      left join public.announcement_reads rd
        on rd.tenant_id = a.tenant_id and rd.announcement_id = a.id and rd.staff_id = v_me
      where a.tenant_id = app.current_tenant_id() and a.withdrawn_at is null
        and a.show_from <= now() and a.show_until > now() - interval '90 days'
        and app.ann_is_for_me(a.branch_ids, a.role_ids)
      order by a.show_from desc, a.id
      limit 100) x), '[]'::jsonb);
end;
$$;

comment on function public.announcements_for_me() is
  'Announcements addressed to the signed-in person, newest first, with their own read state.';

-- May the signed-in person follow this announcement (its sender, or anyone who may send)?
create or replace function app.ann_may_follow(p_created_by uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_created_by = (select app.current_staff_id()) or (select app.has_permission('messaging.send_announcements'))
$$;

-- What the sender may follow: their own announcements, or all of the company's for anyone who may
-- send announcements. Counts: the people it is addressed to, those who read it, those who
-- acknowledged it.
create or replace function public.announcements_sent() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if app.current_staff_id() is null then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(x.j order by x.created_at desc, x.id)
    from (
      select a.id, a.created_at,
             jsonb_build_object(
               'id', a.id, 'title', a.title, 'message', a.message, 'must_acknowledge', a.must_acknowledge,
               'show_from', a.show_from, 'show_until', a.show_until, 'withdrawn_at', a.withdrawn_at,
               'created_at', a.created_at,
               'state', case when a.withdrawn_at is not null then 'withdrawn'
                             when a.show_from > now() then 'scheduled'
                             when a.show_until <= now() then 'ended' else 'showing' end,
               'sender', (select sp.full_name from public.staff_profiles sp where sp.tenant_id = a.tenant_id and sp.id = a.created_by),
               'is_mine', a.created_by = app.current_staff_id(),
               'branch_count', cardinality(a.branch_ids), 'role_count', cardinality(a.role_ids),
               'recipients', (select count(*) from app.ann_recipients(a.tenant_id, a.branch_ids, a.role_ids) r
                              where r.staff_id is distinct from a.created_by),
               'read', (select count(*) from public.announcement_reads rd
                        where rd.tenant_id = a.tenant_id and rd.announcement_id = a.id),
               'acknowledged', (select count(*) from public.announcement_reads rd
                                where rd.tenant_id = a.tenant_id and rd.announcement_id = a.id and rd.is_acknowledged)) as j
      from public.announcements a
      where a.tenant_id = app.current_tenant_id() and app.ann_may_follow(a.created_by)
      order by a.created_at desc, a.id
      limit 100) x), '[]'::jsonb);
end;
$$;

-- Who has read one announcement and who has not yet: every person it is addressed to (the sender
-- excluded), with the time of their receipt. For its sender and anyone who may send announcements.
create or replace function public.announcements_readers(p_announcement_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
begin
  select * into v_a from public.announcements a where a.id = p_announcement_id and a.tenant_id = app.current_tenant_id();
  if v_a.id is null or not app.ann_may_follow(v_a.created_by) then
    return null;
  end if;
  return jsonb_build_object(
    'id', v_a.id, 'title', v_a.title, 'must_acknowledge', v_a.must_acknowledge,
    'readers', coalesce((
      select jsonb_agg(jsonb_build_object('name', sp.full_name, 'read_at', rd.created_at,
                                          'is_acknowledged', coalesce(rd.is_acknowledged, false))
                       order by (rd.id is null), sp.full_name, sp.id)
      from app.ann_recipients(v_a.tenant_id, v_a.branch_ids, v_a.role_ids) r
      join public.staff_profiles sp on sp.tenant_id = v_a.tenant_id and sp.id = r.staff_id
      left join public.announcement_reads rd
        on rd.tenant_id = v_a.tenant_id and rd.announcement_id = v_a.id and rd.staff_id = sp.id
      where sp.id is distinct from v_a.created_by), '[]'::jsonb));
end;
$$;

-- The branches and roles the signed-in sender may address. Null for someone who may not send.
create or replace function public.announcements_audience() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_all boolean;
begin
  if app.current_staff_id() is null or not app.has_permission('messaging.send_announcements') then
    return null;
  end if;
  v_all := app.has_permission('access.all_branches');
  return jsonb_build_object(
    'all_branches', v_all,
    'branches', coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name, b.id)
      from public.branches b
      where b.tenant_id = app.current_tenant_id() and b.is_active
        and (v_all or b.id = any ((select app.visible_branch_ids())::uuid[]))), '[]'::jsonb),
    'roles', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name) order by r.name, r.id)
      from public.roles r
      where r.tenant_id = app.current_tenant_id() and r.is_active), '[]'::jsonb));
end;
$$;

revoke execute on function public.announcements_for_me(), public.announcements_sent(),
  public.announcements_readers(uuid), public.announcements_audience(), app.ann_may_follow(uuid)
from public, anon;
grant execute on function public.announcements_for_me(), public.announcements_sent(),
  public.announcements_readers(uuid), public.announcements_audience(), app.ann_may_follow(uuid)
to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Bell notices for announcements whose start time has come
-- ---------------------------------------------------------------------------

-- Server only. Every announcement of the company that is showing now and has no bell notice yet gets
-- one for everyone it is addressed to (the sender excluded). The notice itself is the marker: once
-- one exists the announcement is never released again. Called by the bell's refresh, so a scheduled
-- announcement reaches people within 20 seconds of its start time.
create or replace function public.announcements_release_due(p_tenant_id uuid) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_a public.announcements;
  v_n integer := 0;
begin
  for v_a in
    select a.* from public.announcements a
    where a.tenant_id = p_tenant_id and a.withdrawn_at is null and a.show_from <= now() and a.show_until > now()
      and not exists (select 1 from public.notifications n
                      where n.tenant_id = a.tenant_id and n.record_type = 'announcements' and n.record_id = a.id)
    order by a.show_from
    limit 20
  loop
    -- Two refreshes at once release it once: the second waits, then finds the notices.
    perform pg_advisory_xact_lock(hashtextextended(v_a.id::text, 0));
    if not exists (select 1 from public.notifications n
                   where n.tenant_id = v_a.tenant_id and n.record_type = 'announcements' and n.record_id = v_a.id) then
      v_n := v_n + app.ann_notify(v_a.id);
    end if;
  end loop;
  return v_n;
end;
$$;

revoke execute on function public.announcements_release_due(uuid) from public, anon, authenticated;
grant execute on function public.announcements_release_due(uuid) to service_role;

-- Reading the list of recent announcements for a company's release check is cheap with this index.
create index if not exists announcements_release_idx on public.announcements (tenant_id, show_from)
  where withdrawn_at is null;

-- The release check looks for an announcement's bell notices by announcement.
create index if not exists notifications_announcement_idx on public.notifications (tenant_id, record_id)
  where record_type = 'announcements';
