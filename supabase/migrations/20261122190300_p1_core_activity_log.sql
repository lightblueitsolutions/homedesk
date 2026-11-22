-- P1 core 4/7: activity log (Phase 1 section 13, Build Brief 3.3). Kept forever; rows can never change.
-- Tier C (schema, activity log cannot be changed: Phase 1 Tier C list item 15).

create table public.activity_log (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  created_at      timestamptz not null default now(),
  -- The staff member who acted (null for super admin or system actions).
  created_by      uuid,
  actor_user_id   uuid,
  actor_kind      text not null check (actor_kind in ('staff', 'super_admin', 'system')),
  -- module.record.verb, e.g. access.staff.updated
  action          text not null check (action ~ '^[a-z_]+\.[a-z_]+\.[a-z_]+$'),
  record_type     text not null check (record_type ~ '^[a-z_]+$'),
  record_id       uuid,
  -- Branch the record belongs to, so branch managers see only their branches' entries.
  branch_id       uuid,
  old_values      jsonb,
  new_values      jsonb,
  ip_address      inet,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict
);

create index activity_log_tenant_time_idx on public.activity_log (tenant_id, created_at desc);
create index activity_log_record_idx on public.activity_log (tenant_id, record_type, record_id);
create index activity_log_actor_idx on public.activity_log (tenant_id, created_by);
create index activity_log_branch_idx on public.activity_log (tenant_id, branch_id);
create index activity_log_action_idx on public.activity_log (tenant_id, action);

comment on table public.activity_log is
  'Who did what, when, from which internet address, with old and new values. Append-only: '
  'the database refuses every update, delete and truncate.';

create trigger activity_log_refuse_update before update or delete on public.activity_log
  for each row execute function app.tg_refuse_change();
create trigger activity_log_refuse_truncate before truncate on public.activity_log
  for each statement execute function app.tg_refuse_change();

-- Internet address of the request (Tier C compliance data). The client controls the first
-- x-forwarded-for entry, so it is never used. Preferred: the edge network's own client address
-- (cf-connecting-ip, which the edge overwrites); otherwise the last x-forwarded-for entry, the one
-- added by the platform's own proxy. Requests that arrive through HomeDesk's server carry the
-- server's address here; server code records the verified visitor address itself.
create or replace function app.request_ip() returns inet
language plpgsql stable
set search_path = ''
as $$
declare
  v_headers jsonb;
  v_raw     text;
  v_parts   text[];
begin
  v_headers := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_raw := nullif(btrim(v_headers ->> 'cf-connecting-ip'), '');
  if v_raw is null then
    v_parts := string_to_array(v_headers ->> 'x-forwarded-for', ',');
    v_raw := nullif(btrim(v_parts[cardinality(v_parts)]), '');
  end if;
  return v_raw::inet;
exception when others then
  return null;
end;
$$;

-- Writes one activity log row. Used by the generic trigger below and by trusted server functions
-- for actions that are not table changes (exports, document views, downloads).
create or replace function app.log_activity(
  p_tenant_id   uuid,
  p_action      text,
  p_record_type text,
  p_record_id   uuid,
  p_branch_id   uuid,
  p_old_values  jsonb,
  p_new_values  jsonb
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
  v_user_id  uuid := auth.uid();
  v_kind     text;
begin
  v_kind := case
    when v_staff_id is not null then 'staff'
    when app.is_super_admin() then 'super_admin'
    else 'system'
  end;
  insert into public.activity_log
    (tenant_id, created_by, actor_user_id, actor_kind, action, record_type, record_id, branch_id,
     old_values, new_values, ip_address)
  values
    (p_tenant_id,
     -- A staff member of another tenant is never recorded as actor on this tenant's row.
     case when v_kind = 'staff' and app.current_tenant_id() = p_tenant_id then v_staff_id end,
     v_user_id, v_kind, p_action, p_record_type, p_record_id, p_branch_id,
     p_old_values, p_new_values, app.request_ip());
end;
$$;

comment on function app.log_activity(uuid, text, text, uuid, uuid, jsonb, jsonb) is
  'Appends an activity log row for the signed-in user. Server-side only.';

-- Generic after-insert/update trigger. tg_argv[0] = '<module>.<record>' (e.g. access.staff).
-- tg_argv[1] (optional) = comma-separated columns whose values are never written to the log:
-- a change to them is still logged, with the value shown as [hidden].
-- Logs only the columns that changed; updated_at alone is not a change.
create or replace function app.tg_activity_log() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new     jsonb := to_jsonb(new);
  v_old     jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) end;
  v_changed_old jsonb := '{}';
  v_changed_new jsonb := '{}';
  v_key     text;
  v_branch  uuid;
  v_hidden  text[] := coalesce(string_to_array(tg_argv[1], ','), '{}');
begin
  if tg_op = 'UPDATE' then
    for v_key in select jsonb_object_keys(v_new) loop
      if v_key not in ('updated_at') and (v_new -> v_key) is distinct from (v_old -> v_key) then
        v_changed_old := v_changed_old || jsonb_build_object(v_key, v_old -> v_key);
        v_changed_new := v_changed_new || jsonb_build_object(v_key, v_new -> v_key);
      end if;
    end loop;
    if v_changed_new = '{}' then
      return null;
    end if;
  else
    v_changed_new := v_new - 'created_at' - 'updated_at';
    v_changed_old := null;
  end if;

  foreach v_key in array v_hidden loop
    if v_changed_new ? v_key then
      v_changed_new := jsonb_set(v_changed_new, array[v_key], to_jsonb('[hidden]'::text));
    end if;
    if v_changed_old ? v_key then
      v_changed_old := jsonb_set(v_changed_old, array[v_key], to_jsonb('[hidden]'::text));
    end if;
  end loop;

  v_branch := case
    when tg_table_name = 'branches' then (v_new ->> 'id')::uuid
    else (v_new ->> 'branch_id')::uuid
  end;

  perform app.log_activity(
    (v_new ->> 'tenant_id')::uuid,
    tg_argv[0] || case tg_op when 'INSERT' then '.created' else '.updated' end,
    tg_table_name,
    coalesce((v_new ->> 'id')::uuid, (v_new ->> 'tenant_id')::uuid),
    v_branch,
    v_changed_old,
    v_changed_new);
  return null;
end;
$$;

comment on function app.tg_activity_log() is 'After insert/update: writes the change to the activity log.';

create trigger tenants_activity           after insert or update on public.tenants           for each row execute function app.tg_activity_log('platform.tenant', 'organisation_id');
create trigger tenant_settings_activity   after insert or update on public.tenant_settings   for each row execute function app.tg_activity_log('platform.tenant_settings');
create trigger roles_activity             after insert or update on public.roles             for each row execute function app.tg_activity_log('access.role');
create trigger role_permissions_activity  after insert or update on public.role_permissions  for each row execute function app.tg_activity_log('access.role_permission');
create trigger workspaces_activity        after insert or update on public.workspaces        for each row execute function app.tg_activity_log('jobs.workspace');
create trigger branches_activity          after insert or update on public.branches          for each row execute function app.tg_activity_log('access.branch');
create trigger staff_profiles_activity    after insert or update on public.staff_profiles    for each row execute function app.tg_activity_log('access.staff', 'email,mobile');
create trigger branch_workspaces_activity after insert or update on public.branch_workspaces for each row execute function app.tg_activity_log('access.branch_workspace');
create trigger branch_managers_activity   after insert or update on public.branch_managers   for each row execute function app.tg_activity_log('access.branch_manager');
create trigger staff_branches_activity    after insert or update on public.staff_branches    for each row execute function app.tg_activity_log('access.staff_branch');
