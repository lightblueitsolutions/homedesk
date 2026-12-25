-- M2, card TC-P21M2-06 (DL-5419). Phase 1 section 7.3: what a Quick Entry left out is filled in later.
-- 1. The order page can add a new address to an order, not only pick a saved one.
-- 2. When the mobile added later belongs to a customer who is already there, the address typed on
--    the order was dropped and could not be put back. It is now saved with that customer and stays on
--    the order.
-- No existing row is changed.

-- The same address under another customer: the one already saved there, else a copy with its point.
create function app.jobs_address_moved(p_tenant_id uuid, p_address_id uuid, p_customer_id uuid) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_a  public.customer_addresses;
  v_id uuid;
begin
  select * into v_a from public.customer_addresses a
  where a.tenant_id = p_tenant_id and a.id = p_address_id and a.erased_at is null;
  if v_a.id is null then
    return null;
  end if;
  if v_a.customer_id = p_customer_id then
    return v_a.id;
  end if;
  select a.id into v_id from public.customer_addresses a
  where a.tenant_id = p_tenant_id and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null
    and lower(a.address_text) = lower(v_a.address_text) and a.pin_code is not distinct from v_a.pin_code
    and a.latitude is not distinct from v_a.latitude and a.longitude is not distinct from v_a.longitude
  order by a.created_at limit 1;
  if v_id is not null then
    return v_id;
  end if;
  insert into public.customer_addresses
    (tenant_id, customer_id, label, label_text, address_text, address_line1, address_line2, address_line3, city,
     state_code, country_code, map_link, landmark, pin_code, is_default, created_by)
  values
    (p_tenant_id, p_customer_id, v_a.label, v_a.label_text, v_a.address_text, v_a.address_line1, v_a.address_line2,
     v_a.address_line3, v_a.city, v_a.state_code, v_a.country_code, v_a.map_link, v_a.landmark, v_a.pin_code,
     false, app.current_staff_id())
  returning id into v_id;
  -- A point the customer or the desk gave is kept; the insert works out only a link or pin code point.
  if v_a.location_source in ('customer_link', 'pin') and v_a.latitude is not null then
    perform set_config('app.locate_point', 'on', true);
    update public.customer_addresses set latitude = v_a.latitude, longitude = v_a.longitude, location_source = v_a.location_source
    where tenant_id = p_tenant_id and id = v_id;
    perform set_config('app.locate_point', '', true);
  end if;
  return v_id;
end;
$$;
revoke all on function app.jobs_address_moved(uuid, uuid, uuid) from public, anon, authenticated;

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
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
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
  if v_has_address then
    v_address := app.jobs_address_for_entry(v_job.tenant_id, v_job.customer_id, nullif(p_patch ->> 'address_id', '')::uuid,
                                            case when jsonb_typeof(p_patch -> 'new_address') = 'object' then p_patch -> 'new_address' end);
    if v_address is null
       and (v_job.is_at_customer_home
            or exists (select 1 from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id
                         and w.workspace_type = 'product_delivery')) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;
  end if;
  update public.jobs set
    needs_text = coalesce(v_needs, needs_text),
    requested_on = coalesce(v_on, requested_on),
    requested_window = case when p_patch ? 'requested_window' then nullif(btrim(p_patch ->> 'requested_window'), '') else requested_window end,
    address_id = case when v_has_address then v_address else address_id end,
    proof_note = case when p_patch ? 'proof_note' then nullif(btrim(p_patch ->> 'proof_note'), '') else proof_note end
  where id = v_job.id;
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
begin
  select * into v_caller from app.jobs_caller();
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
    v_target := app.resolve_merged_customer(v_job.tenant_id, v_existing);
    if app.customer_status(v_job.tenant_id, v_target) <> 'active' then
      perform app.jobs_fail('customer_removed', 'This number belongs to a removed customer.');
    end if;
    -- The address typed on the order goes along to the customer it turns out to be (DL-5419).
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = app.jobs_address_moved(tenant_id, address_id, v_target)
    where id = v_job.id;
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
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = app.jobs_address_moved(tenant_id, address_id, v_target)
    where tenant_id = v_job.tenant_id and trip_id = v_job.trip_id and id <> v_job.id
      and customer_id = v_job.customer_id and is_number_pending and cancelled_at is null;
  end if;
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$$;
