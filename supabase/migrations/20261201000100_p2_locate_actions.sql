-- Customer location by link, 2/2: the first entry's new location kind, the staff door, and the two
-- public functions behind the customer's page. Tier C (compliance data, a public page, permissions).
-- Cards TC-P2M8-01 to 06, decisions DL-1200 to DL-1214.
--
--   * app.jobs_create_entry: unchanged from PR 32 except that "location_link" is an accepted kind.
--   * public.locate_action(session, ip, action, args): server only, acts as the person's live session
--     (same design as jobs_action). Actions:
--       new_link      a link for an order (job_id) or for a first entry not yet saved (branch_id)
--       attach        ties a first-entry link to the orders it was made for, once saved
--       set_point     staff give the point: a pasted Google Maps link or a dropped pin
--       revoke        stops a link working
--       save_settings the Owner's switch, link hours and uses
--   * public.locate_page(code, ip) and public.locate_capture(code, ip, ...): server only, for the
--     customer's page. They check the code's hash, expiry, uses, the company switch and the visitor's
--     wrong-code count, and return only the company's trade name and a state.
--   * app.run_locate_retention(): nightly; erases captured points of links that ended 7 days ago and
--     never reached an order, and old wrong-code records.

-- ---------------------------------------------------------------------------
-- First entry accepts "Location link sent" (DL-1202). Body copied from PR 32; one list changed.
-- ---------------------------------------------------------------------------

create or replace function app.jobs_create_entry(p_entry jsonb, p_quick_button_id uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller       record;
  v_branch       uuid := nullif(p_entry ->> 'branch_id', '')::uuid;
  v_workspaces   uuid[];
  v_ws           public.workspaces;
  v_pending      boolean := coalesce((p_entry ->> 'is_number_pending')::boolean, false);
  v_deferred     boolean := coalesce((p_entry ->> 'is_deferred')::boolean, false);
  v_at_home      boolean := coalesce((p_entry ->> 'is_at_customer_home')::boolean, true);
  v_source       text := coalesce(nullif(p_entry ->> 'order_source', ''), 'phone');
  v_requested    date;
  v_today        date;
  v_needs        text := nullif(btrim(p_entry ->> 'needs_text'), '');
  v_customer     uuid;
  v_address      uuid;
  v_trip         uuid;
  v_job          public.jobs;
  v_jobs         jsonb := '[]';
  v_is_lead      boolean;
  v_watcher      uuid;
  v_dups         jsonb := '[]';
  v_dup_count    integer := 0;
  v_dup_reason   text := left(nullif(btrim(p_entry ->> 'duplicate_reason'), ''), 300);
  v_person       uuid;
  v_loc_kind     text := nullif(p_entry ->> 'location_kind', '');
  v_loc_link     text := nullif(btrim(p_entry ->> 'location_link'), '');
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('jobs.create_first_entry') then
    perform app.jobs_fail('not_allowed', 'You cannot record new requests.', '42501');
  end if;
  if v_branch is null or not app.can_see_branch(v_branch)
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active) then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_workspaces
  from jsonb_array_elements_text(coalesce(p_entry -> 'workspace_ids', '[]')) x;
  if cardinality(v_workspaces) = 0 then
    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  if p_quick_button_id is not null and cardinality(v_workspaces) <> 1 then
    perform app.jobs_fail('workspace_invalid', 'A Quick Entry button belongs to one workspace.');
  end if;

  if v_source not in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other')
     or (v_source = 'quick_entry') <> (p_quick_button_id is not null) then
    perform app.jobs_fail('source_invalid', 'Choose where the request came from.');
  end if;

  v_today := app.tenant_today(v_caller.tenant_id);
  v_requested := coalesce(nullif(p_entry ->> 'requested_on', '')::date, v_today);
  if v_requested < v_today or v_requested > v_today + 14 then
    perform app.jobs_fail('date_invalid', 'The requested date must be today or within 14 days.');
  end if;
  if v_needs is null then
    perform app.jobs_fail('needs_required', 'Write what is needed.');
  end if;
  if v_deferred then
    if nullif(p_entry ->> 'defer_reason', '') is null or nullif(p_entry ->> 'call_back_on', '') is null then
      perform app.jobs_fail('defer_invalid', 'Give the reason and the call-back date.');
    end if;
    if (p_entry ->> 'call_back_on')::date < v_today then
      perform app.jobs_fail('defer_invalid', 'The call-back date cannot be in the past.');
    end if;
  end if;

  v_customer := app.jobs_customer_for_entry(v_caller.tenant_id, p_entry ->> 'mobile', v_pending,
                                            p_entry ->> 'customer_name', v_source);
  v_address := app.jobs_address_for_entry(v_caller.tenant_id, v_customer,
                                          nullif(p_entry ->> 'address_id', '')::uuid, p_entry -> 'new_address');
  -- Who under this number the job is for (DL-320). Nobody named = the number holder.
  if not v_pending then
    v_person := app.jobs_entry_person(v_caller.tenant_id, v_customer, nullif(p_entry ->> 'person_id', '')::uuid,
                                      p_entry ->> 'person_name', p_entry ->> 'person_relation');
  end if;
  -- How the location was shared (DL-321). The first-entry screen always says; when a caller does
  -- not (Quick Entry, older callers), the address decides: its Google Maps link, else typed, else none.
  if v_loc_kind is null then
    select case when a.map_link is not null then 'map_link' else 'typed' end into v_loc_kind
    from public.customer_addresses a where a.tenant_id = v_caller.tenant_id and a.id = v_address;
    v_loc_kind := coalesce(v_loc_kind, case when v_loc_link is not null then 'map_link' else 'none' end);
  end if;
  if v_loc_kind not in ('map_link', 'whatsapp', 'typed', 'none', 'location_link') then
    perform app.jobs_fail('location_required', 'Say how the location was shared.');
  end if;
  if v_loc_kind = 'map_link' then
    if v_loc_link is null and v_address is not null then
      select a.map_link into v_loc_link from public.customer_addresses a
      where a.tenant_id = v_caller.tenant_id and a.id = v_address;
    end if;
    if v_loc_link is null or char_length(v_loc_link) > 2000 or not app.is_map_link(v_loc_link) then
      perform app.jobs_fail('location_link_invalid', 'Paste a Google Maps link.');
    end if;
    -- An address that had no link keeps this one for next time.
    if v_address is not null then
      update public.customer_addresses a set map_link = v_loc_link
      where a.tenant_id = v_caller.tenant_id and a.id = v_address and a.map_link is null;
    end if;
  else
    v_loc_link := null;
  end if;

  -- Duplicate guard (Phase 1 sections 6.4, 7.3): an open job of this customer in the same workspace
  -- from the last 24 hours. The screen shows the jobs and may send the entry again with a reason.
  -- R3: one save at a time per customer, so two identical entries at the same moment cannot both
  -- pass. R2: the warning names only the jobs this person may open.
  if not v_pending then
    perform pg_advisory_xact_lock(hashtextextended('homedesk.jobs.entry:' || v_caller.tenant_id || ':' || v_customer, 0));
    select count(*),
           coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.created_at)
                      filter (where app.can_see_job(j.branch_id, j.id)), '[]')
    into v_dup_count, v_dups
    from public.jobs j
    where j.tenant_id = v_caller.tenant_id and j.customer_id = v_customer and j.workspace_id = any (v_workspaces)
      and j.completed_at is null and j.cancelled_at is null and j.created_at > now() - interval '24 hours';
    if v_dup_count > 0 and v_dup_reason is null then
      raise exception 'This customer already has an open job here from the last 24 hours.'
        using errcode = '23514', hint = 'duplicate_open_job', detail = v_dups::text;
    end if;
  end if;

  if cardinality(v_workspaces) > 1 then
    insert into public.trips (tenant_id, branch_id, created_by) values (v_caller.tenant_id, v_branch, v_caller.staff_id)
    returning id into v_trip;
  end if;

  for v_ws in
    select w.* from public.workspaces w
    where w.tenant_id = v_caller.tenant_id and w.id = any (v_workspaces)
    order by w.sort_order, w.display_name
  loop
    if not v_ws.is_active
       or not exists (select 1 from public.branch_workspaces bw
                      where bw.tenant_id = v_ws.tenant_id and bw.branch_id = v_branch
                        and bw.workspace_id = v_ws.id and bw.is_enabled) then
      perform app.jobs_fail('workspace_invalid', 'This branch does not offer that workspace.');
    end if;
    -- Product delivery, and a service at the customer's home, need an address (Phase 1 7.2).
    -- Quick Entry asks only for the mobile; the job sheet fills the rest.
    if p_quick_button_id is null and v_address is null
       and (v_ws.workspace_type = 'product_delivery' or v_at_home) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;
    if p_quick_button_id is null and v_loc_kind = 'none'
       and (v_ws.workspace_type = 'product_delivery' or v_at_home) then
      perform app.jobs_fail('location_required', 'Say how the location was shared.');
    end if;

    v_is_lead := v_ws.is_pending_leads_on and not v_deferred;

    insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, address_id,
                             is_at_customer_home, is_number_pending, order_source, quick_entry_button_id,
                             requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                             is_deferred, defer_reason, defer_reason_text, defer_offer, call_back_on,
                             first_entry_by, created_by, person_id, location_kind, location_link)
    values (v_caller.tenant_id, v_branch, v_ws.id, v_trip, app.jobs_next_number(v_caller.tenant_id, v_ws.id),
            v_customer, v_address, v_ws.workspace_type = 'product_delivery' or v_at_home, v_pending, v_source,
            p_quick_button_id, v_requested, nullif(btrim(p_entry ->> 'requested_window'), ''), v_needs,
            v_is_lead, case when v_is_lead then null else app.jobs_tag_stage(v_caller.tenant_id, v_ws.id, 'new') end,
            v_deferred,
            case when v_deferred then p_entry ->> 'defer_reason' end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_reason_text'), '') end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_offer'), '') end,
            case when v_deferred then (p_entry ->> 'call_back_on')::date end,
            v_caller.staff_id, v_caller.staff_id, v_person, v_loc_kind, v_loc_link)
    returning * into v_job;

    perform app.jobs_history(v_job, case when v_is_lead then 'pending_entered' else 'entered' end, null, v_job.stage_id,
                             case when v_dup_count > 0 then 'duplicate_continued' end,
                             case when v_dup_count > 0 then v_dup_reason end);

    -- Ibrahim: a notification whenever a pending lead is waiting; otherwise "New job in queue".
    for v_watcher in select * from app.job_queue_watchers(v_caller.tenant_id, v_branch) loop
      if v_watcher <> v_caller.staff_id and not v_deferred then
        perform app.notify(v_caller.tenant_id, v_watcher,
                           case when v_is_lead then 'jobs.pending_lead_waiting' else 'jobs.new_job' end,
                           jsonb_build_object('job_number', v_job.job_number, 'workspace', v_ws.display_name),
                           'jobs', v_job.id, '/jobs/' || v_job.id);
      end if;
    end loop;

    v_jobs := v_jobs || jsonb_build_object('id', v_job.id, 'job_number', v_job.job_number,
                                           'workspace_id', v_ws.id, 'is_pending_lead', v_is_lead);
  end loop;

  -- Trusted code keeps the customer's "last job" date (T5 note).
  update public.customers set last_job_at = now() where tenant_id = v_caller.tenant_id and id = v_customer;

  return jsonb_build_object('customer_id', v_customer, 'trip_id', v_trip, 'jobs', v_jobs);
end;
$$;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- A random link code: 32 random bytes, URL-safe, 43 characters (256 bits; guessing is not practical).
create or replace function app.locate_new_code() returns text
language sql volatile
set search_path = ''
as $$
  select rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=')
$$;

-- Gives an address a new point and keeps the history row. Runs inside the reviewed door and public
-- capture only. p_by is the staff member (null when the customer's phone gave it).
create or replace function app.locate_apply(p_tenant_id uuid, p_address_id uuid, p_job_id uuid, p_branch_id uuid,
                                            p_request_id uuid, p_source text, p_latitude numeric,
                                            p_longitude numeric, p_accuracy integer, p_by uuid)
returns boolean
language plpgsql
set search_path = ''
as $$
declare
  v_addr public.customer_addresses;
begin
  select * into v_addr from public.customer_addresses a
  where a.tenant_id = p_tenant_id and a.id = p_address_id
  for update;
  if v_addr.id is null or v_addr.erased_at is not null then
    return false;
  end if;
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses a
  set latitude = round(p_latitude, 6), longitude = round(p_longitude, 6),
      location_source = case when p_source in ('customer_link', 'map_link') then p_source else 'pin' end
  where a.tenant_id = p_tenant_id and a.id = p_address_id;
  perform set_config('app.locate_point', '', true);
  insert into public.location_changes (tenant_id, branch_id, address_id, customer_id, job_id, request_id, source,
                                       latitude, longitude, accuracy_m, previous_latitude, previous_longitude,
                                       changed_by, created_by)
  values (p_tenant_id, p_branch_id, p_address_id, v_addr.customer_id, p_job_id, p_request_id, p_source,
          round(p_latitude, 6), round(p_longitude, 6), p_accuracy, v_addr.latitude, v_addr.longitude, p_by, p_by);
  return true;
end;
$$;

comment on function app.locate_apply(uuid, uuid, uuid, uuid, uuid, text, numeric, numeric, integer, uuid) is
  'Sets an address''s point (customer link or staff pin) and appends the history row. Door and public capture only.';

-- A latitude/longitude pair from the screen: numbers in range, else null.
create or replace function app.locate_point_from(p jsonb, out latitude numeric, out longitude numeric)
language plpgsql immutable
set search_path = ''
as $$
begin
  if coalesce(jsonb_typeof(p -> 'latitude'), '') <> 'number' or coalesce(jsonb_typeof(p -> 'longitude'), '') <> 'number' then
    return;
  end if;
  latitude := (p ->> 'latitude')::numeric;
  longitude := (p ->> 'longitude')::numeric;
  if latitude not between -90 and 90 or longitude not between -180 and 180
     or (latitude = 0 and longitude = 0) then
    latitude := null;
    longitude := null;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Door actions
-- ---------------------------------------------------------------------------

-- A new link, for an order (job_id) or for a first entry being typed (branch_id). One live link per
-- order: a new one stops the old one. A first-entry link is limited to 30 an hour per person.
create or replace function app.locate_new_link(v jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_settings public.tenant_settings;
  v_job      public.jobs;
  v_branch   public.branches;
  v_addr     public.customer_addresses;
  v_mobile   text;
  v_code     text;
  v_channel  text := coalesce(nullif(v ->> 'channel', ''), 'copy');
  v_id       uuid;
  v_expires  timestamptz;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_caller.tenant_id;
  if not coalesce(v_settings.is_location_link_on, false) then
    perform app.jobs_fail('locate_off', 'Location links are switched off for your company.');
  end if;
  if v_channel not in ('whatsapp', 'email', 'copy') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_expires := now() + make_interval(hours => v_settings.location_link_hours);
  v_code := app.locate_new_code();

  if nullif(v ->> 'job_id', '') is not null then
    v_job := app.jobs_load((v ->> 'job_id')::uuid);
    if not app.jobs_can_edit(v_job) then
      perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
    end if;
    select * into v_addr from public.customer_addresses a
    where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;
    if v_addr.id is null then
      perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
    end if;
    update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id
    where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.revoked_at is null;
    insert into public.location_requests (tenant_id, branch_id, job_id, address_id, customer_id, token_hash, channel,
                                          expires_at, max_uses, attached_at, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_job.id, v_addr.id, v_job.customer_id,
            extensions.digest(v_code, 'sha256'), v_channel, v_expires, v_settings.location_link_uses, now(),
            v_caller.staff_id)
    returning id into v_id;
    select c.mobile into v_mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
    select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  else
    select * into v_branch from public.branches b
    where b.tenant_id = v_caller.tenant_id and b.id = nullif(v ->> 'branch_id', '')::uuid;
    if v_branch.id is null or not app.can_see_branch(v_branch.id) then
      perform app.jobs_fail('not_found', 'Branch not found.', 'P0002');
    end if;
    if not app.has_permission('jobs.create_first_entry') then
      perform app.jobs_fail('not_allowed', 'You cannot make first entries.', '42501');
    end if;
    if (select count(*) from public.location_requests r
        where r.tenant_id = v_caller.tenant_id and r.created_by = v_caller.staff_id and r.job_id is null
          and r.created_at > now() - interval '1 hour') >= 30 then
      perform app.jobs_fail('locate_too_many', 'Too many links in the last hour. Try again later.');
    end if;
    insert into public.location_requests (tenant_id, branch_id, token_hash, channel, expires_at, max_uses, created_by)
    values (v_caller.tenant_id, v_branch.id, extensions.digest(v_code, 'sha256'), v_channel, v_expires,
            v_settings.location_link_uses, v_caller.staff_id)
    returning id into v_id;
  end if;

  return jsonb_build_object(
    'request_id', v_id,
    'code', v_code,
    'expires_at', v_expires,
    'trade_name', v_branch.trade_name,
    'country_code', regexp_replace(app.tenant_phone_country_code(v_caller.tenant_id), '[^0-9]', '', 'g'),
    'mobile', v_mobile
  );
end;
$$;

-- Ties a first-entry link to the orders saved from that entry (those with an address share one). The person who
-- made the link does it, within its life. A point already given is put on the address now.
create or replace function app.locate_attach(v jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller  record;
  v_req     public.location_requests;
  v_job     public.jobs;
  v_first   public.jobs;
  v_address uuid;
  v_id      text;
  v_applied boolean := false;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_req from public.location_requests r
  where r.tenant_id = v_caller.tenant_id and r.id = nullif(v ->> 'request_id', '')::uuid
  for update;
  if v_req.id is null or v_req.created_by is distinct from v_caller.staff_id then
    perform app.jobs_fail('not_found', 'Link not found.', 'P0002');
  end if;
  if v_req.job_id is not null then
    perform app.jobs_fail('locate_attached', 'This link already belongs to an order.');
  end if;
  if v_req.revoked_at is not null or v_req.expires_at <= now() then
    perform app.jobs_fail('locate_expired', 'This link has ended. Send a new one.');
  end if;
  if coalesce(jsonb_typeof(v -> 'job_ids'), '') <> 'array' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if jsonb_array_length(v -> 'job_ids') not between 1 and 20 then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  for v_id in select jsonb_array_elements_text(v -> 'job_ids') loop
    v_job := app.jobs_load(v_id::uuid);
    if not app.jobs_can_edit(v_job) or v_job.branch_id <> v_req.branch_id then
      perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
    end if;
    -- An entry can also make a service at the branch, which has no address: it is skipped. The
    -- orders that have one must all share it.
    continue when v_job.address_id is null;
    -- Only the orders this entry made (review S2): the maker's own first entry, saved after the link.
    -- A link cannot be put on an older order to make a staff point look like the customer's phone.
    if v_job.first_entry_by is distinct from v_caller.staff_id or v_job.created_at < v_req.created_at then
      perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
    end if;
    if v_address is not null and v_job.address_id <> v_address then
      perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
    end if;
    v_address := v_job.address_id;
    if v_first.id is null then
      v_first := v_job;
    end if;
  end loop;
  if v_address is null then
    perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
  end if;
  if exists (select 1 from public.customer_addresses a
             where a.tenant_id = v_req.tenant_id and a.id = v_address and a.erased_at is not null) then
    perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
  end if;
  update public.location_requests r
  set job_id = v_first.id, address_id = v_address, customer_id = v_first.customer_id, attached_at = now()
  where r.id = v_req.id;
  if v_req.captured_latitude is not null then
    v_applied := app.locate_apply(v_req.tenant_id, v_address, v_first.id, v_first.branch_id, v_req.id, 'customer_link',
                                  v_req.captured_latitude, v_req.captured_longitude, v_req.captured_accuracy_m, null);
  end if;
  return jsonb_build_object('request_id', v_req.id, 'applied', v_applied);
end;
$$;

-- Staff give the point: a Google Maps link (coordinates read from the link; the server expands short
-- links first) or a pin dropped or dragged on the map. Allowed whenever the person may change the order.
create or replace function app.locate_set_point(v jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_source text := v ->> 'source';
  v_link   text := nullif(btrim(v ->> 'link'), '');
  v_lat    numeric;
  v_lng    numeric;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(nullif(v ->> 'job_id', '')::uuid);
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
  end if;
  if v_source = 'map_link' then
    if v_link is null or char_length(v_link) > 2000 or not app.is_map_link(v_link) then
      perform app.jobs_fail('location_link_invalid', 'Paste a Google Maps link.');
    end if;
    select c.latitude, c.longitude into v_lat, v_lng from app.coords_from_map_link(v_link) c;
    if v_lat is null then
      perform app.jobs_fail('locate_link_no_point', 'This link has no exact point. Drop a pin on the map instead.');
    end if;
  elsif v_source = 'pin' then
    select p.latitude, p.longitude into v_lat, v_lng from app.locate_point_from(v) p;
    if v_lat is null then
      perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if not app.locate_apply(v_job.tenant_id, v_job.address_id, v_job.id, v_job.branch_id, null, v_source,
                          v_lat, v_lng, null, v_caller.staff_id) then
    perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
  end if;
  -- Staff gave the point: links still open for this address stop, so an old link opened later
  -- cannot move it again (review S1).
  update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id
  where r.tenant_id = v_job.tenant_id and r.address_id = v_job.address_id and r.revoked_at is null
    and r.expires_at > now() and r.use_count < r.max_uses;
  return jsonb_build_object('latitude', round(v_lat, 6), 'longitude', round(v_lng, 6));
end;
$$;

-- Stops a link working: the person who made it, or anyone who may change its order.
create or replace function app.locate_revoke(v jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_req    public.location_requests;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_req from public.location_requests r
  where r.tenant_id = v_caller.tenant_id and r.id = nullif(v ->> 'request_id', '')::uuid
  for update;
  if v_req.id is null then
    perform app.jobs_fail('not_found', 'Link not found.', 'P0002');
  end if;
  if v_req.created_by is distinct from v_caller.staff_id then
    if v_req.job_id is null then
      perform app.jobs_fail('not_found', 'Link not found.', 'P0002');
    end if;
    v_job := app.jobs_load(v_req.job_id);
    if not app.jobs_can_edit(v_job) then
      perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
    end if;
  end if;
  if v_req.revoked_at is null then
    update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id where r.id = v_req.id;
  end if;
  return jsonb_build_object('request_id', v_req.id);
end;
$$;

-- The Owner's settings: the switch, hours a link works, saves per link.
create or replace function app.locate_save_settings(v jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_hours  integer;
  v_uses   integer;
begin
  select * into v_caller from app.jobs_caller();
  if not app.is_owner() then
    perform app.jobs_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if coalesce(jsonb_typeof(v -> 'on'), '') <> 'boolean' or coalesce(jsonb_typeof(v -> 'hours'), '') <> 'number'
     or coalesce(jsonb_typeof(v -> 'uses'), '') <> 'number' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_hours := (v ->> 'hours')::integer;
  v_uses := (v ->> 'uses')::integer;
  if v_hours not between 1 and 168 or v_uses not between 1 and 5 then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.tenant_settings ts
  set is_location_link_on = (v ->> 'on')::boolean, location_link_hours = v_hours, location_link_uses = v_uses
  where ts.tenant_id = v_caller.tenant_id;
  -- Off stops every link already sent for good: switching on again does not bring them back.
  if not (v ->> 'on')::boolean then
    update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id
    where r.tenant_id = v_caller.tenant_id and r.revoked_at is null and r.expires_at > now();
  end if;
  return jsonb_build_object('on', (v ->> 'on')::boolean, 'hours', v_hours, 'uses', v_uses);
end;
$$;

-- The door. Server key only: the server passes the session id from the caller's verified sign-in
-- token and the visitor address verified from the hosting platform's own headers.
create or replace function public.locate_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if coalesce(jsonb_typeof(v), '') <> 'object' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'new_link' then v_out := app.locate_new_link(v);
    when 'attach' then v_out := app.locate_attach(v);
    when 'set_point' then v_out := app.locate_set_point(v);
    when 'revoke' then v_out := app.locate_revoke(v);
    when 'save_settings' then v_out := app.locate_save_settings(v);
    else perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.locate_action(uuid, inet, text, jsonb) is
  'Server only: location links and points as the person of a live session, with the verified visitor address.';

-- ---------------------------------------------------------------------------
-- The customer's page (no sign-in)
-- ---------------------------------------------------------------------------

-- Finds a live link by its code, counting wrong codes per visitor address (IPv6 per /64). Returns the
-- link row locked for update, or null with p_state set: not_found, expired, used, off, blocked.
create or replace function app.locate_find(p_code text, p_ip inet, out link public.location_requests, out state text)
language plpgsql
set search_path = ''
as $$
declare
  v_ip inet := case when p_ip is null then null
                    when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
                    else host(p_ip)::inet end;
  v_on boolean;
begin
  -- Wrong codes are counted per visitor address, but a real code always works: many phones share
  -- one mobile network address, and a 256-bit code cannot be guessed anyway (review S4).
  if p_code is null or p_code !~ '^[A-Za-z0-9_-]{40,64}$' then
    if v_ip is not null then insert into locate_private.misses (ip_address) values (v_ip); end if;
    state := 'not_found';
    return;
  end if;
  select * into link from public.location_requests r
  where r.token_hash = extensions.digest(p_code, 'sha256')
  for update;
  if link.id is null then
    if v_ip is not null then insert into locate_private.misses (ip_address) values (v_ip); end if;
    state := 'not_found';
    link := null;
    return;
  end if;
  select ts.is_location_link_on into v_on from public.tenant_settings ts where ts.tenant_id = link.tenant_id;
  if not coalesce(v_on, false) then
    state := 'off';
  elsif link.revoked_at is not null or link.expires_at <= now()
        or exists (select 1 from public.jobs j
                   where j.tenant_id = link.tenant_id and j.id = link.job_id and j.cancelled_at is not null) then
    -- A cancelled order's link ends too (review S1).
    state := 'expired';
  elsif link.use_count >= link.max_uses then
    state := 'used';
  else
    state := 'ready';
  end if;
end;
$$;

-- What the page may show: a state and the branch's trade name. Nothing else (no name, number,
-- address or order).
create or replace function public.locate_page(p_code text, p_ip inet default null) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_found record;
  v_trade text;
begin
  select * into v_found from app.locate_find(p_code, p_ip);
  if v_found.state = 'not_found' then
    return jsonb_build_object('state', 'not_found');
  end if;
  select b.trade_name into v_trade from public.branches b
  where b.tenant_id = (v_found.link).tenant_id and b.id = (v_found.link).branch_id;
  return jsonb_build_object('state', v_found.state, 'branch', v_trade);
end;
$$;

-- Saves the customer's point through a live link: from the phone's location (latitude, longitude,
-- accuracy) or from a Google Maps link the customer pastes when location is not allowed. One save
-- uses the link once. A link already tied to an order puts the point on the order's address now.
create or replace function public.locate_capture(p_code text, p_ip inet, p_point jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_found  record;
  v_link   public.location_requests;
  v_trade  text;
  v_lat    numeric;
  v_lng    numeric;
  v_acc    integer;
  v_url    text := nullif(btrim(p_point ->> 'link'), '');
begin
  select * into v_found from app.locate_find(p_code, p_ip);
  if v_found.state = 'not_found' then
    return jsonb_build_object('state', 'not_found');
  end if;
  v_link := v_found.link;
  select b.trade_name into v_trade from public.branches b where b.tenant_id = v_link.tenant_id and b.id = v_link.branch_id;
  if v_found.state <> 'ready' then
    return jsonb_build_object('state', v_found.state, 'branch', v_trade);
  end if;

  if v_url is not null then
    if char_length(v_url) > 2000 or not app.is_map_link(v_url) then
      return jsonb_build_object('state', 'invalid', 'branch', v_trade);
    end if;
    select c.latitude, c.longitude into v_lat, v_lng from app.coords_from_map_link(v_url) c;
    if v_lat is null then
      return jsonb_build_object('state', 'no_point', 'branch', v_trade);
    end if;
  else
    select p.latitude, p.longitude into v_lat, v_lng from app.locate_point_from(coalesce(p_point, '{}'::jsonb)) p;
    if v_lat is null then
      return jsonb_build_object('state', 'invalid', 'branch', v_trade);
    end if;
    if jsonb_typeof(p_point -> 'accuracy') = 'number' then
      v_acc := least(greatest(round((p_point ->> 'accuracy')::numeric), 0), 100000)::integer;
    end if;
  end if;

  update public.location_requests r
  set use_count = r.use_count + 1, captured_latitude = round(v_lat, 6), captured_longitude = round(v_lng, 6),
      captured_accuracy_m = v_acc, captured_at = now()
  where r.id = v_link.id;
  if v_link.address_id is not null then
    perform app.locate_apply(v_link.tenant_id, v_link.address_id, v_link.job_id, v_link.branch_id, v_link.id,
                             'customer_link', v_lat, v_lng, v_acc, null);
  end if;
  return jsonb_build_object('state', 'saved', 'branch', v_trade);
exception
  when invalid_text_representation or numeric_value_out_of_range then
    return jsonb_build_object('state', 'invalid');
end;
$$;

comment on function public.locate_page(text, inet) is
  'Server only: the customer location page''s state and branch trade name for a link code.';
comment on function public.locate_capture(text, inet, jsonb) is
  'Server only: saves the customer''s point through a live location link.';

-- ---------------------------------------------------------------------------
-- Staff read: an order's location panel (signed in, as the person)
-- ---------------------------------------------------------------------------

-- The point on the order's address, how it came, whether the person may change it, the live link
-- (never its code) and the last 20 history lines with who made them. Null when the person may not
-- see the order.
create or replace function public.locate_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job  public.jobs;
  v_addr public.customer_addresses;
  v_on   boolean;
  v_link public.location_requests;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select * into v_addr from public.customer_addresses a
  where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;
  select ts.is_location_link_on into v_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  select * into v_link from public.location_requests r
  where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.revoked_at is null and r.expires_at > now()
    and r.use_count < r.max_uses
  order by r.created_at desc limit 1;
  return jsonb_build_object(
    'job_id', v_job.id,
    'has_address', v_addr.id is not null,
    'latitude', v_addr.latitude,
    'longitude', v_addr.longitude,
    'source', v_addr.location_source,
    'can_change', v_addr.id is not null and app.jobs_can_edit(v_job),
    'is_feature_on', coalesce(v_on, false),
    'country_code', regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g'),
    'mobile', (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id),
    -- "Location link" was chosen at first entry but no link reached this order (review S3).
    'link_missing', v_job.location_kind = 'location_link'
      and not exists (select 1 from public.location_requests r where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id),
    'open_link', case when v_link.id is not null then jsonb_build_object(
      'request_id', v_link.id, 'expires_at', v_link.expires_at, 'use_count', v_link.use_count,
      'max_uses', v_link.max_uses) end,
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('id', h.id, 'source', h.source, 'latitude', h.latitude,
                                          'longitude', h.longitude, 'at', h.created_at, 'by', sp.full_name)
                       order by h.created_at desc)
      from (select * from public.location_changes c
            where c.tenant_id = v_job.tenant_id and c.address_id = v_addr.id
              -- Only lines the person could see on their own (another branch's staff names stay hidden).
              and (app.can_see_branch(c.branch_id)
                   or exists (select 1 from public.jobs j
                              where j.tenant_id = c.tenant_id and j.id = c.job_id and app.can_see_job(j.branch_id, j.id)))
            order by c.created_at desc limit 20) h
      left join public.staff_profiles sp on sp.tenant_id = h.tenant_id and sp.id = h.changed_by), '[]'::jsonb)
  );
end;
$$;

comment on function public.locate_job(uuid) is
  'Signed-in read: the location panel of an order the person may see (point, how it came, live link without its code, history).';

revoke execute on function public.locate_job(uuid) from public, anon;
grant execute on function public.locate_job(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Nightly clean-up
-- ---------------------------------------------------------------------------

create or replace function app.run_locate_retention(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  update public.location_requests r
  set captured_latitude = null, captured_longitude = null, captured_accuracy_m = null
  where r.job_id is null and r.captured_latitude is not null
    and least(r.expires_at, coalesce(r.revoked_at, r.expires_at)) < p_now - interval '7 days';
  get diagnostics v_n = row_count;
  delete from locate_private.misses m where m.missed_at < p_now - interval '1 day';
  return v_n;
end;
$$;

comment on function app.run_locate_retention(timestamptz) is
  'Erases captured points of location links that ended 7 days ago without reaching an order; drops old wrong-code records.';

select cron.schedule('homedesk-locate-retention', '25 2 * * *', $$select app.run_locate_retention()$$);

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.locate_new_code(), app.locate_apply(uuid, uuid, uuid, uuid, uuid, text, numeric, numeric, integer, uuid),
  app.locate_point_from(jsonb), app.locate_new_link(jsonb), app.locate_attach(jsonb), app.locate_set_point(jsonb),
  app.locate_revoke(jsonb), app.locate_save_settings(jsonb), app.locate_find(text, inet),
  app.run_locate_retention(timestamptz), app.tg_location_changes_append_only(),
  app.tg_customer_addresses_erase_locate()
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.locate_action(uuid, inet, text, jsonb), public.locate_page(text, inet),
  public.locate_capture(text, inet, jsonb)
from public, anon, authenticated;
grant execute on function public.locate_action(uuid, inet, text, jsonb), public.locate_page(text, inet),
  public.locate_capture(text, inet, jsonb)
to service_role;
