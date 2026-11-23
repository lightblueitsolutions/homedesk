-- Phase 2 step 3: Leads & Follow-ups (Phase 2 section 4, Module 10). DL-600 to DL-612.
--
-- Step 1 (PR 27) made the tables (leads, lead_calls, follow_up_items), their read rules and the
-- database rules. This step adds the logic only, and touches no other module's table:
--   * reads, run as the signed-in person under the tables' row level security:
--       public.leads_list(args)         My leads (own) and All leads (with filters)
--       public.lead_detail(lead)        the call screen: the lead, its calls, the "Already a
--                                       customer" note
--       public.follow_up_list(args)     everything due a call today: lead calls, deferred first
--                                       entries, and open follow-up items of any kind
--       public.lead_owner_options(branch) staff who may own leads in a branch (for import/assign)
--   * one server-only door, public.leads_action(session, ip, action, args), that adds, imports,
--     edits and reassigns leads, records calls with the lead outcomes on leads and on follow-up
--     items, and links a converted lead or item to the job its First entry made.
--
-- Who may do what (Phase 2 sections 4.1, 4.3, 12):
--   "Work leads (own)"            add a lead for themselves, work (call, edit) their own leads
--   "Import and assign leads"     in the branches they can see: import, add for anyone, edit any
--                                 field, reassign, and work every lead (BM and OW: "all of their
--                                 branches")
--   Follow-up items               the person the item is assigned to, and the desk of the branch
--                                 (same rule as the item's read rule)
-- Nothing here writes a job, a customer, a payment or any money row. A lead converts through the
-- normal First entry (jobs module), and only then is linked to the job it made (DL-603).

-- ===========================================================================
-- Helpers
-- ===========================================================================

-- Branches where the signed-in person manages leads ("Import and assign leads").
create or replace function app.leads_manage_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select app.branch_ids_with('leads.import_assign')
$$;

comment on function app.leads_manage_branch_ids() is
  'Branches where the signed-in person may import, assign and work every lead (Import and assign leads).';

-- The end of the company's "today" (start of tomorrow in the company's time zone).
create or replace function app.leads_end_of_today(p_tenant_id uuid) returns timestamptz
language sql stable security definer
set search_path = ''
as $$
  select ((app.tenant_today(p_tenant_id) + 1)::timestamp at time zone ts.time_zone)
  from public.tenant_settings ts where ts.tenant_id = p_tenant_id
$$;

-- The company's "today" (trusted wrapper, so the reads that run as the signed-in person can use it).
create or replace function app.leads_today(p_tenant_id uuid) returns date
language sql stable security definer
set search_path = ''
as $$
  select app.tenant_today(p_tenant_id)
$$;

-- National digits of a typed mobile for the signed-in person's company, or null when not valid.
create or replace function app.leads_mobile(p_tenant_id uuid, p_mobile text) returns text
language plpgsql stable
set search_path = ''
as $$
declare
  v_cc     text := app.tenant_phone_country_code(p_tenant_id);
  v_mobile text := app.normalise_phone(p_mobile, v_cc);
begin
  if v_mobile is null or v_mobile !~ '^[0-9]{6,15}$' or not app.phone_is_valid(v_mobile, v_cc) then
    return null;
  end if;
  return v_mobile;
end;
$$;

-- The active customer with this mobile in the signed-in person's company, and their last job
-- ("Already a customer — last job on …", Phase 2 section 4.2). Answers only people who work leads,
-- and only about their own company (the one-per-mobile rule already tells the desk the same).
create or replace function app.leads_customer_note(p_mobile text) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('customer_id', c.id, 'last_job_at', c.last_job_at)
  from public.customers c
  where c.tenant_id = app.current_tenant_id() and c.mobile = p_mobile and c.status = 'active'
    and (app.has_permission('leads.work_own') or app.has_permission('leads.import_assign'))
$$;

comment on function app.leads_customer_note(text) is
  'The active customer with this mobile and their last job date, for the Already a customer note. Own company only.';

-- May the signed-in person work this lead (call it, edit its details)? Its owner, or someone who
-- manages leads in its branch.
create or replace function app.leads_can_work(p_lead public.leads) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_lead.tenant_id = app.current_tenant_id()
     and (p_lead.owner_staff_id = app.current_staff_id()
          or p_lead.branch_id = any (app.leads_manage_branch_ids()))
$$;

-- May the signed-in person call this follow-up item? The person it is assigned to, and the desk of
-- the branch (the item's read rule).
create or replace function app.leads_can_work_item(p_item public.follow_up_items) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_item.tenant_id = app.current_tenant_id()
     and (p_item.assigned_staff_id = app.current_staff_id()
          or p_item.branch_id = any (app.branch_ids_with('jobs.view_queue'))
          or p_item.branch_id = any (app.leads_manage_branch_ids()))
$$;

-- Follow-up items called with the lead outcomes (Phase 2 sections 4.4 and 6: win-back and
-- declined-recurring call-backs; reminder-plan and next-step calls too, DL-606). The other kinds
-- (recurring confirm calls, plan expiry messages) are handled on their own screens (step 4).
create or replace function app.leads_item_kinds() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['win_back', 'declined_recurring_callback', 'reminder_plan_call', 'next_step_call']
$$;

-- Staff who may own leads in a branch: active, working in or managing the branch, with "Work
-- leads (own)" (or the Owner).
create or replace function app.leads_owner_ok(p_tenant_id uuid, p_branch_id uuid, p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app.branch_staff_with(p_tenant_id, p_branch_id, 'leads.work_own') s where s = p_staff_id)
$$;

-- A lead of the caller's company that the caller may work, locked for the change.
create or replace function app.leads_load(p_lead_id uuid) returns public.leads
language plpgsql
set search_path = ''
as $$
declare
  v_lead public.leads;
begin
  select * into v_lead from public.leads l
  where l.id = p_lead_id and l.tenant_id = app.current_tenant_id()
  for update;
  if v_lead.id is null or not app.leads_can_work(v_lead) then
    perform app.jobs_fail('lead_not_found', 'This lead is not one of yours.', '42501');
  end if;
  return v_lead;
end;
$$;

-- An open follow-up item the caller may call, locked for the change.
create or replace function app.leads_load_item(p_item_id uuid) returns public.follow_up_items
language plpgsql
set search_path = ''
as $$
declare
  v_item public.follow_up_items;
begin
  select * into v_item from public.follow_up_items f
  where f.id = p_item_id and f.tenant_id = app.current_tenant_id()
  for update;
  if v_item.id is null or not app.leads_can_work_item(v_item) then
    perform app.jobs_fail('item_not_found', 'This call is not on your list.', '42501');
  end if;
  if v_item.status <> 'open' then
    perform app.jobs_fail('item_closed', 'This call is already done.');
  end if;
  if not (v_item.kind = any (app.leads_item_kinds())) then
    perform app.jobs_fail('item_kind_invalid', 'This item is handled on its own screen.');
  end if;
  return v_item;
end;
$$;

-- Optional text field from args: trimmed, null when empty, refused when too long.
create or replace function app.leads_text(p_args jsonb, p_key text, p_max integer) returns text
language plpgsql
set search_path = ''
as $$
declare
  v text := nullif(btrim(p_args ->> p_key), '');
begin
  if v is not null and char_length(v) > p_max then
    perform app.jobs_fail('text_too_long', 'A text is too long.');
  end if;
  return v;
end;
$$;

-- A next call time from args: null when absent; refused in the past (5 minutes grace) or more than
-- a year ahead.
create or replace function app.leads_next_call(p_args jsonb) returns timestamptz
language plpgsql
set search_path = ''
as $$
declare
  v timestamptz := nullif(p_args ->> 'next_call_at', '')::timestamptz;
begin
  if v is not null and (v < now() - interval '5 minutes' or v > now() + interval '366 days') then
    perform app.jobs_fail('next_call_invalid', 'Choose a call time from now to a year ahead.');
  end if;
  return v;
end;
$$;

-- ===========================================================================
-- Actions (run only through leads_action)
-- ===========================================================================

-- Add one lead (walk-in enquiry, referral, campaign...). With "Work leads (own)" the lead is the
-- caller's own; with "Import and assign leads" in the branch, for anyone who may own leads there.
create or replace function app.leads_add(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller  record;
  v_branch  uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_owner   uuid := coalesce(nullif(p ->> 'owner_staff_id', '')::uuid, app.current_staff_id());
  v_mobile  text;
  v_ws      uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_source  text := coalesce(nullif(p ->> 'source', ''), 'walk_in_enquiry');
  v_lead    public.leads;
  v_manager boolean;
begin
  select * into v_caller from app.jobs_caller();
  if v_branch is null or not app.can_see_branch(v_branch) then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  v_manager := v_branch = any (app.leads_manage_branch_ids());
  if not v_manager and not app.has_permission('leads.work_own') then
    perform app.jobs_fail('not_allowed', 'You cannot add leads.', '42501');
  end if;
  if v_owner <> v_caller.staff_id and not v_manager then
    perform app.jobs_fail('not_allowed', 'Only a manager can give a lead to someone else.', '42501');
  end if;
  if not app.leads_owner_ok(v_caller.tenant_id, v_branch, v_owner) then
    perform app.jobs_fail('owner_invalid', 'Choose someone who works leads in this branch.');
  end if;
  if v_source not in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other') then
    perform app.jobs_fail('source_invalid', 'Choose where the lead came from.');
  end if;
  v_mobile := app.leads_mobile(v_caller.tenant_id, p ->> 'mobile');
  if v_mobile is null then
    perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
  end if;
  if v_ws is not null and not exists (select 1 from public.workspaces w
                                      where w.tenant_id = v_caller.tenant_id and w.id = v_ws and w.is_active) then
    perform app.jobs_fail('workspace_invalid', 'Choose one of the company''s workspaces.');
  end if;
  if (p ->> 'pin_code') is not null and nullif(btrim(p ->> 'pin_code'), '') !~ '^[0-9A-Za-z -]{3,10}$' then
    perform app.jobs_fail('pin_invalid', 'Enter a valid pin code.');
  end if;

  begin
    insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                              interested_workspace_id, source, campaign_name, next_call_at, notes, customer_id,
                              created_by)
    values (v_caller.tenant_id, v_branch, v_owner, v_mobile, app.leads_text(p, 'name', 120),
            app.leads_text(p, 'area_text', 120), nullif(btrim(p ->> 'pin_code'), ''), v_ws, v_source,
            app.leads_text(p, 'campaign_name', 120), coalesce(app.leads_next_call(p), now()),
            app.leads_text(p, 'notes', 2000), (app.leads_customer_note(v_mobile) ->> 'customer_id')::uuid,
            v_caller.staff_id)
    returning * into v_lead;
  exception when unique_violation then
    perform app.jobs_fail('lead_exists', 'This mobile is already an open lead.');
  end;
  return jsonb_build_object('lead_id', v_lead.id);
end;
$$;

-- Import (Phase 2 section 4.5): up to 5,000 rows already read from the CSV or Excel file by the
-- server. Rows with a bad mobile or field are listed, not imported; duplicate mobiles inside the
-- file are merged into one lead (first row first, empty fields filled from later rows); mobiles that
-- are already open leads are skipped and listed. New leads are given round-robin to the chosen
-- staff, in file order.
-- p: branch_id, owner_staff_ids[], source, campaign_name, file_name, workspace_id,
--    rows[{row, mobile, name, area_text, pin_code, notes}]
create or replace function app.leads_import(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_branch   uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_owners   uuid[];
  v_n        integer;
  v_source   text := coalesce(nullif(p ->> 'source', ''), 'import');
  v_campaign text := coalesce(app.leads_text(p, 'campaign_name', 120), left(app.leads_text(p, 'file_name', 255), 120));
  v_ws       uuid := nullif(p ->> 'workspace_id', '')::uuid;
  -- A large file arrives in parts (DL-611): the later parts carry the first part's batch and how
  -- many leads the earlier parts made, so one file stays one batch and the round-robin continues.
  v_batch    uuid := coalesce(nullif(p ->> 'batch_id', '')::uuid, gen_random_uuid());
  v_offset   integer := coalesce(nullif(p ->> 'rr_offset', '')::integer, 0);
  v_cc       text;
  v_rows     integer := jsonb_array_length(coalesce(p -> 'rows', '[]'));
  v_invalid  jsonb;
  v_skipped  jsonb;
  v_created  integer;
  v_merged   integer;
  v_raced    integer;
  v_checked  jsonb;
  v_merged_rows jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if v_branch is null or not (v_branch = any (app.leads_manage_branch_ids())) then
    perform app.jobs_fail('not_allowed', 'You cannot import leads into this branch.', '42501');
  end if;
  if v_rows = 0 then
    perform app.jobs_fail('rows_required', 'The file has no rows.');
  end if;
  if v_rows > 5000 then
    perform app.jobs_fail('too_many_rows', 'A file can have up to 5,000 rows.');
  end if;
  if v_offset < 0 or v_offset > 5000 then
    perform app.jobs_fail('value_invalid', 'A value is not valid.');
  end if;
  -- A batch belongs to one person and one branch: a later part cannot join someone else's import.
  if exists (select 1 from public.leads l
             where l.tenant_id = v_caller.tenant_id and l.import_batch_id = v_batch
               and (l.created_by is distinct from v_caller.staff_id or l.branch_id <> v_branch)) then
    perform app.jobs_fail('value_invalid', 'A value is not valid.');
  end if;
  -- The chosen staff in the order they were chosen (round-robin follows it), each once.
  select coalesce(array_agg(o.id order by o.first_at), '{}') into v_owners
  from (select x.v::uuid as id, min(x.n) as first_at
        from jsonb_array_elements_text(coalesce(p -> 'owner_staff_ids', '[]')) with ordinality as x(v, n)
        group by x.v::uuid) o;
  v_n := cardinality(v_owners);
  if v_n = 0 or v_n > 50 then
    perform app.jobs_fail('owner_invalid', 'Choose who will call these leads.');
  end if;
  if exists (select 1 from unnest(v_owners) o where not app.leads_owner_ok(v_caller.tenant_id, v_branch, o)) then
    perform app.jobs_fail('owner_invalid', 'Choose people who work leads in this branch.');
  end if;
  if v_source not in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other') then
    perform app.jobs_fail('source_invalid', 'Choose where the leads came from.');
  end if;
  if v_ws is not null and not exists (select 1 from public.workspaces w
                                      where w.tenant_id = v_caller.tenant_id and w.id = v_ws and w.is_active) then
    perform app.jobs_fail('workspace_invalid', 'Choose one of the company''s workspaces.');
  end if;
  v_cc := app.tenant_phone_country_code(v_caller.tenant_id);

  -- Every row checked (no temporary tables: the rows travel as jsonb between the steps).
  select coalesce(jsonb_agg(jsonb_build_object(
           'ord', r.ord, 'row', coalesce(nullif(r.v ->> 'row', '')::integer, r.ord::integer + 1),
           'mobile', m.mobile, 'name', x.name, 'area_text', x.area_text, 'pin_code', x.pin_code, 'notes', x.notes,
           'problem', case
             when m.mobile is null or m.mobile !~ '^[0-9]{6,15}$' or not app.phone_is_valid(m.mobile, v_cc) then 'mobile_invalid'
             when char_length(x.name) > 120 or char_length(x.area_text) > 120 then 'text_too_long'
             when char_length(x.notes) > 2000 then 'text_too_long'
             when x.pin_code !~ '^[0-9A-Za-z -]{3,10}$' then 'pin_invalid'
           end) order by r.ord), '[]')
  into v_checked
  from jsonb_array_elements(p -> 'rows') with ordinality as r(v, ord)
  cross join lateral (select nullif(btrim(r.v ->> 'name'), '') as name,
                             nullif(btrim(r.v ->> 'area_text'), '') as area_text,
                             nullif(btrim(r.v ->> 'pin_code'), '') as pin_code,
                             nullif(btrim(r.v ->> 'notes'), '') as notes) x
  cross join lateral (select app.normalise_phone(r.v ->> 'mobile', v_cc) as mobile) m;

  select coalesce(jsonb_agg(jsonb_build_object('row', c ->> 'row', 'mobile', c ->> 'mobile', 'problem', c ->> 'problem')
                            order by (c ->> 'ord')::integer), '[]')
  into v_invalid from jsonb_array_elements(v_checked) c where c ->> 'problem' is not null;

  -- One lead per mobile: the first row, with empty fields filled from the later rows.
  select coalesce(jsonb_agg(g order by (g ->> 'ord')::integer), '[]') into v_merged_rows
  from (
    select jsonb_build_object(
             'ord', min(c.ord), 'row', (array_agg(c."row" order by c.ord))[1], 'mobile', c.mobile,
             'name', (array_agg(c.name order by c.ord) filter (where c.name is not null))[1],
             'area_text', (array_agg(c.area_text order by c.ord) filter (where c.area_text is not null))[1],
             'pin_code', (array_agg(c.pin_code order by c.ord) filter (where c.pin_code is not null))[1],
             'notes', (array_agg(c.notes order by c.ord) filter (where c.notes is not null))[1],
             'n', count(*),
             'is_existing', exists (select 1 from public.leads l where l.tenant_id = v_caller.tenant_id
                                    and l.mobile = c.mobile and l.status in ('new', 'follow_up'))) as g
    from jsonb_to_recordset(v_checked) as c(ord integer, "row" integer, mobile text, name text, area_text text,
                                           pin_code text, notes text, problem text)
    where c.problem is null
    group by c.mobile
  ) grouped;

  select coalesce(sum((g ->> 'n')::integer - 1), 0) into v_merged from jsonb_array_elements(v_merged_rows) g;
  select coalesce(jsonb_agg(jsonb_build_object('row', (g ->> 'row')::integer, 'mobile', g ->> 'mobile')
                            order by (g ->> 'ord')::integer), '[]')
  into v_skipped from jsonb_array_elements(v_merged_rows) g where (g ->> 'is_existing')::boolean;

  with ordered as (
    select m.*, row_number() over (order by m.ord) - 1 as k
    from jsonb_to_recordset(v_merged_rows) as m(ord integer, mobile text, name text, area_text text, pin_code text,
                                                notes text, is_existing boolean)
    where not m.is_existing
  ),
  ins as (
    insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                              interested_workspace_id, source, campaign_name, next_call_at, notes, customer_id,
                              import_batch_id, created_by)
    select v_caller.tenant_id, v_branch, v_owners[((o.k + v_offset) % v_n) + 1], o.mobile, o.name, o.area_text, o.pin_code,
           v_ws, v_source, v_campaign, now(), o.notes,
           (select c.id from public.customers c
            where c.tenant_id = v_caller.tenant_id and c.mobile = o.mobile and c.status = 'active'),
           v_batch, v_caller.staff_id
    from ordered o
    order by o.ord
    on conflict (tenant_id, mobile) where status in ('new', 'follow_up') do nothing
    returning 1
  )
  select count(*) into v_created from ins;

  -- Someone added the same mobile as a lead at the same moment: counted as skipped.
  v_raced := (select count(*) from jsonb_array_elements(v_merged_rows) g where not (g ->> 'is_existing')::boolean)
             - v_created;

  return jsonb_build_object('batch_id', v_batch, 'created', v_created, 'merged', v_merged,
                            'skipped', v_skipped, 'skipped_at_same_time', v_raced, 'invalid', v_invalid);
end;
$$;

-- Edit a lead's details (Phase 2 section 4.2: the owner, BM and OW edit the details; only BM and OW
-- change the owner and the branch). Only open leads change (DL-605).
create or replace function app.leads_update(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_lead    public.leads := app.leads_load(nullif(p ->> 'lead_id', '')::uuid);
  v_manager boolean := v_lead.branch_id = any (app.leads_manage_branch_ids());
  v_mobile  text := v_lead.mobile;
  v_branch  uuid := v_lead.branch_id;
  v_owner   uuid := v_lead.owner_staff_id;
  v_ws      uuid := v_lead.interested_workspace_id;
  v_source  text := v_lead.source;
begin
  if v_lead.status not in ('new', 'follow_up') then
    perform app.jobs_fail('lead_closed', 'This lead is closed.');
  end if;
  if p ? 'mobile' then
    v_mobile := app.leads_mobile(v_lead.tenant_id, p ->> 'mobile');
    if v_mobile is null then
      perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
    end if;
  end if;
  if p ? 'branch_id' or p ? 'owner_staff_id' then
    v_branch := coalesce(nullif(p ->> 'branch_id', '')::uuid, v_lead.branch_id);
    v_owner := coalesce(nullif(p ->> 'owner_staff_id', '')::uuid, v_lead.owner_staff_id);
    if (v_branch <> v_lead.branch_id or v_owner <> v_lead.owner_staff_id)
       and not (v_manager and v_branch = any (app.leads_manage_branch_ids())) then
      perform app.jobs_fail('not_allowed', 'Only a manager can change who owns a lead or its branch.', '42501');
    end if;
    if (v_branch <> v_lead.branch_id or v_owner <> v_lead.owner_staff_id)
       and not app.leads_owner_ok(v_lead.tenant_id, v_branch, v_owner) then
      perform app.jobs_fail('owner_invalid', 'Choose someone who works leads in this branch.');
    end if;
  end if;
  if p ? 'workspace_id' then
    v_ws := nullif(p ->> 'workspace_id', '')::uuid;
    if v_ws is not null and not exists (select 1 from public.workspaces w
                                        where w.tenant_id = v_lead.tenant_id and w.id = v_ws and w.is_active) then
      perform app.jobs_fail('workspace_invalid', 'Choose one of the company''s workspaces.');
    end if;
  end if;
  if p ? 'source' then
    v_source := p ->> 'source';
    if v_source is null or v_source not in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other') then
      perform app.jobs_fail('source_invalid', 'Choose where the lead came from.');
    end if;
  end if;
  if p ? 'pin_code' and nullif(btrim(p ->> 'pin_code'), '') !~ '^[0-9A-Za-z -]{3,10}$' then
    perform app.jobs_fail('pin_invalid', 'Enter a valid pin code.');
  end if;

  begin
    update public.leads set
      mobile = v_mobile,
      branch_id = v_branch,
      owner_staff_id = v_owner,
      interested_workspace_id = v_ws,
      source = v_source,
      name = case when p ? 'name' then app.leads_text(p, 'name', 120) else name end,
      area_text = case when p ? 'area_text' then app.leads_text(p, 'area_text', 120) else area_text end,
      pin_code = case when p ? 'pin_code' then nullif(btrim(p ->> 'pin_code'), '') else pin_code end,
      campaign_name = case when p ? 'campaign_name' then app.leads_text(p, 'campaign_name', 120) else campaign_name end,
      notes = case when p ? 'notes' then app.leads_text(p, 'notes', 2000) else notes end,
      next_call_at = case when p ? 'next_call_at' then app.leads_next_call(p) else next_call_at end,
      customer_id = case when v_mobile <> v_lead.mobile
                         then (app.leads_customer_note(v_mobile) ->> 'customer_id')::uuid else customer_id end
    where tenant_id = v_lead.tenant_id and id = v_lead.id;
  exception when unique_violation then
    perform app.jobs_fail('lead_exists', 'This mobile is already an open lead.');
  end;
  return jsonb_build_object('lead_id', v_lead.id);
end;
$$;

-- Give open leads to someone else (BM and OW, All leads). Up to 500 at a time.
create or replace function app.leads_assign(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_owner  uuid := nullif(p ->> 'owner_staff_id', '')::uuid;
  v_ids    uuid[];
  v_lead   public.leads;
  v_count  integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ids
  from jsonb_array_elements_text(coalesce(p -> 'lead_ids', '[]')) x;
  if cardinality(v_ids) = 0 or cardinality(v_ids) > 500 then
    perform app.jobs_fail('value_invalid', 'Choose from 1 to 500 leads.');
  end if;
  for v_lead in
    select * from public.leads l where l.tenant_id = v_caller.tenant_id and l.id = any (v_ids)
    order by l.id for update
  loop
    if not (v_lead.branch_id = any (app.leads_manage_branch_ids())) then
      perform app.jobs_fail('not_allowed', 'You cannot assign leads in this branch.', '42501');
    end if;
    if v_lead.status not in ('new', 'follow_up') then
      perform app.jobs_fail('lead_closed', 'A closed lead cannot be given to someone else.');
    end if;
    if v_owner is null or not app.leads_owner_ok(v_caller.tenant_id, v_lead.branch_id, v_owner) then
      perform app.jobs_fail('owner_invalid', 'Choose someone who works leads in this branch.');
    end if;
    if v_lead.owner_staff_id <> v_owner then
      update public.leads set owner_staff_id = v_owner where tenant_id = v_lead.tenant_id and id = v_lead.id;
      v_count := v_count + 1;
    end if;
  end loop;
  if (select count(*) from public.leads l where l.tenant_id = v_caller.tenant_id and l.id = any (v_ids))
     <> cardinality(v_ids) then
    perform app.jobs_fail('lead_not_found', 'A lead was not found.', '42501');
  end if;
  return jsonb_build_object('changed', v_count);
end;
$$;

-- A request key already used by the caller's company: the call was saved before (a double tap or a
-- retry). The same answer is returned, nothing is saved twice.
create or replace function app.leads_repeat(p_tenant_id uuid, p_key uuid) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object('call_id', c.id, 'repeat', true)
  from public.lead_calls c where c.tenant_id = p_tenant_id and c.request_key = p_key
$$;

-- Record a call on a lead with its outcome (Phase 2 section 4.3). "Interested — convert now" is
-- recorded by leads_convert once the First entry is saved.
-- p: lead_id, outcome, next_call_at, reason, note, request_key
create or replace function app.leads_record_call(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key      uuid := nullif(p ->> 'request_key', '')::uuid;
  v_outcome  text := p ->> 'outcome';
  v_lead     public.leads;
  v_next     timestamptz;
  v_reason   text := app.leads_text(p, 'reason', 300);
  v_note     text := app.leads_text(p, 'note', 1000);
  v_attempts smallint;
  v_status   text;
  v_call     uuid;
  v_seen     jsonb;
begin
  if v_key is null then
    perform app.jobs_fail('value_invalid', 'Missing request key.', '22023');
  end if;
  v_lead := app.leads_load(nullif(p ->> 'lead_id', '')::uuid);
  v_seen := app.leads_repeat(v_lead.tenant_id, v_key);
  if v_seen is not null then
    return v_seen;
  end if;
  if v_lead.status not in ('new', 'follow_up') then
    perform app.jobs_fail('lead_closed', 'This lead is closed.');
  end if;
  if v_outcome is null or v_outcome not in ('interested_later', 'no_answer', 'not_reachable', 'not_interested',
                                            'wrong_number', 'already_customer') then
    perform app.jobs_fail('outcome_invalid', 'Choose what happened on the call.');
  end if;
  v_next := app.leads_next_call(p);
  v_attempts := v_lead.unanswered_attempts;

  case v_outcome
    when 'interested_later' then
      if v_next is null then
        perform app.jobs_fail('next_call_required', 'Choose when to call again.');
      end if;
      v_status := 'follow_up';
    when 'no_answer', 'not_reachable' then
      v_attempts := v_attempts + 1;
      if v_attempts >= 5 then
        -- After 5 unanswered attempts the lead closes as unreachable (assumption 02-3).
        v_attempts := 5;
        v_status := 'closed_unreachable';
        v_next := null;
      else
        v_status := 'follow_up';
        v_next := coalesce(v_next, now() + interval '1 day');
      end if;
    when 'not_interested' then
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Say why they are not interested.');
      end if;
      v_status := 'closed_not_interested';
      v_next := null;
    when 'wrong_number' then
      v_status := 'closed_invalid';
      v_next := null;
    when 'already_customer' then
      v_status := 'closed_existing_customer';
      v_next := null;
  end case;

  insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, next_call_at, reason, note, request_key, created_by)
  values (v_lead.tenant_id, v_lead.branch_id, v_lead.id, v_outcome, v_next,
          case when v_outcome = 'not_interested' then v_reason end, v_note, v_key, app.current_staff_id())
  returning id into v_call;

  update public.leads set
    status = v_status,
    unanswered_attempts = v_attempts,
    next_call_at = v_next,
    closed_reason = case when v_status = 'closed_not_interested' then v_reason else closed_reason end
  where tenant_id = v_lead.tenant_id and id = v_lead.id;

  return jsonb_build_object('call_id', v_call, 'status', v_status, 'next_call_at', v_next,
                            'unanswered_attempts', v_attempts);
end;
$$;

-- The job a conversion links to: made by the caller in the last 2 hours, not cancelled, not
-- linked to another lead or call, and for this customer's mobile (lead) or customer (item).
create or replace function app.leads_check_job(p_tenant_id uuid, p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = p_job_id;
  if v_job.id is null or v_job.created_by is distinct from app.current_staff_id()
     or v_job.created_at < now() - interval '2 hours' or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_invalid', 'Link the job you have just entered.');
  end if;
  if exists (select 1 from public.leads l where l.tenant_id = p_tenant_id and l.converted_job_id = p_job_id)
     or exists (select 1 from public.lead_calls c where c.tenant_id = p_tenant_id and c.converted_job_id = p_job_id) then
    perform app.jobs_fail('job_linked', 'This job is already linked to a lead.');
  end if;
  return v_job;
end;
$$;

-- "Interested — convert now" (Phase 2 section 4.3): the First entry is saved first (jobs module,
-- with all its own checks); this links the lead to the job it made, records the call and closes
-- the lead as Converted. Converting credits the lead owner ("lead converted", scorecards, step 9).
-- p: lead_id, job_id, request_key, note
create or replace function app.leads_convert(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key  uuid := nullif(p ->> 'request_key', '')::uuid;
  v_lead public.leads;
  v_job  public.jobs;
  v_call uuid;
  v_seen jsonb;
begin
  if v_key is null then
    perform app.jobs_fail('value_invalid', 'Missing request key.', '22023');
  end if;
  v_lead := app.leads_load(nullif(p ->> 'lead_id', '')::uuid);
  v_seen := app.leads_repeat(v_lead.tenant_id, v_key);
  if v_seen is not null then
    return v_seen;
  end if;
  if v_lead.status not in ('new', 'follow_up') then
    perform app.jobs_fail('lead_closed', 'This lead is closed.');
  end if;
  v_job := app.leads_check_job(v_lead.tenant_id, nullif(p ->> 'job_id', '')::uuid);
  if not exists (select 1 from public.customers c
                 where c.tenant_id = v_lead.tenant_id and c.id = v_job.customer_id and c.mobile = v_lead.mobile) then
    perform app.jobs_fail('job_invalid', 'The job is for another mobile number.');
  end if;

  insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, note, converted_job_id, request_key, created_by)
  values (v_lead.tenant_id, v_lead.branch_id, v_lead.id, 'interested_convert', app.leads_text(p, 'note', 1000),
          v_job.id, v_key, app.current_staff_id())
  returning id into v_call;

  update public.leads set status = 'converted', converted_job_id = v_job.id, converted_at = now(),
                          customer_id = v_job.customer_id, next_call_at = null
  where tenant_id = v_lead.tenant_id and id = v_lead.id;

  return jsonb_build_object('call_id', v_call, 'status', 'converted', 'job_id', v_job.id);
end;
$$;

-- A call on a follow-up item with the lead outcomes (win-back, declined-recurring call-back,
-- reminder-plan and next-step calls). Call later and unanswered calls move the item to the next
-- call time (tomorrow by default) and keep it open; the closing outcomes finish it (DL-606).
-- p: item_id, outcome, next_call_at, reason, note, request_key
create or replace function app.leads_item_call(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key     uuid := nullif(p ->> 'request_key', '')::uuid;
  v_outcome text := p ->> 'outcome';
  v_item    public.follow_up_items;
  v_next    timestamptz;
  v_reason  text := app.leads_text(p, 'reason', 300);
  v_note    text := app.leads_text(p, 'note', 1000);
  v_call    uuid;
  v_seen    jsonb;
begin
  if v_key is null then
    perform app.jobs_fail('value_invalid', 'Missing request key.', '22023');
  end if;
  -- Lock the item first, then look for the same request (a double tap waits here and then gets the
  -- first tap's answer instead of "already done" or a duplicate key error).
  perform 1 from public.follow_up_items f
  where f.id = nullif(p ->> 'item_id', '')::uuid and f.tenant_id = app.current_tenant_id()
  for update;
  v_seen := app.leads_repeat(app.current_tenant_id(), v_key);
  if v_seen is not null then
    return v_seen;
  end if;
  v_item := app.leads_load_item(nullif(p ->> 'item_id', '')::uuid);
  if v_outcome is null or v_outcome not in ('interested_later', 'no_answer', 'not_reachable', 'not_interested',
                                            'wrong_number', 'already_customer') then
    perform app.jobs_fail('outcome_invalid', 'Choose what happened on the call.');
  end if;
  v_next := app.leads_next_call(p);
  if v_outcome = 'interested_later' and v_next is null then
    perform app.jobs_fail('next_call_required', 'Choose when to call again.');
  end if;
  if v_outcome = 'not_interested' and v_reason is null then
    perform app.jobs_fail('reason_required', 'Say why they are not interested.');
  end if;
  if v_outcome in ('no_answer', 'not_reachable') then
    v_next := coalesce(v_next, now() + interval '1 day');
  elsif v_outcome <> 'interested_later' then
    v_next := null;
  end if;

  insert into public.lead_calls (tenant_id, branch_id, follow_up_item_id, outcome, next_call_at, reason, note,
                                 request_key, created_by)
  values (v_item.tenant_id, v_item.branch_id, v_item.id, v_outcome, v_next,
          case when v_outcome = 'not_interested' then v_reason end, v_note, v_key, app.current_staff_id())
  returning id into v_call;

  if v_next is not null then
    update public.follow_up_items set due_at = v_next
    where tenant_id = v_item.tenant_id and id = v_item.id;
  else
    update public.follow_up_items set status = 'done', outcome = v_outcome, done_at = now(),
                                      done_by = app.current_staff_id()
    where tenant_id = v_item.tenant_id and id = v_item.id;
  end if;
  return jsonb_build_object('call_id', v_call, 'status', case when v_next is null then 'done' else 'open' end,
                            'next_call_at', v_next);
end;
$$;

-- "Interested — convert now" on a follow-up item: links the item to the job its First entry made
-- for the same customer, records the call and finishes the item.
-- p: item_id, job_id, request_key, note
create or replace function app.leads_item_convert(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key  uuid := nullif(p ->> 'request_key', '')::uuid;
  v_item public.follow_up_items;
  v_job  public.jobs;
  v_call uuid;
  v_seen jsonb;
begin
  if v_key is null then
    perform app.jobs_fail('value_invalid', 'Missing request key.', '22023');
  end if;
  -- Lock the item first, then look for the same request (a double tap waits here and then gets the
  -- first tap's answer instead of "already done" or a duplicate key error).
  perform 1 from public.follow_up_items f
  where f.id = nullif(p ->> 'item_id', '')::uuid and f.tenant_id = app.current_tenant_id()
  for update;
  v_seen := app.leads_repeat(app.current_tenant_id(), v_key);
  if v_seen is not null then
    return v_seen;
  end if;
  v_item := app.leads_load_item(nullif(p ->> 'item_id', '')::uuid);
  v_job := app.leads_check_job(v_item.tenant_id, nullif(p ->> 'job_id', '')::uuid);
  if app.resolve_merged_customer(v_item.tenant_id, v_job.customer_id)
     is distinct from app.resolve_merged_customer(v_item.tenant_id, v_item.customer_id) then
    perform app.jobs_fail('job_invalid', 'The job is for another customer.');
  end if;

  insert into public.lead_calls (tenant_id, branch_id, follow_up_item_id, outcome, note, converted_job_id,
                                 request_key, created_by)
  values (v_item.tenant_id, v_item.branch_id, v_item.id, 'interested_convert', app.leads_text(p, 'note', 1000),
          v_job.id, v_key, app.current_staff_id())
  returning id into v_call;

  update public.follow_up_items set status = 'done', outcome = 'interested_convert', done_at = now(),
                                    done_by = app.current_staff_id()
  where tenant_id = v_item.tenant_id and id = v_item.id;
  return jsonb_build_object('call_id', v_call, 'status', 'done', 'job_id', v_job.id);
end;
$$;

-- ===========================================================================
-- The server-only door
-- ===========================================================================

create or replace function public.leads_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
  case p_action
    when 'add_lead' then v_out := app.leads_add(v);
    when 'import_leads' then v_out := app.leads_import(v);
    when 'update_lead' then v_out := app.leads_update(v);
    when 'assign_leads' then v_out := app.leads_assign(v);
    when 'record_call' then v_out := app.leads_record_call(v);
    when 'convert_lead' then v_out := app.leads_convert(v);
    when 'item_call' then v_out := app.leads_item_call(v);
    when 'convert_item' then v_out := app.leads_item_convert(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown leads action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.leads_action(uuid, inet, text, jsonb) is
  'Server only: runs one leads or follow-up change as the person of a live session, logging the verified visitor address.';

-- ===========================================================================
-- Reads (as the signed-in person; the tables' row level security decides what they see)
-- ===========================================================================

-- One lead as the screens show it.
create or replace function app.leads_row(p_lead public.leads) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_lead.id, 'mobile', p_lead.mobile, 'name', p_lead.name, 'area_text', p_lead.area_text,
    'pin_code', p_lead.pin_code, 'workspace_id', p_lead.interested_workspace_id,
    'workspace_name', (select w.display_name from public.workspaces w
                       where w.tenant_id = p_lead.tenant_id and w.id = p_lead.interested_workspace_id),
    'source', p_lead.source, 'campaign_name', p_lead.campaign_name, 'status', p_lead.status,
    'unanswered_attempts', p_lead.unanswered_attempts, 'next_call_at', p_lead.next_call_at,
    'notes', p_lead.notes, 'closed_reason', p_lead.closed_reason,
    'owner_staff_id', p_lead.owner_staff_id,
    'owner_name', (select sp.full_name from public.staff_profiles sp
                   where sp.tenant_id = p_lead.tenant_id and sp.id = p_lead.owner_staff_id),
    'branch_id', p_lead.branch_id,
    'branch_name', (select b.name from public.branches b
                    where b.tenant_id = p_lead.tenant_id and b.id = p_lead.branch_id),
    'converted_job_id', p_lead.converted_job_id, 'converted_at', p_lead.converted_at,
    'customer', app.leads_customer_note(p_lead.mobile),
    'created_at', p_lead.created_at)
  where p_lead.tenant_id = app.current_tenant_id()
$$;

-- My leads and All leads (Phase 2 section 4.1).
-- p: view ('mine' | 'all'), status ('open' | 'converted' | 'closed' | 'any'), branch_id, owner_id,
--    source, q (mobile or name), due ('any' | 'today' | 'overdue'), limit (up to 200), offset
create or replace function public.leads_list(p jsonb) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_view   text := coalesce(nullif(p ->> 'view', ''), 'mine');
  v_status text := coalesce(nullif(p ->> 'status', ''), 'open');
  v_branch uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_owner  uuid := nullif(p ->> 'owner_id', '')::uuid;
  v_source text := nullif(p ->> 'source', '');
  v_q      text := nullif(btrim(p ->> 'q'), '');
  v_due    text := coalesce(nullif(p ->> 'due', ''), 'any');
  v_limit  integer := least(greatest(coalesce((p ->> 'limit')::integer, 100), 1), 200);
  v_offset integer := greatest(coalesce((p ->> 'offset')::integer, 0), 0);
  v_eod    timestamptz;
  v_digits text;
  v_rows   jsonb;
  v_total  bigint;
begin
  if v_tenant is null or v_me is null then
    return jsonb_build_object('rows', '[]'::jsonb, 'total', 0);
  end if;
  if v_view = 'all' and cardinality(app.leads_manage_branch_ids()) = 0 then
    return jsonb_build_object('rows', '[]'::jsonb, 'total', 0, 'not_allowed', true);
  end if;
  v_eod := app.leads_end_of_today(v_tenant);
  v_digits := nullif(regexp_replace(coalesce(v_q, ''), '[^0-9]', '', 'g'), '');

  with picked as (
    select l.* from public.leads l
    where l.tenant_id = v_tenant
      and (v_view = 'all' or l.owner_staff_id = v_me)
      and (v_view <> 'all' or l.branch_id = any (app.leads_manage_branch_ids()))
      and case v_status
            when 'open' then l.status in ('new', 'follow_up')
            when 'converted' then l.status = 'converted'
            when 'closed' then l.status like 'closed%'
            when 'any' then true
            else l.status = v_status
          end
      and (v_branch is null or l.branch_id = v_branch)
      and (v_owner is null or l.owner_staff_id = v_owner)
      and (v_source is null or l.source = v_source)
      and (v_q is null
           or (v_digits is not null and char_length(v_digits) >= 3 and l.mobile like '%' || v_digits || '%')
           or l.name ilike '%' || replace(replace(v_q, '%', ''), '_', '') || '%')
      and case v_due
            when 'today' then coalesce(l.next_call_at, l.created_at) < v_eod and l.status in ('new', 'follow_up')
            when 'overdue' then coalesce(l.next_call_at, l.created_at) < now() and l.status in ('new', 'follow_up')
            else true
          end
  ),
  counted as (select count(*) as n from picked),
  page as (
    select * from picked
    order by (status not in ('new', 'follow_up')), coalesce(next_call_at, created_at), created_at, id
    limit v_limit offset v_offset
  )
  select coalesce((select jsonb_agg(app.leads_row(pg) order by (pg.status not in ('new', 'follow_up')),
                                     coalesce(pg.next_call_at, pg.created_at), pg.created_at, pg.id) from page pg), '[]'),
         (select n from counted)
  into v_rows, v_total;

  return jsonb_build_object('rows', v_rows, 'total', v_total, 'limit', v_limit, 'offset', v_offset);
end;
$$;

comment on function public.leads_list(jsonb) is
  'My leads (own, by next call date) and All leads (Import and assign leads: every lead of their branches, with filters).';

-- The call screen: the lead, its calls (newest first), the Already a customer note and the job a
-- converted lead made.
create or replace function public.lead_detail(p_lead_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_lead public.leads;
begin
  select * into v_lead from public.leads l where l.id = p_lead_id and l.tenant_id = app.current_tenant_id();
  if v_lead.id is null then
    return null;
  end if;
  return app.leads_row(v_lead) || jsonb_build_object(
    'can_work', app.leads_can_work(v_lead),
    'can_manage', v_lead.branch_id = any (app.leads_manage_branch_ids()),
    'converted_job_number', (select j.job_number from public.jobs j
                             where j.tenant_id = v_lead.tenant_id and j.id = v_lead.converted_job_id),
    'calls', coalesce((select jsonb_agg(jsonb_build_object(
                         'id', c.id, 'outcome', c.outcome, 'next_call_at', c.next_call_at, 'reason', c.reason,
                         'note', c.note, 'converted_job_id', c.converted_job_id, 'created_at', c.created_at,
                         'by_name', d.full_name) order by c.created_at desc, c.id)
                       from public.lead_calls c
                       left join public.staff_directory() d on d.id = c.created_by
                       where c.tenant_id = v_lead.tenant_id and c.lead_id = v_lead.id), '[]'));
end;
$$;

comment on function public.lead_detail(uuid) is 'One lead for its call screen, with its calls. Null when the person may not see it.';

-- Everything due a call today, in one list (Phase 2 section 4.1): lead calls (next call today or
-- earlier), deferred first entries whose call-back day has come and that are still waiting at the
-- first stage, and open follow-up items of every kind due today or earlier. Overdue first.
-- p: mine (only what is mine: my leads, items given to me, deferred entries I took)
create or replace function public.follow_up_list(p jsonb) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_mine   boolean := coalesce((p ->> 'mine')::boolean, false);
  v_eod    timestamptz;
  v_today  date;
  v_out    jsonb;
begin
  if v_tenant is null or v_me is null then
    return jsonb_build_object('rows', '[]'::jsonb);
  end if;
  v_eod := app.leads_end_of_today(v_tenant);
  v_today := app.leads_today(v_tenant);

  with leads_due as (
    select jsonb_build_object('kind', 'lead', 'id', l.id, 'due_at', coalesce(l.next_call_at, l.created_at),
             'name', l.name, 'mobile', l.mobile, 'branch_id', l.branch_id,
             'workspace_name', (select w.display_name from public.workspaces w
                                where w.tenant_id = l.tenant_id and w.id = l.interested_workspace_id),
             'owner_name', (select d.full_name from public.staff_directory() d where d.id = l.owner_staff_id),
             'attempts', l.unanswered_attempts, 'status', l.status, 'href', '/leads/' || l.id) as r,
           coalesce(l.next_call_at, l.created_at) as due
    from public.leads l
    where l.tenant_id = v_tenant and l.status in ('new', 'follow_up')
      and coalesce(l.next_call_at, l.created_at) < v_eod
      and (not v_mine or l.owner_staff_id = v_me)
    order by coalesce(l.next_call_at, l.created_at)
    limit 300
  ),
  deferred as (
    select jsonb_build_object('kind', 'deferred_entry', 'id', j.id, 'due_at', j.call_back_on,
             'name', c.name, 'mobile', c.mobile, 'branch_id', j.branch_id,
             'workspace_name', w.display_name, 'job_number', j.job_number, 'reason', j.defer_reason,
             'href', '/jobs/' || j.id) as r,
           (j.call_back_on::timestamp at time zone ts.time_zone) as due
    from public.jobs j
    join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'new'
    join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
    join public.tenant_settings ts on ts.tenant_id = j.tenant_id
    left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
    where j.tenant_id = v_tenant and j.is_deferred and j.call_back_on <= v_today
      and j.cancelled_at is null and j.completed_at is null
      and app.has_permission('jobs.view_queue')
      and (not v_mine or j.first_entry_by = v_me)
    order by j.call_back_on
    limit 300
  ),
  items as (
    select jsonb_build_object('kind', f.kind, 'id', f.id, 'due_at', f.due_at,
             'name', c.name, 'mobile', c.mobile, 'branch_id', f.branch_id,
             'workspace_name', (select w.display_name from public.workspaces w
                                where w.tenant_id = f.tenant_id and w.id = f.workspace_id),
             'owner_name', (select d.full_name from public.staff_directory() d where d.id = f.assigned_staff_id),
             'note', f.note, 'can_call', f.kind = any (app.leads_item_kinds()),
             'href', case when f.kind = any (app.leads_item_kinds()) then '/follow-ups/' || f.id
                          when f.job_id is not null then '/jobs/' || f.job_id end) as r,
           f.due_at as due
    from public.follow_up_items f
    left join public.customers c on c.tenant_id = f.tenant_id and c.id = f.customer_id
    where f.tenant_id = v_tenant and f.status = 'open' and f.due_at < v_eod
      and (not v_mine or f.assigned_staff_id = v_me)
    order by f.due_at
    limit 300
  ),
  everything as (
    select r, due from leads_due union all select r, due from deferred union all select r, due from items
  )
  select coalesce(jsonb_agg(r || jsonb_build_object('is_overdue', due < now()) order by due), '[]')
  into v_out from everything;

  return jsonb_build_object('rows', v_out, 'today', v_today);
end;
$$;

comment on function public.follow_up_list(jsonb) is
  'Everything due a call today for the signed-in person: lead calls, deferred first entries and follow-up items.';

-- One follow-up item for its call screen (lead outcomes), with its calls.
create or replace function public.follow_up_item_detail(p_item_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_item public.follow_up_items;
begin
  select * into v_item from public.follow_up_items f where f.id = p_item_id and f.tenant_id = app.current_tenant_id();
  if v_item.id is null then
    return null;
  end if;
  return jsonb_build_object(
    'id', v_item.id, 'kind', v_item.kind, 'status', v_item.status, 'due_at', v_item.due_at,
    'note', v_item.note, 'outcome', v_item.outcome, 'branch_id', v_item.branch_id,
    'customer_id', v_item.customer_id, 'workspace_id', v_item.workspace_id,
    'workspace_name', (select w.display_name from public.workspaces w
                       where w.tenant_id = v_item.tenant_id and w.id = v_item.workspace_id),
    'name', (select c.name from public.customers c where c.tenant_id = v_item.tenant_id and c.id = v_item.customer_id),
    'mobile', (select c.mobile from public.customers c where c.tenant_id = v_item.tenant_id and c.id = v_item.customer_id),
    'can_call', v_item.status = 'open' and v_item.kind = any (app.leads_item_kinds()) and app.leads_can_work_item(v_item),
    'calls', coalesce((select jsonb_agg(jsonb_build_object(
                         'id', c.id, 'outcome', c.outcome, 'next_call_at', c.next_call_at, 'reason', c.reason,
                         'note', c.note, 'converted_job_id', c.converted_job_id, 'created_at', c.created_at,
                         'by_name', d.full_name) order by c.created_at desc, c.id)
                       from public.lead_calls c
                       left join public.staff_directory() d on d.id = c.created_by
                       where c.tenant_id = v_item.tenant_id and c.follow_up_item_id = v_item.id), '[]'));
end;
$$;

comment on function public.follow_up_item_detail(uuid) is 'One follow-up item for its call screen. Null when the person may not see it.';

-- Staff who may own leads in a branch, for import and assignment (people who manage leads there).
create or replace function public.lead_owner_options(p_branch_id uuid)
returns table (id uuid, full_name text)
language sql stable security definer
set search_path = ''
as $$
  select sp.id, sp.full_name
  from public.staff_profiles sp
  where sp.tenant_id = app.current_tenant_id()
    and p_branch_id = any (app.leads_manage_branch_ids())
    and sp.id in (select s from app.branch_staff_with(sp.tenant_id, p_branch_id, 'leads.work_own') s)
  order by sp.full_name
$$;

comment on function public.lead_owner_options(uuid) is
  'Staff who may own leads in a branch (Work leads), for people who import and assign leads there.';

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.leads_manage_branch_ids(), app.leads_end_of_today(uuid), app.leads_today(uuid), app.leads_mobile(uuid, text),
  app.leads_customer_note(text), app.leads_can_work(public.leads), app.leads_can_work_item(public.follow_up_items),
  app.leads_item_kinds(), app.leads_owner_ok(uuid, uuid, uuid), app.leads_load(uuid), app.leads_load_item(uuid),
  app.leads_text(jsonb, text, integer), app.leads_next_call(jsonb), app.leads_add(jsonb), app.leads_import(jsonb),
  app.leads_update(jsonb), app.leads_assign(jsonb), app.leads_repeat(uuid, uuid), app.leads_record_call(jsonb),
  app.leads_check_job(uuid, uuid), app.leads_convert(jsonb), app.leads_item_call(jsonb), app.leads_item_convert(jsonb),
  app.leads_row(public.leads)
from public, anon, authenticated;

-- The reads run as the signed-in person and use these helpers.
grant execute on function
  app.leads_manage_branch_ids(), app.leads_end_of_today(uuid), app.leads_today(uuid), app.leads_customer_note(text),
  app.leads_can_work(public.leads), app.leads_can_work_item(public.follow_up_items), app.leads_item_kinds(),
  app.leads_row(public.leads)
to authenticated, service_role;

-- The actions: only through the door.
grant execute on function
  app.leads_mobile(uuid, text), app.leads_owner_ok(uuid, uuid, uuid), app.leads_load(uuid), app.leads_load_item(uuid),
  app.leads_text(jsonb, text, integer), app.leads_next_call(jsonb), app.leads_add(jsonb), app.leads_import(jsonb),
  app.leads_update(jsonb), app.leads_assign(jsonb), app.leads_repeat(uuid, uuid), app.leads_record_call(jsonb),
  app.leads_check_job(uuid, uuid), app.leads_convert(jsonb), app.leads_item_call(jsonb), app.leads_item_convert(jsonb)
to service_role;

revoke execute on function public.leads_list(jsonb), public.lead_detail(uuid), public.follow_up_list(jsonb),
  public.follow_up_item_detail(uuid), public.lead_owner_options(uuid)
from public, anon;
grant execute on function public.leads_list(jsonb), public.lead_detail(uuid), public.follow_up_list(jsonb),
  public.follow_up_item_detail(uuid), public.lead_owner_options(uuid)
to authenticated, service_role;

revoke execute on function public.leads_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.leads_action(uuid, inet, text, jsonb) to service_role;
