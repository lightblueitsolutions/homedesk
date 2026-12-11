-- Standard v4.1 step 11 (section 1.6): public link codes.
-- Decisions DL-2500 to DL-2506; Tier C cards TC-P9M11-01 and TC-P9M11-02 (docs/tier-c/p9-m11-link-tokens.md).
--
--   1. Tracking links (/t/...) and rating links (/r/...) are now made from 32 random bytes (a
--      43-character code) instead of 24 (32 characters). Only the SHA-256 hash is kept, as before.
--      Links already sent keep working until they expire (12 hours tracking, 7 days rating): the
--      pages look a code up by its hash, whatever its length (DL-2500).
--   2. The booking link code (/b/...) is no longer kept readable. Only its SHA-256 hash is stored.
--      Staff see the code once, when the link is made or when they make a new one, and copy it
--      then. "Make a new link" stops the old one at once, as before (DL-2501, DL-2502).
--      Codes already shared keep working: their hash is stored from the readable code, which is
--      then removed (DL-2503).
--   3. A paused company's links still answer not_found (DL-1521 unchanged, DL-2504).

-- ===========================================================================
-- 1. Tracking link: 32 random bytes. Same as 20261123010300 except the code line.
-- ===========================================================================

create or replace function app.field_issue_tracking_link(p_job_id uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_settings public.tenant_settings;
  v_token    text;
  v_customer public.customers;
  v_branch   public.branches;
  v_template text;
  v_staff    public.staff_profiles;
  v_vehicle  text;
  v_cc       text;
  v_now      timestamp;
begin
  v_job := app.jobs_load(p_job_id);
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not (app.field_can_dispatch(v_job) or (app.field_on_team(v_job) and v_settings.is_contact_sharing_on)) then
    perform app.jobs_fail('not_allowed', 'You cannot send the tracking link for this job.', '42501');
  end if;
  if v_job.external_driver_id is not null then
    perform app.jobs_fail('external_driver', 'Orders with an external driver have no tracking link.');
  end if;
  if not app.field_link_allowed(v_job) then
    perform app.jobs_fail('link_not_ready', 'The link is ready once this order is dispatched on its own or started.');
  end if;

  update public.tracking_links set revoked_at = now(), revoked_by = app.current_staff_id()
  where tenant_id = v_job.tenant_id and job_id = v_job.id and revoked_at is null;
  -- 32 random bytes: a 43-character code (standard v4.1 section 1.6, DL-2500).
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '12 hours');

  select * into v_customer from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select * into v_staff from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = app.field_tracked_staff(v_job);
  select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  select t.message_text into v_template from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'dispatched_tracking' and t.is_active;
  v_cc := regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g');
  v_now := now() at time zone v_settings.time_zone;

  return jsonb_build_object(
    'token', v_token,
    'whatsapp_number', case when v_customer.mobile is not null then v_cc || v_customer.mobile end,
    'message', case when v_template is null then null else
      replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(v_template,
        '{customer name}', coalesce(v_customer.name, '')),
        '{customer label}', v_settings.customer_label_singular),
        '{job number}', v_job.job_number),
        '{staff name}', coalesce(v_staff.full_name, '')),
        '{driver name}', coalesce(v_staff.full_name, '')),
        -- The driver's own number only when the company shares contacts; otherwise the branch's.
        '{driver phone}', coalesce(case when v_settings.is_contact_sharing_on then v_staff.mobile end, v_branch.phone, '')),
        '{vehicle number}', coalesce(v_vehicle, '')),
        '{branch trade name}', v_branch.trade_name),
        '{branch phone}', coalesce(v_branch.phone, '')),
        '{workspace}', (select w.display_name from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id)),
        '{date}', to_char(v_now, 'FMDD Mon YYYY')),
        '{time}', to_char(v_now, 'FMHH12:MI AM'))
    end);
end;
$$;

-- ===========================================================================
-- 2. Rating link: 32 random bytes. Same as 20261123200100 except the code lines.
-- ===========================================================================

create or replace function app.msg_issue_rating_link(p_job public.jobs) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_token text;
begin
  if not coalesce((select ts.is_rating_request_sent from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id), false) then
    perform app.jobs_fail('ratings_off', 'Rating requests are switched off for this company.');
  end if;
  if p_job.completed_at is null then
    perform app.jobs_fail('rating_not_ready', 'A rating link can be sent once the job is Completed.');
  end if;
  if exists (select 1 from public.ratings r where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id) then
    perform app.jobs_fail('already_rated', 'This customer has already rated this job.');
  end if;
  update public.rating_links set revoked_at = now()
  where tenant_id = p_job.tenant_id and job_id = p_job.id and used_at is null and revoked_at is null;
  -- 32 random bytes: a 43-character code (standard v4.1 section 1.6, DL-2500).
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (p_job.tenant_id, p_job.id, p_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '7 days');
  return v_token;
end;
$$;

-- ===========================================================================
-- 3. Booking link: only the hash of the code is kept.
-- ===========================================================================

alter table public.booking_links add column link_code_hash bytea, add column code_made_at timestamptz;

comment on column public.booking_links.link_code_hash is
  'SHA-256 of the public link code. The code itself is shown to staff once and never stored (DL-2501).';
comment on column public.booking_links.code_made_at is
  'When the current code was made. Empty for codes made before 11 Dec 2026 (DL-2503).';

-- Codes already shared keep working (DL-2503). This is a storage change, not a staff action, so
-- it is not written to the activity log and does not move updated_at.
-- booking_links_ids is off too: only the hash changes, and a re-check of workspace_ids must not stop
-- the change (review N1).
alter table public.booking_links disable trigger booking_links_activity, disable trigger booking_links_row_defaults,
  disable trigger booking_links_ids;
update public.booking_links set link_code_hash = extensions.digest(link_code, 'sha256');
alter table public.booking_links enable trigger booking_links_activity, enable trigger booking_links_row_defaults,
  enable trigger booking_links_ids;

alter table public.booking_links
  alter column link_code_hash set not null,
  add constraint booking_links_link_code_hash_check check (octet_length(link_code_hash) = 32),
  add constraint booking_links_link_code_hash_key unique (link_code_hash);
alter table public.booking_links drop column link_code;

-- The activity log hides the hash, as it hid the code.
drop trigger booking_links_activity on public.booking_links;
create trigger booking_links_activity after insert or update on public.booking_links
  for each row execute function app.tg_activity_log('jobs.booking_link', 'link_code_hash');

-- Signed-in staff may read their branches' links (policy booking_links_select), but never the hash.
revoke select on public.booking_links from authenticated;
grant select (id, tenant_id, branch_id, is_on, workspace_ids, booking_ahead_days, daily_limit_per_mobile, code_made_at,
              created_at, created_by, updated_at)
  on public.booking_links to authenticated;

-- Same as 20261202800200 except the look-up is by hash.
create or replace function app.booking_link_for(p_code text, p_ip inet) returns public.booking_links
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link public.booking_links;
begin
  if app.booking_ip_blocked(p_ip) then
    return null;
  end if;
  if p_code is not null and p_code ~ '^[A-Za-z0-9_-]{16,64}$' then
    select * into v_link from public.booking_links l where l.link_code_hash = extensions.digest(p_code, 'sha256');
  end if;
  if v_link.id is null then
    perform app.booking_note('miss', p_ip, null);
    return v_link;
  end if;
  if app.tenant_paused(v_link.tenant_id) then
    return null;
  end if;
  return v_link;
end;
$$;

-- Checks "Manage settings" for a branch the person can see; returns the branch's link. The first
-- time, the link is made (off) with a new code, and that code is returned in new_code: the only
-- time it is ever available. Otherwise new_code is empty.
drop function app.booking_branch_link(uuid);
create function app.booking_branch_link(p_branch_id uuid, out link public.booking_links, out new_code text)
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_code   text := app.booking_new_code();
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('access.manage_settings') then
    perform app.booking_fail('not_allowed', 'You cannot change settings.', '42501');
  end if;
  if p_branch_id is null or not app.can_see_branch(p_branch_id)
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = p_branch_id) then
    perform app.booking_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  insert into public.booking_links (tenant_id, branch_id, link_code_hash, code_made_at, created_by)
  values (v_caller.tenant_id, p_branch_id, extensions.digest(v_code, 'sha256'), now(), v_caller.staff_id)
  on conflict (tenant_id, branch_id) do nothing
  returning id into v_id;
  select * into link from public.booking_links l where l.tenant_id = v_caller.tenant_id and l.branch_id = p_branch_id
  for update;
  new_code := case when v_id is not null then v_code end;
end;
$$;

-- Saving the branch's link settings. link_code is in the answer only when this save made the link.
create or replace function app.booking_save_link(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_made  record := app.booking_branch_link((p ->> 'branch_id')::uuid);
  v_link  public.booking_links := v_made.link;
  v_ws    uuid[];
  v_ahead integer := (p ->> 'booking_ahead_days')::integer;
  v_limit integer := (p ->> 'daily_limit_per_mobile')::integer;
begin
  if jsonb_typeof(p -> 'is_on') <> 'boolean' or jsonb_typeof(coalesce(p -> 'workspace_ids', '[]')) <> 'array'
     or v_ahead is null or v_ahead not between 0 and 90 or v_limit is null or v_limit not between 1 and 20 then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ws from jsonb_array_elements_text(coalesce(p -> 'workspace_ids', '[]')) x;
  update public.booking_links
  set is_on = (p ->> 'is_on')::boolean, workspace_ids = v_ws, booking_ahead_days = v_ahead, daily_limit_per_mobile = v_limit
  where id = v_link.id
  returning * into v_link;
  return jsonb_build_object('branch_id', v_link.branch_id, 'is_on', v_link.is_on, 'link_code', v_made.new_code,
                            'code_made_at', v_link.code_made_at);
end;
$$;

-- A new code: the old link stops working at once (and every session made through it). The new
-- code is returned this once and never again.
create or replace function app.booking_new_link_code(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_made record := app.booking_branch_link((p ->> 'branch_id')::uuid);
  v_link public.booking_links := v_made.link;
  v_code text := coalesce(v_made.new_code, app.booking_new_code());
begin
  if v_made.new_code is not null then
    -- The link was made just now with this code: nothing to replace (review N3).
    return jsonb_build_object('branch_id', v_link.branch_id, 'link_code', v_code, 'code_made_at', v_link.code_made_at);
  end if;
  update public.booking_links set link_code_hash = extensions.digest(v_code, 'sha256'), code_made_at = now()
  where id = v_link.id returning * into v_link;
  delete from booking_private.sessions s where s.tenant_id = v_link.tenant_id and s.booking_link_id = v_link.id;
  return jsonb_build_object('branch_id', v_link.branch_id, 'link_code', v_code, 'code_made_at', v_link.code_made_at);
end;
$$;

revoke execute on function app.booking_branch_link(uuid), app.booking_save_link(jsonb), app.booking_new_link_code(jsonb),
  app.booking_link_for(text, inet)
from public, anon, authenticated;
grant execute on function app.booking_branch_link(uuid), app.booking_save_link(jsonb), app.booking_new_link_code(jsonb),
  app.booking_link_for(text, inet)
to service_role;

-- Same as 20261201300100 except the link shows when its code was made, never the code.
create or replace function public.booking_settings() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_tenant_id() is null or not app.has_permission('access.manage_settings') then null
  else jsonb_build_object(
    'booking_link_on', ts.is_booking_link_on,
    'appointments_on', ts.is_appointments_on,
    'is_owner', coalesce(app.is_owner(), false),
    'branches', coalesce((select jsonb_agg(jsonb_build_object(
        'id', b.id, 'name', b.name, 'trade_name', b.trade_name,
        'link', (select jsonb_build_object('is_on', l.is_on, 'code_made_at', l.code_made_at, 'workspace_ids', l.workspace_ids,
                                           'booking_ahead_days', l.booking_ahead_days,
                                           'daily_limit_per_mobile', l.daily_limit_per_mobile)
                 from public.booking_links l where l.tenant_id = b.tenant_id and l.branch_id = b.id),
        'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', w.id, 'name', w.display_name, 'is_slots_on', a.is_slots_on, 'slot_minutes', a.slot_minutes,
            'jobs_per_slot', a.jobs_per_slot, 'booking_ahead_days', a.booking_ahead_days) order by w.sort_order, w.display_name)
          from public.branch_workspaces bw
          join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
          left join public.appointment_settings a on a.tenant_id = bw.tenant_id and a.branch_id = bw.branch_id and a.workspace_id = w.id
          where bw.tenant_id = b.tenant_id and bw.branch_id = b.id and bw.is_enabled), '[]'::jsonb))
        order by b.name)
      from public.branches b
      where b.tenant_id = ts.tenant_id and b.is_active and app.can_see_branch(b.id)), '[]'::jsonb))
  end
  from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id()
$$;
