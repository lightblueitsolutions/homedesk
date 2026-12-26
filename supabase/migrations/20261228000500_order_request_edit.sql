-- M2, card TC-P21M2-06 (DL-5419). Phase 1 section 7.3: what a Quick Entry left out is filled in later.
-- 1. The order page can add a new address to an order, not only pick a saved one.
-- 2. When the mobile added later belongs to a customer who is already there, the address typed on
--    the order was dropped and could not be put back. It is now saved with that customer and stays on
--    the order.
-- 3. An order that moves to another address no longer sends the driver to the map link of the old one,
--    and a location link already sent for the old address stops.
-- No existing row is changed.

-- The same address under another customer: the one already saved there, else a copy with its point.
create function app.jobs_address_moved(p_tenant_id uuid, p_address_id uuid, p_customer_id uuid) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_a     public.customer_addresses;
  v_id    uuid;
  -- A point somebody gave. The centre of a pin code area is worked out again by itself.
  v_given boolean;
  -- More than one saved place with these words, told apart by the landmark or by having none.
  v_many  boolean;
  v_code  text;
begin
  select * into v_a from public.customer_addresses a where a.tenant_id = p_tenant_id and a.id = p_address_id;
  -- The same customer: nothing moves. A deleted address stays readable on the order it was used for.
  if v_a.customer_id = p_customer_id then
    return v_a.id;
  end if;
  if v_a.id is null or v_a.deleted_at is not null or v_a.erased_at is not null then
    return null;
  end if;
  v_given := v_a.latitude is not null and v_a.location_source is distinct from 'pincode_centre';
  select count(distinct coalesce(lower(a.landmark), '')) > 1 into v_many from public.customer_addresses a
  where a.tenant_id = p_tenant_id and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null
    and lower(a.address_text) = lower(v_a.address_text) and a.pin_code is not distinct from v_a.pin_code;
  -- Used only when nothing typed on the order would be lost. A point that only came from the same map link
  -- is not lost: the saved address has it, or has been put right since. A point set by hand or by the customer comes first.
  select a.id into v_id from public.customer_addresses a
  where a.tenant_id = p_tenant_id and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null
    and lower(a.address_text) = lower(v_a.address_text) and a.pin_code is not distinct from v_a.pin_code
    and (lower(a.landmark) = lower(v_a.landmark) or (v_a.landmark is null and (a.landmark is null or not v_many)))
    and (v_a.label_text is null or lower(a.label_text) = lower(v_a.label_text))
    and (v_a.map_link is null or a.map_link = v_a.map_link)
    and (not v_given or (a.latitude = v_a.latitude and a.longitude = v_a.longitude)
         or (a.map_link = v_a.map_link and a.latitude is not null
             and (v_a.latitude, v_a.longitude) = (select c.latitude, c.longitude from app.coords_from_map_link(v_a.map_link) c)))
  order by case when a.location_source in ('customer_link', 'pin') then 0 when a.location_source = 'map_link' then 1 else 2 end,
           a.created_at, a.id
  limit 1;
  if v_id is not null then
    return v_id;
  end if;
  -- The same place with a landmark or a name added: the copy starts from the exact point already known for it.
  -- Another landmark can be another door, so its point is not taken.
  if not v_given and v_a.map_link is null then
    select a.latitude, a.longitude, a.location_source into v_a.latitude, v_a.longitude, v_a.location_source
    from public.customer_addresses a
    where a.tenant_id = p_tenant_id and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null
      and lower(a.address_text) = lower(v_a.address_text) and a.pin_code is not distinct from v_a.pin_code
      and (a.landmark is null or lower(a.landmark) = lower(v_a.landmark) or (v_a.landmark is null and not v_many))
      and a.location_source in ('customer_link', 'pin', 'map_link')
    order by case when a.location_source = 'map_link' then 1 else 0 end, a.created_at, a.id
    limit 1;
    v_given := v_a.latitude is not null;
  end if;
  -- An old one-line address carries a code that does not fit its country at the end of the line. It is
  -- given apart again, as its first writer did, or the copy is refused for having no code.
  if v_a.pin_code is null and v_a.city is null and v_a.address_line1 = v_a.address_text then
    v_code := substring(v_a.address_text from ', ([0-9A-Z][0-9A-Z -]{1,9})$');
    if v_code is not null then
      v_a.address_text := left(v_a.address_text, -(char_length(v_code) + 2));
      v_a.address_line1 := null;
      v_a.pin_code := v_code;
    end if;
  end if;
  -- A map link from before today's rule for links would be refused; it does not stop the address.
  if not app.is_map_link(v_a.map_link) then
    v_a.map_link := null;
  end if;
  begin
    insert into public.customer_addresses
      (tenant_id, customer_id, label, label_text, address_text, address_line1, address_line2, address_line3, city,
       state_code, country_code, map_link, landmark, pin_code, is_default, created_by)
    values
      (p_tenant_id, p_customer_id, v_a.label, v_a.label_text, v_a.address_text, v_a.address_line1, v_a.address_line2,
       v_a.address_line3, v_a.city, v_a.state_code, v_a.country_code, v_a.map_link, v_a.landmark, v_a.pin_code,
       false, app.current_staff_id())
    returning id into v_id;
  exception when check_violation then
    -- An old one-line address that today's rules refuse never stops the number from being saved.
    return null;
  end;
  if v_given then
    perform set_config('app.locate_point', 'on', true);
    update public.customer_addresses set latitude = v_a.latitude, longitude = v_a.longitude, location_source = v_a.location_source
    where tenant_id = p_tenant_id and id = v_id;
    perform set_config('app.locate_point', '', true);
  end if;
  return v_id;
end;
$$;
revoke all on function app.jobs_address_moved(uuid, uuid, uuid) from public, anon, authenticated;

-- An order whose number turns out to be another customer's: the address and an open location link go along.
create function app.jobs_move_customer(p_job public.jobs, p_customer_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_address uuid := app.jobs_address_moved(p_job.tenant_id, p_job.address_id, p_customer_id);
  v_link    text;
  -- What the order knows about its location belongs to an address that is deleted: it goes with it, or
  -- the next address of this order would get the map link of the old one.
  v_gone    boolean := v_address is null and exists (
    select 1 from public.customer_addresses a where a.tenant_id = p_job.tenant_id and a.id = p_job.address_id
      and (a.deleted_at is not null or a.erased_at is not null));
begin
  -- An order that says nothing about its location takes the map link saved with the address it now has.
  if v_address is distinct from p_job.address_id and p_job.location_kind in ('none', 'typed') then
    select case when app.is_map_link(a.map_link) then a.map_link end into v_link
    from public.customer_addresses a where a.tenant_id = p_job.tenant_id and a.id = v_address;
  end if;
  update public.jobs set customer_id = p_customer_id, is_number_pending = false, address_id = v_address,
                         location_kind = case when v_gone then 'typed' when v_link is null then location_kind else 'map_link' end,
                         location_link = case when not v_gone then coalesce(location_link, v_link) end
  where tenant_id = p_job.tenant_id and id = p_job.id;
  -- Only a link that still waits for its answer follows the order. When the address does not go along the
  -- link stops, or the customer's point would go to the old one.
  if v_address is null then
    update public.location_requests r set revoked_at = now(), revoked_by = app.current_staff_id()
    where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id
      and r.revoked_at is null and r.expires_at > now() and r.use_count < r.max_uses;
  else
    update public.location_requests r set address_id = v_address, customer_id = p_customer_id
    where r.tenant_id = p_job.tenant_id and r.job_id = p_job.id
      and (r.address_id, r.customer_id) is distinct from (v_address, p_customer_id)
      and r.revoked_at is null and r.expires_at > now() and r.use_count < r.max_uses;
  end if;
end;
$$;
revoke all on function app.jobs_move_customer(public.jobs, uuid) from public, anon, authenticated;

-- The orders whose customer or address is about to change, with their open location links. The customer's answer
-- to a link holds the link and then needs the order; every staff action holds the order first. So the
-- order is taken first here too, and when a link is just being answered it is let go again for a moment: the
-- customer's answer always goes through.
create function app.jobs_lock_with_links(p_job_id uuid, p_trip boolean) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_trip   uuid;
begin
  if p_trip then
    select j.trip_id into v_trip from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  end if;
  for v_try in 1..30 loop
    begin
      perform 1 from public.jobs j
      where j.tenant_id = v_tenant and (j.id = p_job_id or j.trip_id = v_trip)
      order by j.id for update;
      perform 1 from public.location_requests r
      where r.tenant_id = v_tenant and r.revoked_at is null
        and exists (select 1 from public.jobs j where j.tenant_id = v_tenant and (j.id = p_job_id or j.trip_id = v_trip)
                      and (r.job_id = j.id or r.address_id = j.address_id))
      for update nowait;
      return;
    exception when lock_not_available then
      if v_try = 30 then
        raise;
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end;
$$;
revoke all on function app.jobs_lock_with_links(uuid, boolean) from public, anon, authenticated;

-- How the location came is still fixed after the first entry (DL-321). One case is added: an order that
-- moves to another address, or lets go of its address, takes that address's own link, or none.
create or replace function app.tg_jobs_location_locked() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if (new.location_kind = 'map_link') <> (new.location_link is not null) then
      raise exception 'A Google Maps link goes with the "Google Maps link" location type.'
        using errcode = '23514', hint = 'location_invalid';
    end if;
    return new;
  end if;
  -- Clearing the link (anonymise) is the only change allowed once the first entry is finished.
  if new.location_link is null and old.location_link is not null and new.location_kind = old.location_kind then
    return new;
  end if;
  if new.address_id is distinct from old.address_id
     and new.location_kind = (case when new.location_link is null then 'typed' else 'map_link' end)
     and new.location_link is not distinct from (select case when app.is_map_link(a.map_link) then a.map_link end
                                                 from public.customer_addresses a
                                                 where a.tenant_id = new.tenant_id and a.id = new.address_id) then
    return new;
  end if;
  if (new.location_kind, new.location_link) is distinct from (old.location_kind, old.location_link) then
    if not old.is_pending_lead or old.cancelled_at is not null then
      raise exception 'The location can only be given during the first entry.'
        using errcode = '23514', hint = 'location_locked';
    end if;
    if (new.location_kind = 'map_link') <> (new.location_link is not null) then
      raise exception 'A Google Maps link goes with the "Google Maps link" location type.'
        using errcode = '23514', hint = 'location_invalid';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.update_job_request(p_job_id uuid, p_patch jsonb)
returns void
language plpgsql security definer
set search_path = ''
AS $$
declare
  v_caller  record;
  v_job     public.jobs;
  v_today   date;
  v_needs   text;
  v_on      date;
  v_address uuid;
  v_has_address boolean := p_patch ? 'address_id' or p_patch ? 'new_address';
  v_moved   boolean := false;
  v_first   boolean := false;
  v_link    text;
  v_new     jsonb := case when jsonb_typeof(p_patch -> 'new_address') = 'object' then p_patch -> 'new_address' end;
  -- What the window showed when it was opened, for the parts that are sent.
  v_seen    jsonb := case when jsonb_typeof(p_patch -> 'seen') = 'object' then p_patch -> 'seen' else '{}' end;
begin
  select * into v_caller from app.jobs_caller();
  if v_has_address then
    perform app.jobs_lock_with_links(p_job_id, false);
  end if;
  v_job := app.jobs_load(p_job_id);
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  if (p_patch ? 'needs_text' and v_seen ? 'needs_text' and v_seen ->> 'needs_text' is distinct from v_job.needs_text)
     or (p_patch ? 'requested_on' and v_seen ? 'requested_on'
         and (v_job.completed_at is not null or (v_seen ->> 'requested_on')::date is distinct from v_job.requested_on))
     or (p_patch ? 'requested_window' and v_seen ? 'requested_window' and v_seen ->> 'requested_window' is distinct from v_job.requested_window)
     or (v_has_address and v_seen ? 'address_id' and (v_seen ->> 'address_id')::uuid is distinct from v_job.address_id)
     or (v_has_address and v_seen ? 'landmark' and v_job.address_id is not null
         and v_seen ->> 'landmark' is distinct from (select a.landmark from public.customer_addresses a
                                                     where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id)) then
    perform app.jobs_fail('request_changed', 'Somebody changed this order in the meantime.');
  end if;
  if p_patch ? 'needs_text' then
    v_needs := nullif(btrim(p_patch ->> 'needs_text'), '');
    if v_needs is null then
      perform app.jobs_fail('needs_required', 'Write what is needed.');
    end if;
  end if;
  if p_patch ? 'requested_on' and v_job.completed_at is null then
    v_today := app.tenant_today(v_job.tenant_id);
    v_on := (p_patch ->> 'requested_on')::date;
    if v_on is null or v_on < v_today or v_on > v_today + 14 then
      perform app.jobs_fail('date_invalid', 'The requested date must be today or within 14 days.');
    end if;
  end if;
  -- The day and the time of a booked slot change with the slot, on the appointment card. With time slots
  -- switched off that card is gone, so they change here.
  if ((v_on is not null and v_on <> v_job.requested_on)
      or (p_patch ? 'requested_window'
          and nullif(btrim(p_patch ->> 'requested_window'), '') is distinct from v_job.requested_window))
     and exists (select 1 from public.appointment_slots s
                 where s.tenant_id = v_job.tenant_id and s.job_id = v_job.id and s.released_at is null)
     and (app.booking_slot_settings(v_job.tenant_id, v_job.branch_id, v_job.workspace_id)).id is not null then
    perform app.jobs_fail('slot_booked', 'This order has a booked time slot. Change the slot instead.');
  end if;
  if v_has_address then
    -- The order's own address typed again is the same place, unless it says another landmark or name: its
    -- point, its map link and an open location link stay. A landmark or name it did not have is added.
    if v_new is not null and nullif(p_patch ->> 'address_id', '') is null then
      update public.customer_addresses a set
        landmark = coalesce(a.landmark, nullif(btrim(v_new ->> 'landmark'), '')),
        label = case when a.label_text is null and nullif(btrim(v_new ->> 'label_text'), '') is not null
                     then coalesce(nullif(v_new ->> 'label', ''), a.label) else a.label end,
        label_text = coalesce(a.label_text, nullif(btrim(v_new ->> 'label_text'), ''))
      where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.customer_id = v_job.customer_id
        and a.deleted_at is null and a.erased_at is null
        and lower(a.address_text) = lower(case when nullif(btrim(v_new ->> 'address_line1'), '') is null then btrim(v_new ->> 'address_text')
              else app.address_compose(v_new ->> 'address_line1', v_new ->> 'address_line2', v_new ->> 'address_line3', v_new ->> 'city',
                                       app.address_state_label(upper(btrim(v_new ->> 'country_code')), nullif(btrim(v_new ->> 'state_code'), ''))) end)
        and a.pin_code is not distinct from app.address_postal_normal(nullif(btrim(v_new ->> 'pin_code'), ''), a.country_code)
        and (a.landmark is null or nullif(btrim(v_new ->> 'landmark'), '') is null or lower(a.landmark) = lower(btrim(v_new ->> 'landmark')))
        and (a.label_text is null or nullif(btrim(v_new ->> 'label_text'), '') is null or lower(a.label_text) = lower(btrim(v_new ->> 'label_text')))
        and (nullif(btrim(v_new ->> 'map_link'), '') is null or btrim(v_new ->> 'map_link') = a.map_link)
      returning a.id into v_address;
    end if;
    if v_address is null then
      v_address := app.jobs_address_for_entry(v_job.tenant_id, v_job.customer_id, nullif(p_patch ->> 'address_id', '')::uuid, v_new);
    end if;
    if v_address is null
       and (v_job.is_at_customer_home
            or exists (select 1 from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id
                         and w.workspace_type = 'product_delivery')) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;
    v_moved := v_address is distinct from v_job.address_id;
    select case when app.is_map_link(a.map_link) then a.map_link end into v_link
    from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_address;
    -- The first address of an order that came with a map link, or with word that the customer sends the
    -- location: that was said of this place, so the order keeps it, unless a new address is typed with its
    -- own link. An address typed here gets the link too; a saved one that was only picked keeps what it has.
    v_first := v_job.address_id is null and v_address is not null and v_job.location_kind in ('map_link', 'whatsapp', 'location_link')
               and (v_link is null or nullif(p_patch ->> 'address_id', '') is not null);
    if v_first and v_job.location_link is not null and nullif(p_patch ->> 'address_id', '') is null then
      update public.customer_addresses a set map_link = v_job.location_link
      where a.tenant_id = v_job.tenant_id and a.id = v_address and a.map_link is null
        and (a.location_source is null or a.location_source = 'pincode_centre');
    end if;
  end if;
  update public.jobs set
    needs_text = coalesce(v_needs, needs_text),
    requested_on = coalesce(v_on, requested_on),
    requested_window = case when p_patch ? 'requested_window' then nullif(btrim(p_patch ->> 'requested_window'), '') else requested_window end,
    address_id = case when v_has_address then v_address else address_id end,
    proof_note = case when p_patch ? 'proof_note' then nullif(btrim(p_patch ->> 'proof_note'), '') else proof_note end,
    location_kind = case when not v_moved or v_first then location_kind when v_link is null then 'typed' else 'map_link' end,
    location_link = case when v_moved and not v_first then v_link else location_link end
  where id = v_job.id;
  -- A location link sent for the old address would put the customer's point there.
  if v_moved then
    update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id
    where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.revoked_at is null
      and r.expires_at > now() and r.use_count < r.max_uses;
  end if;
end;
$$;

create or replace function public.set_job_mobile(p_job_id uuid, p_mobile text)
returns uuid
language plpgsql security definer
set search_path = ''
AS $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_cc       text;
  v_mobile   text;
  v_existing uuid;
  v_target   uuid;
  v_other    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  perform app.jobs_lock_with_links(p_job_id, true);
  v_job := app.jobs_load(p_job_id);
  if not v_job.is_number_pending then
    perform app.jobs_fail('not_number_pending', 'This job already has a mobile number.');
  end if;
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  v_cc := app.tenant_phone_country_code(v_job.tenant_id);
  v_mobile := app.normalise_phone(p_mobile, v_cc);
  if v_mobile is null or not app.is_e164(v_mobile)
     or (regexp_replace(coalesce(v_cc, ''), '[^0-9]', '', 'g') = '91' and v_mobile like '+91%' and v_mobile !~ '^\+91[0-9]{10}$') then
    perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
  end if;
  select c.id into v_existing from public.customers c where c.tenant_id = v_job.tenant_id and c.mobile = v_mobile;
  if v_existing is not null then
    -- The customer is held first: two orders that get the same number at once give their addresses one after
    -- the other, and one who is being joined to another or removed at this moment is looked at afterwards.
    loop
      v_target := app.resolve_merged_customer(v_job.tenant_id, v_existing);
      perform 1 from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_target for no key update;
      exit when app.resolve_merged_customer(v_job.tenant_id, v_existing) = v_target;
    end loop;
    if app.customer_status(v_job.tenant_id, v_target) <> 'active' then
      perform app.jobs_fail('customer_removed', 'This number belongs to a removed customer.');
    end if;
    -- The address typed on the order goes along to the customer it turns out to be (DL-5419).
    perform app.jobs_move_customer(v_job, v_target);
  else
    v_target := v_job.customer_id;
    if (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_target) is not null then
      perform app.jobs_fail('not_number_pending', 'This customer already has a mobile number.');
    end if;
    update public.customers set mobile = v_mobile where tenant_id = v_job.tenant_id and id = v_target;
    update public.jobs set is_number_pending = false where id = v_job.id;
  end if;
  -- The other jobs of the same trip were for the same walk-in: they get the number too.
  if v_job.trip_id is not null then
    for v_other in
      select * from public.jobs j
      where j.tenant_id = v_job.tenant_id and j.trip_id = v_job.trip_id and j.id <> v_job.id
        and j.customer_id = v_job.customer_id and j.is_number_pending and j.cancelled_at is null
      order by j.id for update
    loop
      perform app.jobs_move_customer(v_other, v_target);
    end loop;
  end if;
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$$;

-- The driver's page: it says where the point of the address came from. The middle of a pin code area is no exact
-- place, so a map link the customer gave comes before it. Nothing else changes.
CREATE OR REPLACE FUNCTION public.field_job(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_job     public.jobs;
  v_tag     text;
  v_sharing boolean;
  v_next    public.workspace_stages;
begin
  if app.current_staff_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.field_on_team(v_job) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  v_tag := app.field_stage_tag(v_job);
  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  -- "Start job" / "Deliver this order" goes to the workspace's In progress stage, if it has one.
  select * into v_next from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'in_progress' and not s.is_hidden;

  return jsonb_build_object(
    'id', v_job.id, 'job_number', v_job.job_number,
    'workspace', (select jsonb_build_object('name', w.display_name, 'type', w.workspace_type, 'proof_of_delivery', w.proof_of_delivery)
                  from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id),
    'branch', (select jsonb_build_object('trade_name', b.trade_name, 'phone', b.phone)
               from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id),
    'stage', (select jsonb_build_object('name', s.name, 'tag', s.tag, 'colour', s.colour)
              from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id),
    'is_open', v_job.completed_at is null and v_job.cancelled_at is null,
    'completed_at', v_job.completed_at, 'cancelled_at', v_job.cancelled_at,
    'cancel_requested', v_job.cancel_requested_at is not null,
    'requested_on', v_job.requested_on, 'requested_window', v_job.requested_window,
    'needs_text', v_job.needs_text, 'proof_note', v_job.proof_note,
    'entered_at', v_job.created_at, 'stage_changed_at', v_job.stage_changed_at, 'started_at', v_job.started_at,
    'customer', (select jsonb_build_object('name', coalesce((select p.name from public.customer_people p
                                                             where p.tenant_id = v_job.tenant_id and p.id = v_job.person_id), c.name),
                                           'mobile', case when v_sharing then c.mobile end)
                 from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id),
    'contact_sharing', v_sharing,
    'address', (select jsonb_build_object('address_text', a.address_text, 'landmark', a.landmark, 'pin_code', a.pin_code,
                                          'map_link', v_job.location_link, 'latitude', a.latitude, 'longitude', a.longitude,
                                          'location_source', a.location_source)
                from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null),
    'location_kind', v_job.location_kind,
    -- Also at the top level, so a job with a link but no address still shows it (review S2).
    'location_link', v_job.location_link,
    'is_at_customer_home', v_job.is_at_customer_home,
    'external_driver', v_job.external_driver_id is not null,
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'purpose', f.purpose, 'storage_path', f.storage_path,
                                                           'mime_type', f.mime_type) order by f.created_at)
                       from public.attachments f where f.tenant_id = v_job.tenant_id and f.job_id = v_job.id
                         and f.purpose in ('job_photo', 'proof_of_delivery') and f.deleted_at is null and f.erased_at is null), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('name', sp.full_name, 'role', a.assignment_role, 'is_lead_worker', a.is_lead_worker)
                                       order by a.assignment_role, sp.full_name)
                      from public.job_assignments a join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
                      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null), '[]'::jsonb),
    'can', jsonb_build_object(
      'start', coalesce(v_job.completed_at is null and v_job.cancelled_at is null and v_job.cancel_requested_at is null
               and v_next.id is not null and v_tag is distinct from 'in_progress' and v_tag is distinct from 'verification'
               and (select s.sort_order from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id) < v_next.sort_order
               and app.is_assigned_to_job(v_job.id), false),
      'complete', coalesce(v_job.completed_at is null and v_job.cancelled_at is null and v_job.cancel_requested_at is null
                  and v_tag is distinct from 'verification' and app.field_can_complete(v_job), false),
      'add_proof', coalesce(v_job.cancelled_at is null and (app.is_assigned_to_job(v_job.id) or app.is_owner() or app.manages_branch(v_job.branch_id)), false),
      'send_link', coalesce(v_sharing and app.field_link_allowed(v_job), false),
      'record_location', coalesce(v_tag = 'in_progress' and v_job.completed_at is null and v_job.cancelled_at is null
                         and app.field_tracked_staff(v_job) = app.current_staff_id(), false)),
    'completion_blockers', to_jsonb(app.job_completion_blockers(v_job.id)),
    'trip_count', (select count(*) from public.jobs t where t.tenant_id = v_job.tenant_id and v_job.trip_id is not null
                   and t.trip_id = v_job.trip_id)
  );
end;
$$;

-- The point the customer sends is saved also while staff save the same order. The address was held harder than a
-- change of its point needs, so a driver who completed with a note at that moment and the customer blocked each
-- other. Only the kind of lock changes.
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
  for no key update;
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

-- The same when the desk sets the point: the links of the address are waited for before the order is held.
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
  perform app.jobs_lock_with_links(nullif(v ->> 'job_id', '')::uuid, false);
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
