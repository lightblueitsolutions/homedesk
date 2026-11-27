-- Phase 3 step 10: complaints, redo visits and escalation. Migration 2/3: the logic.
-- Decisions DL-946 to DL-955; cards TC-P3M10-01 to TC-P3M10-04.
--
--   * Reads run as the signed-in person under the tables' row level security (step 1):
--       public.complaints_list(args)        the list, with filters
--       public.complaint_detail(id)         one complaint with its history
--       public.complaint_options(branch)    categories, who can be assigned, the default
--       public.complaints_job_panel(job)    what a job sheet shows: redo link, its complaints, the buttons
--   * One server-only door, public.complaints_action(session, ip, action, args), makes and changes
--     complaints, saves the escalation times, the redo switches and the category list, and makes a
--     redo visit. Users have no write right on the tables (step 1); the door acts as the person's
--     live session with the verified visitor address and checks every permission again.
--   * app.run_complaint_escalation(), every five minutes by pg_cron: a complaint not resolved in the
--     company's hours is passed to the branch managers, then to the Owner, once each.
--
-- Who may do what: "Manage complaints" (jobs.manage_complaints, Owner / Branch Manager / Receptionist
-- by default) in the complaint's branch: make, assign, move and note complaints and make redo visits.
-- The company's escalation times, redo switches and complaint categories: the Owner or "Manage
-- settings"; the two redo switches decide money rules, so only the Owner changes those (DL-952).

-- ===========================================================================
-- Helpers
-- ===========================================================================

-- Does the signed-in person manage complaints in this branch?
create or replace function app.complaints_can_manage(p_branch_id uuid) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(app.has_permission('jobs.manage_complaints') and app.can_see_branch(p_branch_id), false)
$$;

-- People a complaint of a branch may be assigned to: active staff of the branch (or managers of it)
-- whose role grants "Manage complaints", and the Owner(s) of the company.
create or replace function app.complaints_assignees(p_tenant_id uuid, p_branch_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select s from app.branch_staff_with(p_tenant_id, p_branch_id, 'jobs.manage_complaints') s
  union
  select sp.id from public.staff_profiles sp
  join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
$$;

-- The company's active Owner(s), for the last escalation step.
create or replace function app.complaints_owners(p_tenant_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select sp.id from public.staff_profiles sp
  join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
$$;

-- A key typed by the screen to make a save safe to repeat.
create or replace function app.complaints_key(p jsonb) returns uuid
language plpgsql immutable
set search_path = ''
as $$
declare
  v text := p ->> 'request_key';
begin
  if v is null or v !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    perform app.jobs_fail('value_invalid', 'The save has no key.', '22023');
  end if;
  return v::uuid;
end;
$$;

-- Text from the screen: trimmed; empty is null; too long is refused with the given key.
create or replace function app.complaints_text(p jsonb, p_key text, p_max integer, p_fail text) returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  v text := nullif(btrim(p ->> p_key), '');
begin
  if v is not null and char_length(v) > p_max then
    perform app.jobs_fail(p_fail, 'The text is too long.');
  end if;
  return v;
end;
$$;

-- The complaint of the caller's company, locked for the change; the caller must manage complaints in
-- its branch.
create or replace function app.complaints_load(p_complaint_id uuid) returns public.complaints
language plpgsql
set search_path = ''
as $$
declare
  v_c public.complaints;
begin
  select * into v_c from public.complaints c
  where c.id = p_complaint_id and c.tenant_id = app.current_tenant_id()
  for update;
  if v_c.id is null or not (v_c.assigned_staff_id = app.current_staff_id() or app.complaints_can_manage(v_c.branch_id)) then
    perform app.jobs_fail('not_found', 'Complaint not found.', 'P0002');
  end if;
  if not app.complaints_can_manage(v_c.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot change this complaint.', '42501');
  end if;
  return v_c;
end;
$$;

-- A save repeated with the same key: the complaint it made or changed, else null. A key used on
-- another complaint is refused.
create or replace function app.complaints_repeat(p_key uuid, p_complaint_id uuid) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select u.complaint_id into v_id from public.complaint_updates u
  where u.tenant_id = app.current_tenant_id() and u.request_key = p_key;
  if v_id is not null and p_complaint_id is not null and v_id <> p_complaint_id then
    perform app.jobs_fail('value_invalid', 'This key was used for another complaint.', '22023');
  end if;
  return v_id;
end;
$$;

create or replace function app.complaints_log(p_complaint public.complaints, p_kind text, p_from text, p_to text,
                                              p_note text, p_key uuid) returns void
language sql
set search_path = ''
as $$
  insert into public.complaint_updates (tenant_id, complaint_id, update_kind, from_status, to_status, note, request_key, created_by)
  values (p_complaint.tenant_id, p_complaint.id, p_kind, p_from, p_to, p_note, p_key, app.current_staff_id())
$$;

-- CP-000001, CP-000002 ... per company.
create or replace function app.complaints_next_number(p_tenant_id uuid) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_last text;
begin
  perform pg_advisory_xact_lock(hashtextextended('homedesk.complaints.number:' || p_tenant_id, 0));
  select c.complaint_number into v_last from public.complaints c
  where c.tenant_id = p_tenant_id and c.complaint_number ~ '^CP-[0-9]{6}$'
  order by c.complaint_number desc limit 1;
  return 'CP-' || lpad((coalesce(substr(v_last, 4)::integer, 0) + 1)::text, 6, '0');
end;
$$;

-- ===========================================================================
-- Actions (run only through complaints_action)
-- ===========================================================================

-- create_complaint: customer_id and branch_id (or a job_id, which gives both), category_id, priority,
-- description, assigned_staff_id (default: a branch manager), rating_id (a rating the complaint comes
-- from), request_key. Returns {id, complaint_number}.
create or replace function app.complaints_create(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.complaints_key(p);
  v_prev     uuid;
  v_job      public.jobs;
  v_rating   public.ratings;
  v_branch   uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_customer uuid := nullif(p ->> 'customer_id', '')::uuid;
  v_job_id   uuid := nullif(p ->> 'job_id', '')::uuid;
  v_category uuid := nullif(p ->> 'category_id', '')::uuid;
  v_priority text := coalesce(nullif(p ->> 'priority', ''), 'normal');
  v_desc     text := app.complaints_text(p, 'description', 4000, 'description_invalid');
  v_assignee uuid := nullif(p ->> 'assigned_staff_id', '')::uuid;
  v_rating_id uuid := nullif(p ->> 'rating_id', '')::uuid;
  v_c        public.complaints;
  v_number   text;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.complaints_repeat(v_key, null);
  if v_prev is not null then
    select * into v_c from public.complaints c where c.tenant_id = v_caller.tenant_id and c.id = v_prev;
    return jsonb_build_object('id', v_c.id, 'complaint_number', v_c.complaint_number, 'repeated', true);
  end if;

  if v_rating_id is not null then
    select * into v_rating from public.ratings r where r.tenant_id = v_caller.tenant_id and r.id = v_rating_id;
    if v_rating.id is null then
      perform app.jobs_fail('rating_invalid', 'That rating was not found.');
    end if;
    if v_job_id is not null and v_job_id <> v_rating.job_id then
      perform app.jobs_fail('rating_invalid', 'That rating belongs to another job.');
    end if;
    v_job_id := v_rating.job_id;
  end if;

  if v_job_id is not null then
    select * into v_job from public.jobs j where j.tenant_id = v_caller.tenant_id and j.id = v_job_id;
    if v_job.id is null then
      perform app.jobs_fail('job_invalid', 'That job was not found.');
    end if;
    if v_customer is not null and v_customer <> v_job.customer_id then
      perform app.jobs_fail('job_invalid', 'That job belongs to another customer.');
    end if;
    v_customer := v_job.customer_id;
    v_branch := v_job.branch_id;
  end if;

  if v_customer is null then
    perform app.jobs_fail('customer_required', 'Choose the customer.');
  end if;
  if v_branch is null then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  if not app.complaints_can_manage(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot make complaints here.', '42501');
  end if;
  if not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active) then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  -- A customer without a job: the person must be allowed to see customers.
  if v_job_id is null and coalesce(app.permission_scope('customers.view'), 'none') <> 'full' then
    perform app.jobs_fail('not_allowed', 'You cannot choose a customer here.', '42501');
  end if;
  -- A merged-away customer is followed to the one they were merged into; a removed one is refused.
  v_customer := coalesce(app.resolve_merged_customer(v_caller.tenant_id, v_customer), v_customer);
  if app.customer_status(v_caller.tenant_id, v_customer) is distinct from 'active' then
    perform app.jobs_fail('customer_required', 'Choose the customer.');
  end if;
  if v_category is null or not exists (select 1 from public.choice_lists l
                                       where l.tenant_id = v_caller.tenant_id and l.id = v_category
                                         and l.list_key = 'complaint_category' and l.is_active) then
    perform app.jobs_fail('category_invalid', 'Choose a category.');
  end if;
  if v_priority not in ('low', 'normal', 'high') then
    perform app.jobs_fail('priority_invalid', 'Choose the priority.');
  end if;
  if v_desc is null then
    perform app.jobs_fail('description_required', 'Describe the complaint.');
  end if;

  -- Assigned to: the branch manager unless someone else is named.
  if v_assignee is null then
    select m into v_assignee from app.money_branch_managers(v_caller.tenant_id, v_branch) m
    where m in (select a from app.complaints_assignees(v_caller.tenant_id, v_branch) a)
    order by m limit 1;
  end if;
  if v_assignee is null and v_caller.staff_id in (select a from app.complaints_assignees(v_caller.tenant_id, v_branch) a) then
    v_assignee := v_caller.staff_id;
  end if;
  if v_assignee is null
     or v_assignee not in (select a from app.complaints_assignees(v_caller.tenant_id, v_branch) a) then
    perform app.jobs_fail('assignee_invalid', 'Choose someone who manages complaints in this branch.');
  end if;

  v_number := app.complaints_next_number(v_caller.tenant_id);
  insert into public.complaints (tenant_id, branch_id, complaint_number, customer_id, job_id, category_id, priority,
                                 description, assigned_staff_id, rating_id, created_by)
  values (v_caller.tenant_id, v_branch, v_number, v_customer, v_job_id, v_category, v_priority, v_desc, v_assignee,
          v_rating_id, v_caller.staff_id)
  returning * into v_c;
  perform app.complaints_log(v_c, 'status', null, 'open', null, v_key);
  if v_assignee <> v_caller.staff_id then
    perform app.notify(v_caller.tenant_id, v_assignee, 'jobs.complaint_assigned',
                       jsonb_build_object('complaint_number', v_c.complaint_number),
                       'complaints', v_c.id, '/complaints/' || v_c.id);
  end if;
  return jsonb_build_object('id', v_c.id, 'complaint_number', v_c.complaint_number);
end;
$$;

-- set_status: complaint_id, to_status, note, request_key.
--   Open -> In progress, Resolved;  In progress -> Resolved;  Reopened -> In progress, Resolved
--   Resolved -> Closed, Reopened;   Closed -> Reopened
-- Resolving needs the resolution note; reopening needs a reason (the note). Reopening starts the
-- escalation clock again.
create or replace function app.complaints_set_status(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key    uuid := app.complaints_key(p);
  v_id     uuid := nullif(p ->> 'complaint_id', '')::uuid;
  v_to     text := p ->> 'to_status';
  v_note   text := app.complaints_text(p, 'note', 4000, 'note_invalid');
  v_prev   uuid;
  v_c      public.complaints;
  v_from   text;
begin
  v_prev := app.complaints_repeat(v_key, v_id);
  if v_prev is not null then
    return jsonb_build_object('id', v_prev, 'repeated', true);
  end if;
  v_c := app.complaints_load(v_id);
  v_from := v_c.status;
  if not ((v_from, v_to) in (('open', 'in_progress'), ('open', 'resolved'), ('in_progress', 'resolved'),
                             ('reopened', 'in_progress'), ('reopened', 'resolved'),
                             ('resolved', 'closed'), ('resolved', 'reopened'), ('closed', 'reopened'))) then
    perform app.jobs_fail('status_invalid', 'The complaint cannot move to that status.');
  end if;
  if v_to = 'resolved' and v_note is null then
    perform app.jobs_fail('resolution_required', 'Write how it was resolved.');
  end if;
  if v_to = 'reopened' and v_note is null then
    perform app.jobs_fail('reason_required', 'Write why it is reopened.');
  end if;

  update public.complaints c
     set status = v_to,
         resolution_note = case when v_to = 'resolved' then v_note else c.resolution_note end,
         resolved_at = case when v_to = 'resolved' then now() when v_to = 'reopened' then null else c.resolved_at end,
         closed_at = case when v_to = 'closed' then now() when v_to = 'reopened' then null else c.closed_at end,
         escalated_to_bm_at = case when v_to = 'reopened' then null else c.escalated_to_bm_at end,
         escalated_to_ow_at = case when v_to = 'reopened' then null else c.escalated_to_ow_at end
   where c.id = v_c.id;
  perform app.complaints_log(v_c, 'status', v_from, v_to, v_note, v_key);
  if v_to = 'reopened' and v_c.assigned_staff_id <> app.current_staff_id() then
    perform app.notify(v_c.tenant_id, v_c.assigned_staff_id, 'jobs.complaint_assigned',
                       jsonb_build_object('complaint_number', v_c.complaint_number),
                       'complaints', v_c.id, '/complaints/' || v_c.id);
  end if;
  return jsonb_build_object('id', v_c.id);
end;
$$;

-- add_note: complaint_id, note, request_key.
create or replace function app.complaints_add_note(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key  uuid := app.complaints_key(p);
  v_id   uuid := nullif(p ->> 'complaint_id', '')::uuid;
  v_note text := app.complaints_text(p, 'note', 4000, 'note_invalid');
  v_prev uuid;
  v_c    public.complaints;
begin
  v_prev := app.complaints_repeat(v_key, v_id);
  if v_prev is not null then
    return jsonb_build_object('id', v_prev, 'repeated', true);
  end if;
  v_c := app.complaints_load(v_id);
  if v_note is null then
    perform app.jobs_fail('note_required', 'Write the note.');
  end if;
  perform app.complaints_log(v_c, 'note', null, null, v_note, v_key);
  return jsonb_build_object('id', v_c.id);
end;
$$;

-- assign: complaint_id, staff_id, note (optional), request_key. A closed complaint stays as it is.
create or replace function app.complaints_assign(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_key   uuid := app.complaints_key(p);
  v_id    uuid := nullif(p ->> 'complaint_id', '')::uuid;
  v_staff uuid := nullif(p ->> 'staff_id', '')::uuid;
  v_note  text := app.complaints_text(p, 'note', 4000, 'note_invalid');
  v_prev  uuid;
  v_c     public.complaints;
begin
  v_prev := app.complaints_repeat(v_key, v_id);
  if v_prev is not null then
    return jsonb_build_object('id', v_prev, 'repeated', true);
  end if;
  v_c := app.complaints_load(v_id);
  if v_c.status = 'closed' then
    perform app.jobs_fail('status_invalid', 'A closed complaint cannot be given to someone else.');
  end if;
  if v_staff is null or v_staff not in (select a from app.complaints_assignees(v_c.tenant_id, v_c.branch_id) a) then
    perform app.jobs_fail('assignee_invalid', 'Choose someone who manages complaints in this branch.');
  end if;
  if v_staff = v_c.assigned_staff_id then
    perform app.jobs_fail('assignee_same', 'It is already assigned to this person.');
  end if;
  update public.complaints c set assigned_staff_id = v_staff where c.id = v_c.id;
  perform app.complaints_log(v_c, 'assigned', null, null, v_note, v_key);
  if v_staff <> app.current_staff_id() then
    perform app.notify(v_c.tenant_id, v_staff, 'jobs.complaint_assigned',
                       jsonb_build_object('complaint_number', v_c.complaint_number),
                       'complaints', v_c.id, '/complaints/' || v_c.id);
  end if;
  return jsonb_build_object('id', v_c.id);
end;
$$;

-- save_settings: to_bm_hours (1-720), to_ow_hours (to_bm_hours-720), is_redo_incentive,
-- is_redo_invoice_needed, is_redo_driver_pay. The Owner or "Manage settings" change the times; only the Owner changes the
-- three redo switches (they decide money rules).
create or replace function app.complaints_save_settings(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_s      public.escalation_settings;
  v_bm     smallint;
  v_ow     smallint;
  v_inc    boolean;
  v_inv    boolean;
  v_drv    boolean;
begin
  select * into v_caller from app.jobs_caller();
  if not (app.is_owner() or app.has_permission('access.manage_settings')) then
    perform app.jobs_fail('not_allowed', 'You cannot change complaint settings.', '42501');
  end if;
  select * into v_s from public.escalation_settings s where s.tenant_id = v_caller.tenant_id for update;
  if v_s.id is null then
    perform app.jobs_fail('not_found', 'Settings not found.', 'P0002');
  end if;
  if jsonb_typeof(p -> 'to_bm_hours') is distinct from 'number' or jsonb_typeof(p -> 'to_ow_hours') is distinct from 'number'
     or (p ->> 'to_bm_hours') !~ '^[0-9]{1,4}$' or (p ->> 'to_ow_hours') !~ '^[0-9]{1,4}$' then
    perform app.jobs_fail('hours_invalid', 'Hours must be whole numbers.');
  end if;
  v_bm := (p ->> 'to_bm_hours')::smallint;
  v_ow := (p ->> 'to_ow_hours')::smallint;
  if v_bm not between 1 and 720 or v_ow not between 1 and 720 then
    perform app.jobs_fail('hours_invalid', 'Hours must be from 1 to 720.');
  end if;
  if v_ow < v_bm then
    perform app.jobs_fail('hours_order', 'The Owner is told at or after the branch manager.');
  end if;
  if jsonb_typeof(p -> 'is_redo_incentive') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_redo_invoice_needed') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_redo_driver_pay') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_inc := (p ->> 'is_redo_incentive')::boolean;
  v_inv := (p ->> 'is_redo_invoice_needed')::boolean;
  v_drv := (p ->> 'is_redo_driver_pay')::boolean;
  if (v_inc is distinct from v_s.is_redo_incentive or v_inv is distinct from v_s.is_redo_invoice_needed
      or v_drv is distinct from v_s.is_redo_driver_pay)
     and not app.is_owner() then
    perform app.jobs_fail('owner_only', 'Only the Owner changes the redo visit rules.', '42501');
  end if;
  update public.escalation_settings s
     set to_bm_hours = v_bm, to_ow_hours = v_ow, is_redo_incentive = v_inc, is_redo_invoice_needed = v_inv,
         is_redo_driver_pay = v_drv
   where s.id = v_s.id;
  return jsonb_build_object('id', v_s.id);
end;
$$;

-- save_category: id (to change one), label, is_active, sort_order. The Owner or "Manage settings".
-- The last active category cannot be switched off (a complaint needs one).
create or replace function app.complaints_save_category(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_label  text := nullif(btrim(p ->> 'label'), '');
  v_active boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_sort   smallint := coalesce((p ->> 'sort_order')::smallint, 0);
  v_row    public.choice_lists;
begin
  select * into v_caller from app.jobs_caller();
  if not (app.is_owner() or app.has_permission('access.manage_settings')) then
    perform app.jobs_fail('not_allowed', 'You cannot change complaint categories.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.jobs_fail('label_invalid', 'Write a name of up to 60 letters.');
  end if;
  if jsonb_typeof(p -> 'is_active') is distinct from 'boolean' and p ? 'is_active' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_id is null then
    insert into public.choice_lists (tenant_id, list_key, label, sort_order, is_active, created_by)
    values (v_caller.tenant_id, 'complaint_category', v_label,
            coalesce((select max(l.sort_order) + 1 from public.choice_lists l
                      where l.tenant_id = v_caller.tenant_id and l.list_key = 'complaint_category'), 1),
            true, v_caller.staff_id)
    returning * into v_row;
  else
    select * into v_row from public.choice_lists l
    where l.tenant_id = v_caller.tenant_id and l.id = v_id and l.list_key = 'complaint_category' for update;
    if v_row.id is null then
      perform app.jobs_fail('not_found', 'Category not found.', 'P0002');
    end if;
    if not v_active and v_row.is_active
       and not exists (select 1 from public.choice_lists l
                       where l.tenant_id = v_caller.tenant_id and l.list_key = 'complaint_category'
                         and l.is_active and l.id <> v_row.id) then
      perform app.jobs_fail('last_category', 'Keep at least one category switched on.');
    end if;
    update public.choice_lists l set label = v_label, is_active = v_active, sort_order = v_sort where l.id = v_row.id
    returning * into v_row;
  end if;
  return jsonb_build_object('id', v_row.id);
exception
  when unique_violation then
    perform app.jobs_fail('label_taken', 'There is already a category with that name.');
    return null;
end;
$$;

-- create_redo: job_id, reason, requested_on (default today, up to 14 days ahead).
-- From a Completed job: a new job of the same customer, address, workspace and branch, source Redo,
-- linked to the first, in the New stage (it does not wait as a pending lead). One open redo per job.
create or replace function app.complaints_create_redo(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller    record;
  v_src       public.jobs;
  v_reason    text := app.complaints_text(p, 'reason', 300, 'reason_invalid');
  v_today     date;
  v_requested date;
  v_new       public.jobs;
  v_ws        public.workspaces;
  v_watcher   uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_src := app.jobs_load(nullif(p ->> 'job_id', '')::uuid);
  -- A redo visit is a new job: the person needs to be allowed to create jobs as well (review S1).
  if not app.complaints_can_manage(v_src.branch_id) or not app.has_permission('jobs.create_first_entry') then
    perform app.jobs_fail('not_allowed', 'You cannot make redo visits here.', '42501');
  end if;
  if v_src.completed_at is null or v_src.cancelled_at is not null then
    perform app.jobs_fail('redo_not_completed', 'A redo visit can only be made from a completed job.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Write why the visit is repeated.');
  end if;
  select * into v_ws from public.workspaces w where w.tenant_id = v_src.tenant_id and w.id = v_src.workspace_id;
  if not v_ws.is_active
     or not exists (select 1 from public.branch_workspaces bw
                    where bw.tenant_id = v_src.tenant_id and bw.branch_id = v_src.branch_id
                      and bw.workspace_id = v_src.workspace_id and bw.is_enabled)
     or not exists (select 1 from public.branches b where b.tenant_id = v_src.tenant_id and b.id = v_src.branch_id and b.is_active) then
    perform app.jobs_fail('workspace_invalid', 'This branch no longer offers that workspace.');
  end if;
  -- Two saves at once cannot both pass: one redo at a time per job.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.complaints.redo:' || v_src.id, 0));
  if exists (select 1 from public.jobs r
             where r.tenant_id = v_src.tenant_id and r.redo_of_job_id = v_src.id
               and r.completed_at is null and r.cancelled_at is null) then
    perform app.jobs_fail('redo_already_open', 'A redo visit of this job is already open.');
  end if;
  v_today := app.tenant_today(v_src.tenant_id);
  v_requested := coalesce(nullif(p ->> 'requested_on', '')::date, v_today);
  if v_requested < v_today or v_requested > v_today + 14 then
    perform app.jobs_fail('date_invalid', 'The date must be today or within 14 days.');
  end if;

  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           is_number_pending, order_source, requested_on, needs_text, is_pending_lead, stage_id,
                           first_entry_by, created_by, person_id, location_kind, location_link, redo_of_job_id, redo_reason)
  values (v_src.tenant_id, v_src.branch_id, v_src.workspace_id, app.jobs_next_number(v_src.tenant_id, v_src.workspace_id),
          v_src.customer_id, v_src.address_id, v_src.is_at_customer_home, false, 'redo', v_requested, v_src.needs_text,
          false, app.jobs_tag_stage(v_src.tenant_id, v_src.workspace_id, 'new'),
          v_caller.staff_id, v_caller.staff_id, v_src.person_id, v_src.location_kind, v_src.location_link, v_src.id, v_reason)
  returning * into v_new;
  perform app.jobs_history(v_new, 'entered', null, v_new.stage_id, 'redo', v_reason);
  for v_watcher in select * from app.job_queue_watchers(v_caller.tenant_id, v_new.branch_id) loop
    if v_watcher <> v_caller.staff_id then
      perform app.notify(v_caller.tenant_id, v_watcher, 'jobs.new_job',
                         jsonb_build_object('job_number', v_new.job_number, 'workspace', v_ws.display_name),
                         'jobs', v_new.id, '/jobs/' || v_new.id);
    end if;
  end loop;
  update public.customers set last_job_at = now() where tenant_id = v_caller.tenant_id and id = v_new.customer_id;
  return jsonb_build_object('id', v_new.id, 'job_number', v_new.job_number);
end;
$$;

-- ===========================================================================
-- The door
-- ===========================================================================

create or replace function public.complaints_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
  if jsonb_typeof(v) <> 'object' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'create_complaint' then v_out := app.complaints_create(v);
    when 'set_status' then v_out := app.complaints_set_status(v);
    when 'add_note' then v_out := app.complaints_add_note(v);
    when 'assign' then v_out := app.complaints_assign(v);
    when 'save_settings' then v_out := app.complaints_save_settings(v);
    when 'save_category' then v_out := app.complaints_save_category(v);
    when 'create_redo' then v_out := app.complaints_create_redo(v);
    else perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id or number from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.complaints_action(uuid, inet, text, jsonb) is
  'Server only: make and change complaints, save escalation times, redo switches and categories, make redo visits, as the person of a live session with the verified visitor address.';

-- ===========================================================================
-- Reads (run as the signed-in person; row level security of complaints, updates, jobs, customers)
-- ===========================================================================

-- The names of the people in complaint rows: the company's staff directory.
-- args: {view: 'open'|'resolved'|'closed'|'all', mine: bool, q: text, branch_id: uuid}
create or replace function public.complaints_list(p_args jsonb default '{}'::jsonb) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  with dir as materialized (select d.id, d.full_name from public.staff_directory() d),
  f as (select coalesce(p_args ->> 'view', 'open') as view,
               coalesce((p_args ->> 'mine')::boolean, false) as mine,
               nullif(btrim(p_args ->> 'q'), '') as q,
               nullif(p_args ->> 'branch_id', '')::uuid as branch_id),
  rows as (
    select c.*, cu.name as customer_name, j.job_number, l.label as category_label,
           (select d.full_name from dir d where d.id = c.assigned_staff_id) as assigned_name
    from public.complaints c
    cross join f
    left join public.customers cu on cu.tenant_id = c.tenant_id and cu.id = c.customer_id
    left join public.jobs j on j.tenant_id = c.tenant_id and j.id = c.job_id
    left join public.choice_lists l on l.tenant_id = c.tenant_id and l.id = c.category_id
    where c.tenant_id = (select app.current_tenant_id())
      and case f.view when 'open' then c.status in ('open', 'in_progress', 'reopened')
                      when 'resolved' then c.status = 'resolved'
                      when 'closed' then c.status = 'closed'
                      else true end
      and (not f.mine or c.assigned_staff_id = (select app.current_staff_id()))
      and (f.branch_id is null or c.branch_id = f.branch_id)
      and (f.q is null or c.complaint_number ilike '%' || f.q || '%' or cu.name ilike '%' || f.q || '%'
           or j.job_number ilike '%' || f.q || '%')
    order by (c.priority = 'high') desc, c.created_at desc
    limit 200
  )
  select jsonb_build_object(
    'server_time', now(),
    'items', coalesce(jsonb_agg(jsonb_build_object(
      'id', r.id, 'complaint_number', r.complaint_number, 'status', r.status, 'priority', r.priority,
      'category', r.category_label, 'customer_id', r.customer_id, 'customer_name', r.customer_name,
      'job_id', r.job_id, 'job_number', r.job_number, 'branch_id', r.branch_id,
      'assigned_staff_id', r.assigned_staff_id, 'assigned_name', r.assigned_name,
      'escalated_to_bm_at', r.escalated_to_bm_at, 'escalated_to_ow_at', r.escalated_to_ow_at,
      'created_at', r.created_at) order by (r.priority = 'high') desc, r.created_at desc), '[]'::jsonb))
  from rows r
$$;

comment on function public.complaints_list(jsonb) is 'Complaints the signed-in person may see, newest first (high priority first), with filters.';

create or replace function public.complaint_detail(p_id uuid) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  with dir as materialized (select d.id, d.full_name from public.staff_directory() d)
  select jsonb_build_object(
    'server_time', now(),
    'complaint', jsonb_build_object(
      'id', c.id, 'complaint_number', c.complaint_number, 'status', c.status, 'priority', c.priority,
      'branch_id', c.branch_id, 'category', l.label, 'category_id', c.category_id,
      'customer_id', c.customer_id, 'customer_name', cu.name, 'job_id', c.job_id, 'job_number', j.job_number,
      'rating_id', c.rating_id, 'description', c.description, 'resolution_note', c.resolution_note,
      'assigned_staff_id', c.assigned_staff_id,
      'assigned_name', (select d.full_name from dir d where d.id = c.assigned_staff_id),
      'created_by_name', (select d.full_name from dir d where d.id = c.created_by),
      'escalated_to_bm_at', c.escalated_to_bm_at, 'escalated_to_ow_at', c.escalated_to_ow_at,
      'resolved_at', c.resolved_at, 'closed_at', c.closed_at, 'created_at', c.created_at),
    'can_manage', app.complaints_can_manage(c.branch_id),
    'updates', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', u.id, 'kind', u.update_kind, 'from_status', u.from_status, 'to_status', u.to_status,
               'note', u.note, 'created_at', u.created_at,
               'by_name', (select d.full_name from dir d where d.id = u.created_by)) order by u.created_at, u.id)
      from public.complaint_updates u where u.tenant_id = c.tenant_id and u.complaint_id = c.id), '[]'::jsonb))
  from public.complaints c
  left join public.customers cu on cu.tenant_id = c.tenant_id and cu.id = c.customer_id
  left join public.jobs j on j.tenant_id = c.tenant_id and j.id = c.job_id
  left join public.choice_lists l on l.tenant_id = c.tenant_id and l.id = c.category_id
  where c.id = p_id and c.tenant_id = (select app.current_tenant_id())
$$;

comment on function public.complaint_detail(uuid) is 'One complaint with its history, as the signed-in person may see it; null when they may not.';

-- What the new-complaint form and the assign list offer for a branch.
create or replace function public.complaint_options(p_branch_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when p_branch_id is not null and app.complaints_can_manage(p_branch_id) then
    jsonb_build_object(
      'categories', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'label', l.label) order by l.sort_order, l.label)
                              from public.choice_lists l
                              where l.tenant_id = app.current_tenant_id() and l.list_key = 'complaint_category' and l.is_active),
                             '[]'::jsonb),
      'staff', coalesce((select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name) order by sp.full_name)
                         from public.staff_profiles sp
                         where sp.tenant_id = app.current_tenant_id()
                           and sp.id in (select a from app.complaints_assignees(app.current_tenant_id(), p_branch_id) a)),
                        '[]'::jsonb),
      'default_staff_id', (select m from app.money_branch_managers(app.current_tenant_id(), p_branch_id) m
                           where m in (select a from app.complaints_assignees(app.current_tenant_id(), p_branch_id) a)
                           order by m limit 1))
  end
$$;

comment on function public.complaint_options(uuid) is 'Categories and people for a complaint in a branch; null when the person cannot manage complaints there.';

-- The complaint part of a job sheet: where a redo visit came from, its own redo visits, the job's
-- complaints and what the person may do.
create or replace function public.complaints_job_panel(p_job_id uuid) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'job_id', j.id, 'branch_id', j.branch_id, 'customer_id', j.customer_id,
    'can_manage', app.complaints_can_manage(j.branch_id),
    'can_redo', app.complaints_can_manage(j.branch_id) and j.completed_at is not null and j.cancelled_at is null,
    'redo_of', (select jsonb_build_object('id', o.id, 'job_number', o.job_number)
                from public.jobs o where o.tenant_id = j.tenant_id and o.id = j.redo_of_job_id),
    'redo_reason', j.redo_reason,
    'redos', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'job_number', r.job_number,
                                                           'is_open', r.completed_at is null and r.cancelled_at is null)
                                        order by r.created_at)
                       from public.jobs r where r.tenant_id = j.tenant_id and r.redo_of_job_id = j.id), '[]'::jsonb),
    'complaints', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'complaint_number', c.complaint_number,
                                                                'status', c.status) order by c.created_at)
                            from public.complaints c where c.tenant_id = j.tenant_id and c.job_id = j.id), '[]'::jsonb))
  from public.jobs j
  where j.id = p_job_id and j.tenant_id = (select app.current_tenant_id())
$$;

comment on function public.complaints_job_panel(uuid) is 'Redo link, redo visits and complaints of one job, with what the person may do.';

-- ===========================================================================
-- Escalation (section 10.3): a complaint still Open, In progress or Reopened after the company's
-- hours goes to the branch managers, then to the Owner, once each. The clock starts when it was made
-- or last reopened. Safe to repeat.
-- ===========================================================================

create or replace function app.run_complaint_escalation(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_row   record;
  v_c     public.complaints;
  v_count integer := 0;
  v_rcpt  uuid;
begin
  for v_row in
    select c.id, c.tenant_id, c.escalated_to_bm_at, c.escalated_to_ow_at, es.to_bm_hours, es.to_ow_hours,
           coalesce((select max(u.created_at) from public.complaint_updates u
                     where u.tenant_id = c.tenant_id and u.complaint_id = c.id and u.to_status = 'reopened'),
                    c.created_at) as started_at
    from public.complaints c
    join public.escalation_settings es on es.tenant_id = c.tenant_id
    where c.status in ('open', 'in_progress', 'reopened')
      and (c.escalated_to_bm_at is null or c.escalated_to_ow_at is null)
    order by c.created_at
    limit 1000
  loop
    continue when p_now < v_row.started_at + make_interval(hours => v_row.to_bm_hours)
              and p_now < v_row.started_at + make_interval(hours => v_row.to_ow_hours);
    select * into v_c from public.complaints c
    where c.id = v_row.id and c.status in ('open', 'in_progress', 'reopened') for update skip locked;
    continue when v_c.id is null;

    if v_c.escalated_to_bm_at is null and p_now >= v_row.started_at + make_interval(hours => v_row.to_bm_hours) then
      update public.complaints c set escalated_to_bm_at = p_now where c.id = v_c.id;
      insert into public.complaint_updates (tenant_id, complaint_id, update_kind, note, request_key)
      values (v_c.tenant_id, v_c.id, 'escalated', 'to_branch_manager', gen_random_uuid());
      -- A branch with no active manager: the Owner is told at this step instead (review S5).
      for v_rcpt in select m from app.money_branch_managers(v_c.tenant_id, v_c.branch_id) m
                    union
                    select o from app.complaints_owners(v_c.tenant_id) o
                    where not exists (select 1 from app.money_branch_managers(v_c.tenant_id, v_c.branch_id)) loop
        perform app.notify(v_c.tenant_id, v_rcpt, 'jobs.complaint_escalated_bm',
                           jsonb_build_object('complaint_number', v_c.complaint_number, 'hours', v_row.to_bm_hours),
                           'complaints', v_c.id, '/complaints/' || v_c.id);
        v_count := v_count + 1;
      end loop;
    end if;
    if v_c.escalated_to_ow_at is null and p_now >= v_row.started_at + make_interval(hours => v_row.to_ow_hours) then
      update public.complaints c set escalated_to_ow_at = p_now where c.id = v_c.id;
      insert into public.complaint_updates (tenant_id, complaint_id, update_kind, note, request_key)
      values (v_c.tenant_id, v_c.id, 'escalated', 'to_owner', gen_random_uuid());
      for v_rcpt in select o from app.complaints_owners(v_c.tenant_id) o loop
        perform app.notify(v_c.tenant_id, v_rcpt, 'jobs.complaint_escalated_ow',
                           jsonb_build_object('complaint_number', v_c.complaint_number, 'hours', v_row.to_ow_hours),
                           'complaints', v_c.id, '/complaints/' || v_c.id);
        v_count := v_count + 1;
      end loop;
    end if;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_complaint_escalation(timestamptz) is
  'Passes complaints not resolved in time to the branch managers, then the Owner, once each. Run every five minutes by pg_cron; safe to repeat.';

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.complaints_can_manage(uuid), app.complaints_assignees(uuid, uuid), app.complaints_owners(uuid),
  app.complaints_key(jsonb), app.complaints_text(jsonb, text, integer, text), app.complaints_load(uuid),
  app.complaints_repeat(uuid, uuid), app.complaints_log(public.complaints, text, text, text, text, uuid),
  app.complaints_next_number(uuid), app.complaints_create(jsonb), app.complaints_set_status(jsonb),
  app.complaints_add_note(jsonb), app.complaints_assign(jsonb), app.complaints_save_settings(jsonb),
  app.complaints_save_category(jsonb), app.complaints_create_redo(jsonb), app.run_complaint_escalation(timestamptz)
from public, anon, authenticated;

-- The reads run as the signed-in person and use these two.
grant execute on function app.complaints_can_manage(uuid) to authenticated, service_role;

-- The actions and the escalation run: only through the door and the schedule.
grant execute on function
  app.complaints_assignees(uuid, uuid), app.complaints_owners(uuid), app.complaints_key(jsonb),
  app.complaints_text(jsonb, text, integer, text), app.complaints_load(uuid), app.complaints_repeat(uuid, uuid),
  app.complaints_log(public.complaints, text, text, text, text, uuid), app.complaints_next_number(uuid),
  app.complaints_create(jsonb), app.complaints_set_status(jsonb), app.complaints_add_note(jsonb),
  app.complaints_assign(jsonb), app.complaints_save_settings(jsonb), app.complaints_save_category(jsonb),
  app.complaints_create_redo(jsonb), app.run_complaint_escalation(timestamptz)
to service_role;

revoke execute on function public.complaints_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.complaints_action(uuid, inet, text, jsonb) to service_role;

revoke execute on function public.complaints_list(jsonb), public.complaint_detail(uuid), public.complaint_options(uuid),
  public.complaints_job_panel(uuid) from public, anon;
grant execute on function public.complaints_list(jsonb), public.complaint_detail(uuid), public.complaint_options(uuid),
  public.complaints_job_panel(uuid) to authenticated, service_role;

select cron.schedule('homedesk-complaint-escalation', '*/5 * * * *', $$select app.run_complaint_escalation()$$);
