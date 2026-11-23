-- P1 first entry follow-up (Ibrahim, 23 Nov 2026): several people under one mobile number, the
-- job's location link fixed at first entry, tenant cancel categories, and the per-person light
-- left menu. Tier C (schema, location data, permissions). Cards TC-P1M7-01 to 05,
-- decisions DL-320 to DL-327. Tests: supabase/tests/database/90_first_entry.test.sql.
--
-- 1. customer_people: the people a customer (one mobile number, Build Brief 3.6 unchanged) orders
--    for, e.g. a mother and a child on the father's number. A job may name one of them; when it
--    names none, it is for the number holder. Merge moves them with the customer (they point at
--    customers, so app.customer_reference_columns picks them up); anonymise clears their names.
-- 2. jobs.location_kind and jobs.location_link: how the delivery location was shared at first
--    entry (Google Maps link, "will share on WhatsApp", typed address only, or not given). The
--    link and the kind are fixed once the first entry is finished: when the job is saved, or, for
--    a pending lead, when it is accepted (DL-321). Nobody can add or change them after that, not
--    even trusted code; only anonymise may clear the link.
-- 3. job_cancel_categories: the company's own list of cancel reasons (Owner keeps it). Cancelling
--    with a category stores it on the job; the fixed system reasons stay for automatic cancels.
-- 4. staff_profiles.rail_tone: each person's own choice of a dark or light left menu.

-- ---------------------------------------------------------------------------
-- 1. People under one number
-- ---------------------------------------------------------------------------

create table public.customer_people (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  customer_id  uuid not null,
  name         text not null check (char_length(btrim(name)) between 1 and 120),
  relation     text check (char_length(btrim(relation)) between 1 and 40),
  is_active    boolean not null default true,
  erased_at    timestamptz,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

comment on table public.customer_people is
  'People a customer orders for under the same mobile number (family members). A job for the number holder names nobody.';

create index customer_people_customer_idx on public.customer_people (tenant_id, customer_id);
create index customer_people_created_by_idx on public.customer_people (tenant_id, created_by);

create trigger customer_people_row_defaults before insert or update on public.customer_people
  for each row execute function app.tg_row_defaults();
create trigger customer_people_activity after insert or update on public.customer_people
  for each row execute function app.tg_activity_log('customers.person', 'name,relation');

alter table public.customer_people enable row level security;
revoke all on public.customer_people from public, anon, authenticated;
grant select on public.customer_people to authenticated;
grant all on public.customer_people to service_role;
-- Seen by whoever sees the customer; written only by the first entry (trusted code).
create policy customer_people_select on public.customer_people for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id))
         or (select app.is_super_admin()));

alter table public.jobs add column person_id uuid;
alter table public.jobs add constraint jobs_person_fk
  foreign key (tenant_id, person_id) references public.customer_people (tenant_id, id) on delete restrict;
create index jobs_person_idx on public.jobs (tenant_id, person_id);
comment on column public.jobs.person_id is
  'Who under the customer''s number the job is for. Empty = the number holder.';

-- The person must be one of the job's own customer's people (checked on every write).
create or replace function app.tg_jobs_person_matches() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.person_id is not null and not exists (
       select 1 from public.customer_people p
       where p.tenant_id = new.tenant_id and p.id = new.person_id and p.customer_id = new.customer_id) then
    raise exception 'The person must be listed under this customer.' using errcode = '23514', hint = 'person_invalid';
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Location shared at first entry, fixed afterwards
-- ---------------------------------------------------------------------------

alter table public.jobs add column location_kind text not null default 'none'
  check (location_kind in ('map_link', 'whatsapp', 'typed', 'none'));
alter table public.jobs add column location_link text
  check (location_link is null or (char_length(location_link) <= 2000 and app.is_map_link(location_link)));
comment on column public.jobs.location_kind is
  'How the location was shared at first entry: map_link (in the driver''s app), whatsapp, typed, none. Fixed after first entry.';
comment on column public.jobs.location_link is
  'The Google Maps link given at first entry. Fixed after first entry (only anonymise may clear it).';

-- Jobs already saved: their address's link (if any) is taken as given at entry.
alter table public.jobs disable trigger user;
update public.jobs j
set location_kind = case when a.map_link is not null then 'map_link' else 'typed' end,
    location_link = a.map_link
from public.customer_addresses a
where a.tenant_id = j.tenant_id and a.id = j.address_id;
alter table public.jobs enable trigger user;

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

create trigger jobs_location_locked before insert or update of location_kind, location_link on public.jobs
  for each row execute function app.tg_jobs_location_locked();
create trigger jobs_person_matches before insert or update of person_id, customer_id on public.jobs
  for each row execute function app.tg_jobs_person_matches();

-- The activity log keeps that the link changed, never the link itself (it is location data).
drop trigger jobs_activity on public.jobs;
create trigger jobs_activity after insert or update on public.jobs
  for each row execute function app.tg_activity_log('jobs.job',
    'needs_text,requested_window,defer_reason_text,defer_offer,verification_note,proof_note,cancel_reason_text,location_link');

-- ---------------------------------------------------------------------------
-- 3. Cancel categories (kept by the Owner)
-- ---------------------------------------------------------------------------

create table public.job_cancel_categories (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  name              text not null check (char_length(btrim(name)) between 1 and 60),
  is_text_required  boolean not null default false,
  is_active         boolean not null default true,
  sort_order        integer not null default 100 check (sort_order between 0 and 10000),
  created_at        timestamptz not null default now(),
  created_by        uuid,
  updated_at        timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
create unique index job_cancel_categories_name_uq on public.job_cancel_categories (tenant_id, lower(btrim(name)));
create index job_cancel_categories_created_by_idx on public.job_cancel_categories (tenant_id, created_by);
comment on table public.job_cancel_categories is
  'The company''s cancel reasons, offered when a job or pending lead is cancelled. Never deleted, switched off instead.';

create trigger job_cancel_categories_row_defaults before insert or update on public.job_cancel_categories
  for each row execute function app.tg_row_defaults();
create trigger job_cancel_categories_activity after insert or update on public.job_cancel_categories
  for each row execute function app.tg_activity_log('jobs.cancel_category');

alter table public.job_cancel_categories enable row level security;
revoke all on public.job_cancel_categories from public, anon, authenticated;
grant select on public.job_cancel_categories to authenticated;
grant all on public.job_cancel_categories to service_role;
create policy job_cancel_categories_select on public.job_cancel_categories for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));

alter table public.jobs add column cancel_category_id uuid;
alter table public.jobs add constraint jobs_cancel_category_fk
  foreign key (tenant_id, cancel_category_id) references public.job_cancel_categories (tenant_id, id) on delete restrict;
create index jobs_cancel_category_idx on public.jobs (tenant_id, cancel_category_id);
alter table public.jobs drop constraint jobs_cancel_reason_check;
alter table public.jobs add constraint jobs_cancel_reason_check
  check (cancel_reason in ('customer_cancelled', 'not_reachable', 'verification_rejected', 'duplicate',
                           'out_of_service_area', 'pending_not_confirmed', 'other', 'category'));
alter table public.jobs add constraint jobs_cancel_category_check
  check ((cancel_reason = 'category') = (cancel_category_id is not null));

create or replace function app.create_default_cancel_categories(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.job_cancel_categories (tenant_id, name, is_text_required, sort_order)
  values
    (p_tenant_id, 'Customer cancelled',        false, 10),
    (p_tenant_id, 'Not reachable',             false, 20),
    (p_tenant_id, 'Ordered somewhere else',    false, 30),
    (p_tenant_id, 'Price too high',            false, 40),
    (p_tenant_id, 'Item or service not available', false, 50),
    (p_tenant_id, 'Out of service area',       false, 60),
    (p_tenant_id, 'Duplicate entry',           false, 70),
    (p_tenant_id, 'Other',                     true,  900)
  on conflict do nothing;
end;
$$;

create or replace function app.tg_tenants_cancel_categories() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.create_default_cancel_categories(new.id);
  return null;
end;
$$;

create trigger tenants_cancel_categories after insert on public.tenants
  for each row execute function app.tg_tenants_cancel_categories();

select app.create_default_cancel_categories(t.id) from public.tenants t;

-- ---------------------------------------------------------------------------
-- 4. Light or dark left menu, per person
-- ---------------------------------------------------------------------------

alter table public.staff_profiles add column rail_tone text not null default 'dark'
  check (rail_tone in ('dark', 'light'));
comment on column public.staff_profiles.rail_tone is 'The person''s own left menu colour: dark (default) or light.';

-- Each person changes only their own choice. Nothing else on the profile can be changed here.
create or replace function public.set_my_rail_tone(p_tone text) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff uuid := app.current_staff_id();
begin
  if v_staff is null then
    raise exception 'Sign in first.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_tone is null or p_tone not in ('dark', 'light') then
    raise exception 'Choose dark or light.' using errcode = '22023', hint = 'value_invalid';
  end if;
  update public.staff_profiles set rail_tone = p_tone
  where tenant_id = app.current_tenant_id() and id = v_staff;
end;
$$;

revoke execute on function public.set_my_rail_tone(text) from public, anon;
grant execute on function public.set_my_rail_tone(text) to authenticated, service_role;


-- ---------------------------------------------------------------------------
-- First entry: the person under the number, and the location (replaces PR 17's version; the only
-- changes are marked DL-320 and DL-321)
-- ---------------------------------------------------------------------------

create or replace function app.jobs_entry_person(p_tenant_id uuid, p_customer_id uuid, p_person_id uuid,
                                                 p_name text, p_relation text) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id   uuid;
  v_name text := nullif(btrim(p_name), '');
begin
  if p_person_id is not null then
    select p.id into v_id from public.customer_people p
    where p.tenant_id = p_tenant_id and p.id = p_person_id and p.customer_id = p_customer_id
      and p.is_active and p.erased_at is null;
    if v_id is null then
      perform app.jobs_fail('person_invalid', 'Choose one of the people under this number.');
    end if;
    return v_id;
  end if;
  if v_name is null then
    return null;
  end if;
  if char_length(v_name) > 120 then
    perform app.jobs_fail('person_invalid', 'The name is too long.');
  end if;
  -- The same name typed again is the same person, not a new one.
  select p.id into v_id from public.customer_people p
  where p.tenant_id = p_tenant_id and p.customer_id = p_customer_id and p.is_active and p.erased_at is null
    and lower(p.name) = lower(v_name)
  order by p.created_at limit 1;
  if v_id is not null then
    return v_id;
  end if;
  -- The number holder's own name is the number holder.
  if exists (select 1 from public.customers c where c.tenant_id = p_tenant_id and c.id = p_customer_id
             and lower(btrim(c.name)) = lower(v_name)) then
    return null;
  end if;
  insert into public.customer_people (tenant_id, customer_id, name, relation, created_by)
  values (p_tenant_id, p_customer_id, v_name, left(nullif(btrim(p_relation), ''), 40), app.current_staff_id())
  returning id into v_id;
  return v_id;
end;
$$;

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
  if v_loc_kind not in ('map_link', 'whatsapp', 'typed', 'none') then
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


-- A pending lead's location may still be given or changed until it is accepted (DL-321).
create or replace function public.set_lead_location(p_job_id uuid, p_kind text, p_link text) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_scope  text := coalesce(app.permission_scope('jobs.move_stage'), 'none');
  v_link   text := nullif(btrim(p_link), '');
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot change this lead.', '42501');
  end if;
  if not v_job.is_pending_lead or v_job.cancelled_at is not null then
    perform app.jobs_fail('location_locked', 'The location can only be given during the first entry.');
  end if;
  if p_kind is null or p_kind not in ('map_link', 'whatsapp', 'typed', 'none') then
    perform app.jobs_fail('location_required', 'Say how the location was shared.');
  end if;
  -- A delivery or home visit needs a location, as at first entry (review S1).
  if p_kind = 'none' and v_job.is_at_customer_home then
    perform app.jobs_fail('location_required', 'Say how the location was shared.');
  end if;
  if p_kind = 'map_link' then
    if v_link is null or char_length(v_link) > 2000 or not app.is_map_link(v_link) then
      perform app.jobs_fail('location_link_invalid', 'Paste a Google Maps link.');
    end if;
    if v_job.address_id is not null then
      update public.customer_addresses a set map_link = v_link
      where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.map_link is null;
    end if;
  else
    v_link := null;
  end if;
  update public.jobs set location_kind = p_kind, location_link = v_link where id = v_job.id;
end;
$$;


-- ---------------------------------------------------------------------------
-- Cancelling with the company's categories (DL-322). The rules of cancel_job are unchanged
-- (permission, closed jobs, approval when the company needs it, pending leads at once).
-- ---------------------------------------------------------------------------

create or replace function app.jobs_do_cancel(p_job public.jobs, p_reason text, p_reason_text text, p_event text,
                                              p_category_id uuid) returns void
language plpgsql
set search_path = ''
as $$
declare
  v_cancelled uuid := app.jobs_tag_stage(p_job.tenant_id, p_job.workspace_id, 'cancelled');
begin
  update public.jobs
  set stage_id = v_cancelled, is_pending_lead = false, stage_changed_at = now(),
      cancelled_at = now(), cancelled_by = app.current_staff_id(),
      cancel_reason = p_reason, cancel_reason_text = nullif(btrim(p_reason_text), ''),
      cancel_category_id = case when p_reason = 'category' then p_category_id end
  where tenant_id = p_job.tenant_id and id = p_job.id;
  perform app.jobs_history(p_job, p_event, p_job.stage_id, v_cancelled, p_reason,
                           app.jobs_cancel_history_text(p_job.tenant_id, p_reason, p_category_id, p_reason_text));
  perform app.notify(p_job.tenant_id, a.staff_id, 'jobs.job_cancelled', jsonb_build_object('job_number', p_job.job_number),
                     'jobs', p_job.id, '/jobs/' || p_job.id)
  from public.job_assignments a
  where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.removed_at is null
    and a.staff_id is distinct from app.current_staff_id();
end;
$$;

-- The history line of a category cancel: "<category>: <explanation>" (the history keeps it even
-- if the category is renamed later).
create or replace function app.jobs_cancel_history_text(p_tenant_id uuid, p_reason text, p_category_id uuid,
                                                        p_text text) returns text
language sql stable
set search_path = ''
as $$
  select case when p_reason = 'category' then
           left((select c.name from public.job_cancel_categories c where c.tenant_id = p_tenant_id and c.id = p_category_id)
                || coalesce(': ' || nullif(btrim(p_text), ''), ''), 300)
         else nullif(btrim(p_text), '') end
$$;

create or replace function app.jobs_do_cancel(p_job public.jobs, p_reason text, p_reason_text text, p_event text) returns void
language sql
set search_path = ''
as $$ select app.jobs_do_cancel(p_job, p_reason, p_reason_text, p_event, null::uuid) $$;

create or replace function app.jobs_cancel(p_job_id uuid, p_reason text, p_reason_text text, p_category_id uuid) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_scope    text := coalesce(app.permission_scope('jobs.cancel'), 'none');
  v_control  text;
  v_category public.job_cancel_categories;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot cancel this job.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancel_requested_at is not null then
    perform app.jobs_fail('cancel_pending', 'A cancellation is already waiting for approval.');
  end if;
  if p_reason = 'category' then
    select * into v_category from public.job_cancel_categories c
    where c.tenant_id = v_caller.tenant_id and c.id = p_category_id and c.is_active;
    if v_category.id is null then
      perform app.jobs_fail('reason_required', 'Choose a reason.');
    end if;
    if v_category.is_text_required and nullif(btrim(p_reason_text), '') is null then
      perform app.jobs_fail('reason_text_required', 'Write the explanation.');
    end if;
  elsif p_reason is null or p_reason not in ('customer_cancelled', 'not_reachable', 'verification_rejected', 'duplicate',
                                             'out_of_service_area', 'other') then
    perform app.jobs_fail('reason_required', 'Choose a reason.');
  elsif p_reason = 'other' and nullif(btrim(p_reason_text), '') is null then
    perform app.jobs_fail('reason_required', 'Write the reason.');
  end if;

  select ts.cancellation_control into v_control from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if v_control = 'needs_approval' and not v_job.is_pending_lead and not app.has_permission('jobs.approve_cancellation') then
    update public.jobs set cancel_requested_at = now(), cancel_requested_by = v_caller.staff_id,
                           cancel_reason = p_reason, cancel_reason_text = nullif(btrim(p_reason_text), ''),
                           cancel_category_id = v_category.id
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_requested', v_job.stage_id, v_job.stage_id, p_reason,
                             app.jobs_cancel_history_text(v_job.tenant_id, p_reason, v_category.id, p_reason_text));
    perform app.notify(v_job.tenant_id, w, 'jobs.cancel_requested', jsonb_build_object('job_number', v_job.job_number),
                       'jobs', v_job.id, '/jobs/' || v_job.id)
    from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, 'jobs.approve_cancellation') w
    where w <> v_caller.staff_id;
    return 'requested';
  end if;
  perform app.jobs_do_cancel(v_job, p_reason, p_reason_text, 'cancelled', v_category.id);
  return 'cancelled';
end;
$$;

create or replace function public.cancel_job(p_job_id uuid, p_reason text, p_reason_text text default null) returns text
language sql
security definer
set search_path = ''
as $$ select app.jobs_cancel(p_job_id, p_reason, p_reason_text, null) $$;

create or replace function public.cancel_job_category(p_job_id uuid, p_category_id uuid, p_reason_text text default null)
returns text
language sql
security definer
set search_path = ''
as $$ select app.jobs_cancel(p_job_id, 'category', p_reason_text, p_category_id) $$;

create or replace function public.decide_cancellation(p_job_id uuid, p_approve boolean, p_note text default null) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.approve_cancellation') or not app.can_see_branch(v_job.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot decide cancellations.', '42501');
  end if;
  if v_job.cancel_requested_at is null or v_job.cancelled_at is not null then
    perform app.jobs_fail('no_request', 'No cancellation is waiting for this job.');
  end if;
  if p_approve then
    perform app.jobs_do_cancel(v_job, v_job.cancel_reason, v_job.cancel_reason_text, 'cancelled', v_job.cancel_category_id);
  else
    update public.jobs set cancel_requested_at = null, cancel_requested_by = null, cancel_reason = null, cancel_reason_text = null,
                           cancel_category_id = null
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_rejected', v_job.stage_id, v_job.stage_id, null, p_note);
  end if;
end;
$$;


-- The Owner keeps the list (like every company setting). Categories are never deleted.
create or replace function app.jobs_save_cancel_category(p jsonb) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_name   text := nullif(btrim(p ->> 'name'), '');
  v_tenant uuid := app.current_tenant_id();
begin
  if not app.is_owner() then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change the cancel reasons.', '42501');
  end if;
  if v_name is null or char_length(v_name) > 60 then
    perform app.jobs_fail('category_name_invalid', 'Give the reason a name (up to 60 letters).');
  end if;
  if exists (select 1 from public.job_cancel_categories c where c.tenant_id = v_tenant
             and lower(btrim(c.name)) = lower(v_name) and c.id is distinct from v_id) then
    perform app.jobs_fail('category_name_taken', 'There is already a reason with this name.');
  end if;
  if v_id is null then
    insert into public.job_cancel_categories (tenant_id, name, is_text_required, is_active, sort_order)
    values (v_tenant, v_name, coalesce((p ->> 'is_text_required')::boolean, false),
            coalesce((p ->> 'is_active')::boolean, true),
            coalesce((p ->> 'sort_order')::integer,
                     (select coalesce(max(c.sort_order), 0) + 10 from public.job_cancel_categories c where c.tenant_id = v_tenant)))
    returning id into v_id;
  else
    update public.job_cancel_categories c
    set name = v_name,
        is_text_required = coalesce((p ->> 'is_text_required')::boolean, c.is_text_required),
        is_active = coalesce((p ->> 'is_active')::boolean, c.is_active),
        sort_order = coalesce((p ->> 'sort_order')::integer, c.sort_order)
    where c.tenant_id = v_tenant and c.id = v_id;
    if not found then
      perform app.jobs_fail('not_found', 'Reason not found.', 'P0002');
    end if;
  end if;
  if not exists (select 1 from public.job_cancel_categories c where c.tenant_id = v_tenant and c.is_active) then
    perform app.jobs_fail('category_last_active', 'Keep at least one reason switched on.');
  end if;
  return v_id;
end;
$$;


-- The server door gains three actions: cancel with a category, a lead's location, the cancel list.

create or replace function public.jobs_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_job  uuid;
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_job := nullif(v ->> 'job_id', '')::uuid;

  case p_action
    when 'create_first_entry' then
      v_out := public.create_first_entry(v -> 'entry');
    when 'create_quick_entry' then
      v_out := public.create_quick_entry((v ->> 'button_id')::uuid, (v ->> 'branch_id')::uuid, v ->> 'mobile',
                                         coalesce((v ->> 'is_number_pending')::boolean, false), v ->> 'customer_name',
                                         v ->> 'duplicate_reason');
    when 'confirm_pending_lead' then
      perform public.confirm_pending_lead(v_job);
    when 'move_job_stage' then
      perform public.move_job_stage(v_job, (v ->> 'stage_id')::uuid, v ->> 'reason_text');
    when 'decide_verification' then
      perform public.decide_verification(v_job, (v ->> 'approve')::boolean, v ->> 'note',
                                         coalesce(v ->> 'reject_outcome', 'cancel'));
    when 'cancel_job' then
      v_out := to_jsonb(public.cancel_job(v_job, v ->> 'reason', v ->> 'reason_text'));
    when 'cancel_job_category' then
      v_out := to_jsonb(public.cancel_job_category(v_job, (v ->> 'category_id')::uuid, v ->> 'reason_text'));
    when 'set_lead_location' then
      perform public.set_lead_location(v_job, v ->> 'kind', v ->> 'link');
    when 'save_cancel_category' then
      v_out := to_jsonb(app.jobs_save_cancel_category(v -> 'category'));
    when 'decide_cancellation' then
      perform public.decide_cancellation(v_job, (v ->> 'approve')::boolean, v ->> 'note');
    when 'set_job_dispatch' then
      perform public.set_job_dispatch(v_job, v -> 'dispatch');
    when 'update_job_request' then
      perform public.update_job_request(v_job, v -> 'patch');
    when 'set_job_mobile' then
      v_out := to_jsonb(public.set_job_mobile(v_job, v ->> 'mobile'));
    when 'set_job_custom_value' then
      perform public.set_job_custom_value(v_job, (v ->> 'field_id')::uuid, v -> 'value', v ->> 'reason');
    when 'add_job_attachment' then
      v_out := to_jsonb(public.add_job_attachment(v_job, v ->> 'purpose', v ->> 'storage_path', v ->> 'file_name',
                                                  v ->> 'mime_type', (v ->> 'size_bytes')::integer));
    when 'restore_recycle_bin_item' then
      perform public.restore_recycle_bin_item((v ->> 'item_id')::uuid);
    when 'save_job_settings' then
      -- Company job rules (DL-011, DL-012): the Owner only, as for every company setting.
      if not app.is_owner() then
        perform app.jobs_fail('not_allowed', 'Only the Owner can change the job rules.', '42501');
      end if;
      update public.tenant_settings
      set pending_auto_cancel_at = (v ->> 'auto_cancel_at')::time,
          is_completion_assigned_only = (v ->> 'is_completion_assigned_only')::boolean
      where tenant_id = app.current_tenant_id();
    else
      perform app.jobs_fail('value_invalid', 'Unknown job action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;


-- Board: the person's name (else the number holder's), the number to dial, how the location came.

create or replace function public.workspace_board(p_workspace_id uuid, p_branch_id uuid default null) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'server_time', now(),
    'stages', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour) order by s.sort_order)
      from public.workspace_stages s
      where s.tenant_id = (select app.current_tenant_id()) and s.workspace_id = p_workspace_id
        and not s.is_hidden and s.tag not in ('completed', 'cancelled')), '[]'::jsonb),
    'jobs', coalesce((
      with dir as materialized (select d.id, d.full_name from public.staff_directory() d)
      select jsonb_agg(jsonb_build_object(
               'id', j.id, 'job_number', j.job_number, 'branch_id', j.branch_id, 'stage_id', j.stage_id,
               'is_pending_lead', j.is_pending_lead, 'is_number_pending', j.is_number_pending,
               'is_deferred', j.is_deferred, 'call_back_on', j.call_back_on, 'trip_id', j.trip_id,
               'cancel_requested', j.cancel_requested_at is not null,
               'needs_text', left(j.needs_text, 140), 'requested_on', j.requested_on, 'requested_window', j.requested_window,
               'order_source', j.order_source,
               'entered_at', j.created_at, 'stage_changed_at', j.stage_changed_at,
               'customer_name', coalesce(p.name, c.name),
               'holder_name', case when p.id is not null then c.name end,
               'customer_mobile', c.mobile,
               'location_kind', j.location_kind,
               'has_location_link', j.location_link is not null,
               'assigned_name', (select sp.full_name from public.job_assignments a
                                 join dir sp on sp.id = a.staff_id
                                 where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
                                   and a.assignment_role = 'assigned' limit 1))
             order by j.is_pending_lead desc, j.created_at, j.job_number)
      from public.jobs j
      left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
      left join public.customer_people p on p.tenant_id = j.tenant_id and p.id = j.person_id
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at is null and j.cancelled_at is null), '[]'::jsonb),
    'completed_today', (
      select count(*) from public.jobs j
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at >= (select date_trunc('day', now() at time zone ts.time_zone) at time zone ts.time_zone
                               from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id())))
  )
$$;

-- Names come from public.staff_directory(), as PR 28 (DL-170) fixed: a receptionist may not read
-- other staff profiles, so reading staff_profiles left "Assigned" blank and history as "System".
create or replace function public.job_sheet(p_job_id uuid) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'job', to_jsonb(j) - 'tenant_id',
    'workspace', (select jsonb_build_object('id', w.id, 'name', w.display_name, 'type', w.workspace_type,
                                            'proof_of_delivery', w.proof_of_delivery, 'is_team_allowed', w.is_team_allowed,
                                            'is_lead_worker_used', w.is_lead_worker_used)
                  from public.workspaces w where w.tenant_id = j.tenant_id and w.id = j.workspace_id),
    'branch_name', (select b.name from public.branches b where b.tenant_id = j.tenant_id and b.id = j.branch_id),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = j.tenant_id and c.id = j.customer_id),
    'person', (select jsonb_build_object('id', p.id, 'name', p.name, 'relation', p.relation)
               from public.customer_people p where p.tenant_id = j.tenant_id and p.id = j.person_id),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'relation', p.relation)
                                         order by p.created_at)
                        from public.customer_people p where p.tenant_id = j.tenant_id and p.customer_id = j.customer_id
                          and p.is_active and p.erased_at is null), '[]'::jsonb),
    'cancel_category', (select c.name from public.job_cancel_categories c
                        where c.tenant_id = j.tenant_id and c.id = j.cancel_category_id),
    'external_driver', (select jsonb_build_object('name', d.name) from public.external_drivers d
                        where d.tenant_id = j.tenant_id and d.id = j.external_driver_id),
    'address', (select jsonb_build_object('id', a.id, 'address_text', a.address_text, 'landmark', a.landmark,
                                          'pin_code', a.pin_code, 'map_link', a.map_link,
                                          'latitude', a.latitude, 'longitude', a.longitude)
                from public.customer_addresses a where a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null),
    'stages', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour,
                                                   'sort_order', s.sort_order, 'is_hidden', s.is_hidden) order by s.sort_order)
               from public.workspace_stages s where s.tenant_id = j.tenant_id and s.workspace_id = j.workspace_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('event', h.event, 'from_stage_id', h.from_stage_id,
                                                              'to_stage_id', h.to_stage_id, 'reason', h.reason,
                                                              'reason_text', h.reason_text, 'at', h.created_at,
                                                              'by', (select sd.full_name from public.staff_directory() sd where sd.id = h.created_by))
                                           order by h.created_at, h.id)
                         from public.job_stage_history h where h.tenant_id = j.tenant_id and h.job_id = j.id), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'role', a.assignment_role,
                                                          'is_lead_worker', a.is_lead_worker,
                                                          'name', (select sd.full_name from public.staff_directory() sd where sd.id = a.staff_id))
                                       order by a.assignment_role, a.created_at)
                      from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null), '[]'::jsonb),
    'fields', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'label', f.label, 'type', f.field_type, 'options', f.options,
                                                            'required_before_stage_id', f.required_before_stage_id,
                                                            'value', (select coalesce(to_jsonb(v.value_text), to_jsonb(v.value_number),
                                                                                      to_jsonb(v.value_date), to_jsonb(v.value_bool),
                                                                                      to_jsonb(v.value_attachment_id))
                                                                      from public.job_custom_values v
                                                                      where v.tenant_id = j.tenant_id and v.job_id = j.id
                                                                        and v.field_id = f.id and v.deleted_at is null))
                                         order by f.sort_order, f.label)
                        from public.workspace_custom_fields f
                        where f.tenant_id = j.tenant_id and f.workspace_id = j.workspace_id and f.is_active
                          and ((select app.has_permission('jobs.view_queue')) or f.is_visible_to_field)), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'purpose', a.purpose, 'file_name', a.file_name,
                                                           'storage_path', a.storage_path, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                         and a.deleted_at is null and a.erased_at is null), '[]'::jsonb),
    'trip_jobs', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'job_number', t.job_number) order by t.job_number)
                           from public.jobs t where t.tenant_id = j.tenant_id and t.trip_id = j.trip_id and t.id <> j.id), '[]'::jsonb),
    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
    'can_edit', app.jobs_can_edit(j)
  )
  from public.jobs j
  where j.tenant_id = (select app.current_tenant_id()) and j.id = p_job_id
$$;


-- Field app: the job's own link from first entry (DL-321), and the person's name.

create or replace function public.field_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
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
                                          'map_link', v_job.location_link, 'latitude', a.latitude, 'longitude', a.longitude)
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


-- Anonymise also clears the people under the number and the jobs' location links.

create or replace function public.anonymise_customer(p_customer_id uuid, p_reason text, p_confirm text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.anonymise', p_customer_id, coalesce(p_reason, ''));
  v_staff  uuid := app.current_staff_id();
  v_label  text;
  v_ids    uuid[];
  v_paths  text[];
  v_counts jsonb;
begin
  if p_confirm is distinct from 'REMOVE' then
    raise exception 'Type REMOVE to confirm.' using errcode = '23514';
  end if;
  perform 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id for update;
  if app.customer_status(v_tenant, p_customer_id) <> 'active' then
    raise exception 'Only an active customer can be removed. Remove the record it was merged into.' using errcode = '42501';
  end if;

  select ts.customer_label_singular into v_label from public.tenant_settings ts where ts.tenant_id = v_tenant;
  select array_agg(c.id) into v_ids from public.customers c
  where c.tenant_id = v_tenant and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id);

  update public.customer_addresses a
  set address_text = 'Removed', label_text = null, map_link = null, landmark = null, pin_code = null,
      latitude = null, longitude = null, location_source = null, is_default = false, erased_at = now()
  where a.tenant_id = v_tenant and a.customer_id = any (v_ids) and a.erased_at is null;

  update public.customer_people p set name = 'Removed', relation = null, is_active = false, erased_at = now()
  where p.tenant_id = v_tenant and p.customer_id = any (v_ids) and p.erased_at is null;

  update public.jobs j set location_link = null
  where j.tenant_id = v_tenant and j.customer_id = any (v_ids) and j.location_link is not null;

  update public.customer_notes n set body = '', erased_at = now()
  where n.tenant_id = v_tenant and n.customer_id = any (v_ids) and n.erased_at is null;

  -- Files: the record keeps no name (stored paths are a random id only), and each file is queued
  -- for removal from storage, including files already soft-deleted to the recycle bin.
  with erased as (
    update public.attachments f set file_name = null, erased_at = now()
    where f.tenant_id = v_tenant and f.customer_id = any (v_ids) and f.erased_at is null
    returning f.id, f.customer_id, f.storage_path
  ), queued as (
    insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
    select v_tenant, e.id, e.customer_id, e.storage_path, v_staff from erased e
    on conflict (bucket, storage_path) do nothing
    returning storage_path
  )
  select coalesce(array_agg(storage_path), '{}') into v_paths from queued;

  update public.customers c
  set name = 'Removed ' || coalesce(v_label, 'Customer'), mobile = null, alternate_phone = null,
      date_of_birth = null, gender = 'not_given'
  where c.tenant_id = v_tenant and c.id = any (v_ids) and c.id <> p_customer_id;

  update public.customers c
  set name = 'Removed ' || coalesce(v_label, 'Customer'), mobile = null, alternate_phone = null,
      date_of_birth = null, gender = 'not_given', status = 'anonymised', anonymised_at = now(), anonymised_by = v_staff
  where c.tenant_id = v_tenant and c.id = p_customer_id;

  v_counts := app.customer_reference_counts(v_tenant, p_customer_id);
  perform app.log_activity(v_tenant, 'customers.customer.anonymised', 'customers', p_customer_id, null,
    jsonb_build_object('status', 'active'),
    jsonb_build_object('status', 'anonymised', 'reason', btrim(p_reason),
                       'records_cleared', cardinality(v_ids), 'files_removed', cardinality(v_paths),
                       'records_kept', v_counts));
  return jsonb_build_object('customer_id', p_customer_id, 'storage_paths', to_jsonb(v_paths));
end;
$$;


-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.tg_jobs_person_matches(), app.tg_jobs_location_locked(), app.create_default_cancel_categories(uuid),
  app.tg_tenants_cancel_categories(), app.jobs_entry_person(uuid, uuid, uuid, text, text),
  app.jobs_do_cancel(public.jobs, text, text, text, uuid), app.jobs_do_cancel(public.jobs, text, text, text),
  app.jobs_cancel_history_text(uuid, text, uuid, text), app.jobs_cancel(uuid, text, text, uuid),
  app.jobs_save_cancel_category(jsonb), app.jobs_create_entry(jsonb, uuid)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.set_lead_location(uuid, text, text), public.cancel_job_category(uuid, uuid, text),
  public.cancel_job(uuid, text, text), public.decide_cancellation(uuid, boolean, text)
from public, anon, authenticated;
grant execute on function public.set_lead_location(uuid, text, text), public.cancel_job_category(uuid, uuid, text),
  public.cancel_job(uuid, text, text), public.decide_cancellation(uuid, boolean, text)
to service_role;
