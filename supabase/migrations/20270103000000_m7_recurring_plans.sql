-- M7, recurring orders (Phase 2 section 5; DL-6100, DL-6103 to DL-6107; card TC-P22M7-01). Tier C.
--
-- The plans themselves: made, confirmed by the customer, skipped, moved, paused, resumed, changed,
-- cancelled. The tables exist since Phase 2 step 1; nothing wrote them until now. The run that
-- creates the orders is the next migration.
--
-- 1. What a plan still had to know, and one row for each date that is skipped, moved or missed.
-- 2. The dates of a plan, and when the run has to look at it next.
-- 3. Pauses by HomeDesk: a closed location or workspace, a customer who asked not to be contacted.
-- 4. Two customer records that become one, and a customer who is removed.
-- 5. The door: public.recurring_action.
set local lock_timeout = '5s';

-- --------------------------------------------------------------------------------- 1. the columns
alter table public.recurring_plans
  add column person_id uuid,
  add column pause_kind text,
  add column began_on date,
  add column due_on date,
  add column edits integer not null default 0,
  add constraint recurring_plans_person_fkey foreign key (tenant_id, person_id) references public.customer_people (tenant_id, id) on delete restrict,
  add constraint recurring_plans_pause_kind_check check (pause_kind in ('person', 'unreachable', 'workspace_closed', 'location_closed', 'no_contact', 'address_gone')),
  add constraint recurring_plans_pause_check check ((status = 'paused') = (pause_kind is not null));
comment on column public.recurring_plans.person_id is 'Who under this number the orders are for; empty is the customer themselves.';
comment on column public.recurring_plans.pause_kind is 'Who or what paused it: a person, three unanswered calls, or HomeDesk because something is closed or gone.';
comment on column public.recurring_plans.began_on is 'The very first date. The longest length counts from here, also after the schedule changes.';
comment on column public.recurring_plans.due_on is 'The day the every-minute run has to look at this plan next.';
comment on column public.recurring_plans.edits is 'Goes up with every change, so a second person with an old page is told instead of overwriting.';
update public.recurring_plans set began_on = first_on where began_on is null;
alter table public.recurring_plans alter column began_on set not null;
create index recurring_plans_person_idx on public.recurring_plans (tenant_id, person_id) where person_id is not null;
drop index public.recurring_plans_due_idx;
create index recurring_plans_due_idx on public.recurring_plans (tenant_id, due_on) where due_on is not null;

-- One row for a plan date that does not simply happen.
create table public.recurring_plan_dates (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  plan_id     uuid not null,
  original_on date not null,
  state       text not null check (state in ('moved', 'skipped', 'missed')),
  new_on      date,
  reason      text check (char_length(btrim(reason)) between 1 and 300),
  missed_why  text check (missed_why in ('late', 'paused', 'switched_off', 'no_open_day')),
  changed_by  uuid,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, plan_id, original_on),
  check ((state = 'moved') = (new_on is not null)),
  check ((state = 'missed') = (missed_why is not null)),
  check (state = 'missed' or reason is not null),
  foreign key (tenant_id, plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  foreign key (tenant_id, changed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
comment on table public.recurring_plan_dates is
  'Dates of a recurring order that were skipped or moved by a person, or missed (with the reason). Every other date of the plan just happens.';
create index recurring_plan_dates_changed_by_idx on public.recurring_plan_dates (tenant_id, changed_by);
create index recurring_plan_dates_created_by_idx on public.recurring_plan_dates (tenant_id, created_by);
alter table public.recurring_plan_dates enable row level security;
revoke all on public.recurring_plan_dates from public, anon, authenticated;
grant select on public.recurring_plan_dates to authenticated;
grant all on public.recurring_plan_dates to service_role;
create policy recurring_plan_dates_select on public.recurring_plan_dates for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and plan_id in (select p.id from public.recurring_plans p))
         or (select app.is_super_admin()));
select app.p4_mirror_support_reads();

create function app.tg_recurring_plan_dates_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'A plan date is never deleted. Move it back instead.' using errcode = '42501';
  end if;
  if (new.plan_id, new.original_on) is distinct from (old.plan_id, old.original_on) then
    raise exception 'A plan date stays with its plan.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function app.tg_recurring_plan_dates_guard() from public, anon, authenticated;
create trigger a0_p4_write_guard before insert or update or delete on public.recurring_plan_dates
  for each row execute function app.tg_p4_write_guard('recurring_orders');
create trigger recurring_plan_dates_guard before update or delete on public.recurring_plan_dates
  for each row execute function app.tg_recurring_plan_dates_guard();
create trigger recurring_plan_dates_row_defaults before insert or update on public.recurring_plan_dates
  for each row execute function app.tg_row_defaults();
create trigger recurring_plan_dates_activity after insert or update on public.recurring_plan_dates
  for each row execute function app.tg_activity_log('jobs.recurring_plan_date', 'reason');
create trigger recurring_plan_dates_refuse_truncate before truncate on public.recurring_plan_dates
  for each statement execute function app.tg_refuse_change();

-- The history learns what HomeDesk does by itself, and resuming says why.
alter table public.recurring_plan_changes
  drop constraint recurring_plan_changes_change_kind_check,
  drop constraint recurring_plan_changes_check,
  add constraint recurring_plan_changes_change_kind_check check (change_kind in ('created', 'confirmed', 'declined', 'skip_date', 'change_date',
    'pause', 'resume', 'cancel', 'edit', 'unreachable_pause', 'expired', 'auto_pause', 'date_missed', 'customer_merged', 'customer_removed')),
  add constraint recurring_plan_changes_check check (change_kind not in ('skip_date', 'change_date', 'pause', 'resume', 'cancel', 'edit') or reason is not null);

-- A task for the desk when HomeDesk could not make an order; and HomeDesk may take a call off the
-- list by itself (nobody is named then). A finished call still names who finished it.
alter table public.follow_up_items
  drop constraint follow_up_items_kind_check,
  drop constraint follow_up_items_check1,
  drop constraint follow_up_items_check2,
  add constraint follow_up_items_kind_check check (kind in ('recurring_confirm', 'reminder_plan_call', 'declined_recurring_callback', 'win_back',
    'next_step_call', 'plan_expired_message', 'plan_expiry_reminder', 'recurring_problem')),
  add constraint follow_up_items_check1 check (status <> 'done' or done_by is not null),
  add constraint follow_up_items_check2 check (kind not in ('recurring_confirm', 'reminder_plan_call', 'plan_expired_message',
    'plan_expiry_reminder', 'recurring_problem') or recurring_plan_id is not null);

-- A flag that means: do not call, do not send, make no order by yourself.
alter table public.flag_types add column stops_contact boolean not null default false;
comment on column public.flag_types.stops_contact is 'A customer with this flag gets no recurring order and no call about one.';

-- An order HomeDesk makes from a plan has nobody who took it at the desk (as with the booking link):
-- so nobody earns a first-entry incentive for it.
alter table public.jobs
  drop constraint jobs_first_entry_by_booking,
  add constraint jobs_first_entry_by_booking check (first_entry_by is not null or order_source in ('booking_link', 'recurring'));

-- The audit trail shows what people and HomeDesk decide, not each step of the run to the next date.
drop trigger recurring_plans_activity on public.recurring_plans;
create trigger recurring_plans_activity after insert on public.recurring_plans
  for each row execute function app.tg_activity_log('jobs.recurring_plan', 'needs_text,approval_note,end_reason,declined_reason_text');
create trigger recurring_plans_activity_update after update on public.recurring_plans
  for each row when (row(old.branch_id, old.customer_id, old.person_id, old.address_id, old.repeat_every, old.repeat_unit, old.day_of_month, old.first_on,
                         old.ends_on, old.days_ahead, old.needs_text, old.expected_amount, old.signed_by_staff_id, old.approval_note,
                         old.approval_attachment_id, old.status, old.pause_kind)
                     is distinct from
                     row(new.branch_id, new.customer_id, new.person_id, new.address_id, new.repeat_every, new.repeat_unit, new.day_of_month, new.first_on,
                         new.ends_on, new.days_ahead, new.needs_text, new.expected_amount, new.signed_by_staff_id, new.approval_note,
                         new.approval_attachment_id, new.status, new.pause_kind))
  execute function app.tg_activity_log('jobs.recurring_plan', 'needs_text,approval_note,end_reason,declined_reason_text');

create or replace function app.tg_recurring_plans_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_max smallint;
begin
  if tg_op = 'DELETE' then
    raise exception 'Recurring plans are never deleted. Cancel the plan instead.' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' then
    new.began_on := new.first_on;
  end if;

  if tg_op = 'UPDATE' then
    if new.began_on is distinct from old.began_on then
      raise exception 'The very first date of a plan cannot change.' using errcode = '42501';
    end if;
    -- Two records of one customer became one: the plan, ended or not, follows the one that stays.
    if new.customer_id is distinct from old.customer_id
       and (to_jsonb(new) - 'customer_id' - 'updated_at') = (to_jsonb(old) - 'customer_id' - 'updated_at')
       and exists (select 1 from public.customers c where c.tenant_id = old.tenant_id and c.id = old.customer_id
                     and c.merged_into_customer_id = new.customer_id) then
      return new;
    end if;
    -- The customer was removed: what they asked for goes from old plans too.
    if old.status in ('expired', 'cancelled', 'declined')
       and (to_jsonb(new) - '{needs_text,approval_note,declined_reason_text,end_reason,updated_at}'::text[])
         = (to_jsonb(old) - '{needs_text,approval_note,declined_reason_text,end_reason,updated_at}'::text[])
       and exists (select 1 from public.customers c where c.tenant_id = old.tenant_id and c.id = old.customer_id and c.status = 'anonymised') then
      return new;
    end if;
    if old.status in ('expired', 'cancelled', 'declined') then
      raise exception 'An ended plan cannot change. Make a new plan to renew it.' using errcode = '42501';
    end if;
    -- Who signed the customer up earns for the plan (Phase 2 section 9.2); another person is the Owner's override.
    if old.confirmed_at is not null and new.signed_by_staff_id is distinct from old.signed_by_staff_id then
      raise exception 'Who signed the customer up cannot change once the customer said yes.' using errcode = '42501';
    end if;
    if (new.customer_id, new.plan_type, new.workspace_id) is distinct from (old.customer_id, old.plan_type, old.workspace_id) then
      raise exception 'A plan''s customer, type and workspace cannot change. Make a new plan instead.' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'INSERT' or (new.first_on, new.ends_on) is distinct from (old.first_on, old.ends_on) then
    select ts.recurring_max_months into v_max from public.tenant_settings ts where ts.tenant_id = new.tenant_id;
    if new.ends_on > (new.began_on + make_interval(months => coalesce(v_max, 12)))::date then
      raise exception 'The end date can be at most % months after the first date.', coalesce(v_max, 12)
        using errcode = '23514', hint = 'plan_too_long';
    end if;
  end if;
  return new;
end;
$$;

create or replace function app.tg_follow_up_items_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Follow-up items are never deleted.' using errcode = '42501';
  end if;
  if old.status <> 'open' then
    raise exception 'A finished follow-up item cannot change.' using errcode = '42501';
  end if;
  -- Two records of one customer became one: the call is for the one that stays.
  if new.customer_id is distinct from old.customer_id
     and (to_jsonb(new) - 'customer_id' - 'updated_at') = (to_jsonb(old) - 'customer_id' - 'updated_at')
     and exists (select 1 from public.customers c where c.tenant_id = old.tenant_id and c.id = old.customer_id
                   and c.merged_into_customer_id = new.customer_id) then
    return new;
  end if;
  if (new.kind, new.customer_id, new.recurring_plan_id, new.job_id, new.dedupe_key)
     is distinct from (old.kind, old.customer_id, old.recurring_plan_id, old.job_id, old.dedupe_key) then
    raise exception 'What a follow-up item is about cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- Changes to the text of a function as it stands, so what other changes added to it is kept.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'recurring orders: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.p4_table_module(text)', '''recurring_plan_changes'',', '''recurring_plan_changes'', ''recurring_plan_dates'',');
-- A date a person moved is still owed after the schedule changed and no longer holds that date.
select pg_temp.swap('app.tg_jobs_recurring_link()', 'if new.recurring_for_on < v_plan.first_on or new.recurring_for_on > v_plan.ends_on then',
  'if (new.recurring_for_on < v_plan.first_on or new.recurring_for_on > v_plan.ends_on)
     and not exists (select 1 from public.recurring_plan_dates x where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id
                       and x.original_on = new.recurring_for_on and x.state = ''moved'') then');
-- Closing a location, joining two customer records or removing one still works while recurring
-- orders are switched off; the plans follow (as loyalty records do, DL-1842).
select pg_temp.swap('app.tg_p4_write_guard()', '    if tg_argv[0] = ''loyalty'' and current_setting(''app.loyalty_followup'', true) = ''on'' then
      return case when tg_op = ''DELETE'' then old else new end;
    end if;', '    if tg_argv[0] = ''loyalty'' and current_setting(''app.loyalty_followup'', true) = ''on'' then
      return case when tg_op = ''DELETE'' then old else new end;
    end if;
    if tg_argv[0] = ''recurring_orders'' and current_setting(''app.recurring_followup'', true) = ''on'' then
      return case when tg_op = ''DELETE'' then old else new end;
    end if;');

-- An item given to nobody is not the item of a caller who is no member of staff either.
select pg_temp.swap('app.leads_can_work_item(public.follow_up_items)', 'p_item.assigned_staff_id is not distinct from app.current_staff_id()', 'coalesce(p_item.assigned_staff_id = app.current_staff_id(), false)');

-- Who may work a call about a recurring order: the person it is given to, whoever sees the orders of
-- its location or manages its recurring orders, and whoever hands out the calls there, unless Orders
-- are switched off for them at that location.
create function app.recurring_can_call(p_item public.follow_up_items) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce(p_item.tenant_id = app.current_tenant_id()
    and (coalesce(p_item.assigned_staff_id = app.current_staff_id(), false)
         or p_item.branch_id = any (app.branch_ids_with('jobs.view_queue'))
         or p_item.branch_id = any (app.branch_ids_with('jobs.manage_recurring'))
         or (p_item.branch_id = any (app.leads_manage_branch_ids()) and p_item.branch_id <> all (app.excluded_branch_ids('jobs')))), false);
end;
$$;

-- The date a reminder call is about, where a person moved it to; the plan itself already points at
-- the date after it. Other items are about no single date.
create function app.recurring_item_day(p_item public.follow_up_items) returns date
language sql stable
set search_path = ''
as $$
  select coalesce((select x.new_on from public.recurring_plan_dates x
                   where x.tenant_id = p_item.tenant_id and x.plan_id = p_item.recurring_plan_id and x.original_on = o.day and x.state = 'moved'), o.day)
  from (select right(p_item.dedupe_key, 10)::date as day where p_item.kind = 'reminder_plan_call' and p_item.dedupe_key ~ ':\d{4}-\d{2}-\d{2}$') o
$$;

-- ---------------------------------------------------------------------------------- 2. the dates
-- The planned dates of a plan between two days. A monthly plan starts on the first such day of the
-- month on or after its first date, and counts from there; days and weeks count from the first date.
create function app.recurring_dates(p_plan public.recurring_plans, p_from date, p_to date) returns setof date
language plpgsql immutable
set search_path = ''
as $$
declare
  v_start date := p_plan.first_on;
  v_to    date := least(p_to, p_plan.ends_on);
  v_step  integer;
  v_k     integer := 0;
  v_day   date;
begin
  if p_plan.repeat_unit = 'month' then
    v_start := date_trunc('month', p_plan.first_on)::date + (p_plan.day_of_month - 1);
    if v_start < p_plan.first_on then
      v_start := (v_start + interval '1 month')::date;
    end if;
    if p_from > v_start then
      v_k := ((extract(year from p_from) - extract(year from v_start)) * 12 + extract(month from p_from) - extract(month from v_start))::integer / p_plan.repeat_every;
    end if;
    loop
      v_day := (v_start + make_interval(months => v_k * p_plan.repeat_every))::date;
      exit when v_day > v_to;
      if v_day >= p_from then
        return next v_day;
      end if;
      v_k := v_k + 1;
    end loop;
  else
    v_step := p_plan.repeat_every * case p_plan.repeat_unit when 'week' then 7 else 1 end;
    if p_from > v_start then
      v_k := (p_from - v_start + v_step - 1) / v_step;
    end if;
    v_day := v_start + v_k * v_step;
    while v_day <= v_to loop
      return next v_day;
      v_day := v_day + v_step;
    end loop;
  end if;
end;
$$;

-- Was this date of the plan made already: an order, or for a reminder plan a call to make?
create function app.recurring_is_made(p_plan public.recurring_plans, p_original date) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (select 1 from public.jobs j where j.tenant_id = p_plan.tenant_id and j.recurring_plan_id = p_plan.id and j.recurring_for_on = p_original)
      or (p_plan.plan_type = 'reminder'
          and exists (select 1 from public.follow_up_items f where f.tenant_id = p_plan.tenant_id and f.kind = 'reminder_plan_call'
                        and f.dedupe_key = p_plan.id || ':' || p_original))
$$;

-- Sets the next date and the day the run looks again. p_from: the first date that may come next.
create function app.recurring_point(p_plan_id uuid, p_from date) returns public.recurring_plans
language plpgsql
set search_path = ''
as $$
declare
  v_plan  public.recurring_plans;
  v_next  date;
  v_moved date;
  v_due   date;
begin
  select * into v_plan from public.recurring_plans p where p.id = p_plan_id;
  if v_plan.status = 'active' then
    select d into v_next
    from app.recurring_dates(v_plan, p_from, v_plan.ends_on) d
    where not exists (select 1 from public.recurring_plan_dates x where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.original_on = d)
      and not app.recurring_is_made(v_plan, d)
    order by d limit 1;
    select min(x.new_on) into v_moved from public.recurring_plan_dates x
    where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.state = 'moved' and not app.recurring_is_made(v_plan, x.original_on);
    v_due := least(v_next, v_moved) - v_plan.days_ahead;
  end if;
  if v_plan.status in ('awaiting_confirmation', 'active', 'paused') then
    -- The day after the end; and, for a plan that ran longer than a week, seven days before it.
    v_due := least(v_due, v_plan.ends_on + 1);
    if v_plan.confirmed_at is not null and v_plan.ends_on - 7 > v_plan.began_on
       and not exists (select 1 from public.follow_up_items f where f.tenant_id = v_plan.tenant_id and f.kind = 'plan_expiry_reminder'
                         and f.dedupe_key = v_plan.id || ':' || v_plan.ends_on) then
      v_due := least(v_due, v_plan.ends_on - 7);
    end if;
  else
    v_due := null;
  end if;
  update public.recurring_plans p set next_on = v_next, due_on = v_due where p.id = p_plan_id returning * into v_plan;
  return v_plan;
end;
$$;

create function app.recurring_log(p_plan public.recurring_plans, p_kind text, p_reason text default null, p_original date default null,
                                  p_new date default null, p_details jsonb default '{}') returns void
language sql
set search_path = ''
as $$
  insert into public.recurring_plan_changes (tenant_id, branch_id, plan_id, change_kind, affected_on, new_on, reason, details, request_key, created_by)
  values (p_plan.tenant_id, p_plan.branch_id, p_plan.id, p_kind, p_original, p_new, p_reason, coalesce(p_details, '{}'), gen_random_uuid(), app.current_staff_id())
$$;

-- What stands in the way of this plan now, if anything.
create function app.recurring_unfit(p_plan public.recurring_plans) returns text
language sql stable
set search_path = ''
as $$
  select case
    when not exists (select 1 from public.branches b where b.tenant_id = p_plan.tenant_id and b.id = p_plan.branch_id and b.is_active) then 'location_closed'
    when not exists (select 1 from public.workspaces w join public.branch_workspaces bw on bw.tenant_id = w.tenant_id and bw.workspace_id = w.id
                     where w.tenant_id = p_plan.tenant_id and w.id = p_plan.workspace_id and w.is_active and bw.branch_id = p_plan.branch_id and bw.is_enabled) then 'workspace_closed'
    when exists (select 1 from public.customer_flags f join public.flag_types t on t.tenant_id = f.tenant_id and t.id = f.flag_type_id
                 where f.tenant_id = p_plan.tenant_id and f.customer_id = p_plan.customer_id and f.removed_at is null and t.stops_contact) then 'no_contact'
    when p_plan.address_id is not null and not exists (select 1 from public.customer_addresses a where a.tenant_id = p_plan.tenant_id and a.id = p_plan.address_id
                 and a.customer_id = p_plan.customer_id and a.deleted_at is null and a.erased_at is null) then 'address_gone'
  end
$$;

-- ----------------------------------------------------------------------- 3. pauses, and telling it
-- Who hears about a plan: the managers of its location (without them, whoever may manage recurring
-- orders there), and the person who signed the customer up while they still work here.
create function app.recurring_people(p_tenant_id uuid, p_branch_id uuid, p_signer uuid) returns setof uuid
language sql stable
set search_path = ''
as $$
  with managers as (select app.money_branch_managers(p_tenant_id, p_branch_id, 'jobs') as id)
  select id from managers
  union
  select s from app.branch_staff_with(p_tenant_id, p_branch_id, 'jobs.manage_recurring') s where not exists (select 1 from managers)
  union
  select sp.id from public.staff_profiles sp
  where sp.tenant_id = p_tenant_id and sp.id = p_signer and sp.status = 'active' and not app.staff_area_off_at(p_tenant_id, sp.id, p_branch_id, 'jobs')
$$;

-- An item on the follow-up list, once for each key. For the signer while they work here.
create function app.recurring_item(p_plan public.recurring_plans, p_kind text, p_due timestamptz, p_key text, p_note text default null) returns boolean
language plpgsql
set search_path = ''
as $$
begin
  insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, workspace_id, recurring_plan_id, assigned_staff_id, due_at, dedupe_key, note, created_by)
  values (p_plan.tenant_id, p_plan.branch_id, p_kind, p_plan.customer_id, p_plan.workspace_id, p_plan.id,
          (select sp.id from public.staff_profiles sp where sp.tenant_id = p_plan.tenant_id and sp.id = p_plan.signed_by_staff_id and sp.status = 'active'
             and not app.staff_area_off_at(p_plan.tenant_id, sp.id, p_plan.branch_id, 'jobs')),
          p_due, p_plan.id || ':' || p_key, p_note, app.current_staff_id())
  on conflict (tenant_id, kind, dedupe_key) do nothing;
  return found;
end;
$$;

create function app.recurring_close_items(p_plan public.recurring_plans, p_kinds text[], p_status text, p_outcome text default null) returns void
language sql
set search_path = ''
as $$
  update public.follow_up_items f set status = p_status, outcome = p_outcome, done_at = now(), done_by = app.current_staff_id()
  where f.tenant_id = p_plan.tenant_id and f.recurring_plan_id = p_plan.id and f.status = 'open' and f.kind = any (p_kinds)
$$;

-- HomeDesk pauses plans by itself. One alert for each location, however many plans.
create function app.recurring_auto_pause(p_ids uuid[], p_kind text) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans;
  v_done   public.recurring_plans[] := '{}';
  v_group  record;
  v_person uuid;
  v_was    text := coalesce(current_setting('app.recurring_followup', true), '');
begin
  perform set_config('app.recurring_followup', 'on', true);
  for v_plan in
    select * from public.recurring_plans p where p.id = any (p_ids) and p.status in ('awaiting_confirmation', 'active') order by p.id for update
  loop
    update public.recurring_plans p set status = 'paused', pause_kind = p_kind, next_on = null where p.id = v_plan.id;
    v_plan := app.recurring_point(v_plan.id, null);
    perform app.recurring_log(v_plan, 'auto_pause', p_details => jsonb_build_object('kind', p_kind));
    perform app.recurring_close_items(v_plan, array['recurring_confirm', 'reminder_plan_call'], 'cancelled');
    if p_kind in ('no_contact', 'address_gone') then
      perform app.recurring_item(v_plan, 'recurring_problem', now(), 'problem:' || gen_random_uuid(), p_kind);
    end if;
    v_done := v_done || v_plan;
  end loop;
  for v_group in select d.tenant_id, d.branch_id, count(*) as plans, (array_agg(d.id))[1] as one from unnest(v_done) d group by d.tenant_id, d.branch_id loop
    for v_person in
      select distinct x from unnest(v_done) d, app.recurring_people(d.tenant_id, d.branch_id, d.signed_by_staff_id) x
      where d.tenant_id = v_group.tenant_id and d.branch_id = v_group.branch_id
    loop
      if v_group.plans = 1 then
        perform app.notify(v_group.tenant_id, v_person, 'jobs.recurring_paused', jsonb_build_object('why', p_kind), 'recurring_plans', v_group.one, '/recurring/' || v_group.one);
      else
        perform app.notify(v_group.tenant_id, v_person, 'jobs.recurring_paused_many',
          jsonb_build_object('why', p_kind, 'count', v_group.plans, 'branch', (select b.name from public.branches b where b.id = v_group.branch_id)),
          'branches', v_group.branch_id, '/recurring?status=paused');
      end if;
    end loop;
  end loop;
  perform set_config('app.recurring_followup', v_was, true);
  return cardinality(v_done);
end;
$$;

-- Nobody calls or writes to these customers about a recurring order any more: what runs is paused,
-- and every open call or message is taken off the lists. The desk's task about the pause stays.
create function app.recurring_no_contact(p_tenant_id uuid, p_customer_ids uuid[]) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.recurring_auto_pause(array(select p.id from public.recurring_plans p
    where p.tenant_id = p_tenant_id and p.customer_id = any (p_customer_ids) and p.status in ('awaiting_confirmation', 'active')), 'no_contact');
  update public.follow_up_items f set status = 'cancelled', done_at = now(), done_by = app.current_staff_id()
  where f.tenant_id = p_tenant_id and f.customer_id = any (p_customer_ids) and f.recurring_plan_id is not null and f.status = 'open' and f.kind <> 'recurring_problem';
end;
$$;

create function app.tg_recurring_closed() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_ids  uuid[];
  v_kind text := tg_argv[0];
begin
  if tg_table_name = 'branches' then
    select array_agg(p.id) into v_ids from public.recurring_plans p
    where p.tenant_id = new.tenant_id and p.branch_id = new.id and p.status in ('awaiting_confirmation', 'active');
  elsif tg_table_name = 'workspaces' then
    select array_agg(p.id) into v_ids from public.recurring_plans p
    where p.tenant_id = new.tenant_id and p.workspace_id = new.id and p.status in ('awaiting_confirmation', 'active');
  elsif tg_table_name = 'branch_workspaces' then
    select array_agg(p.id) into v_ids from public.recurring_plans p
    where p.tenant_id = new.tenant_id and p.branch_id = new.branch_id and p.workspace_id = new.workspace_id and p.status in ('awaiting_confirmation', 'active');
  elsif tg_table_name = 'customer_flags' then
    if new.removed_at is null and exists (select 1 from public.flag_types t where t.tenant_id = new.tenant_id and t.id = new.flag_type_id and t.stops_contact) then
      perform app.recurring_no_contact(new.tenant_id, array[new.customer_id]);
    end if;
  else
    perform app.recurring_no_contact(new.tenant_id, array(select f.customer_id from public.customer_flags f
      where f.tenant_id = new.tenant_id and f.flag_type_id = new.id and f.removed_at is null));
  end if;
  if v_ids is not null then
    perform app.recurring_auto_pause(v_ids, v_kind);
  end if;
  return null;
end;
$$;
create trigger branches_recurring_closed after update of is_active on public.branches
  for each row when (old.is_active and not new.is_active) execute function app.tg_recurring_closed('location_closed');
create trigger workspaces_recurring_closed after update of is_active on public.workspaces
  for each row when (old.is_active and not new.is_active) execute function app.tg_recurring_closed('workspace_closed');
create trigger branch_workspaces_recurring_closed after update of is_enabled on public.branch_workspaces
  for each row when (old.is_enabled and not new.is_enabled) execute function app.tg_recurring_closed('workspace_closed');
create trigger customer_flags_recurring_stop after insert or update of customer_id on public.customer_flags
  for each row execute function app.tg_recurring_closed('no_contact');
create trigger flag_types_recurring_stop after update of stops_contact on public.flag_types
  for each row when (new.stops_contact and not old.stops_contact) execute function app.tg_recurring_closed('no_contact');

-- ------------------------------------------------------------- 4. records that join or go away
create function app.tg_customers_recurring() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_plan public.recurring_plans;
  v_was  text := coalesce(current_setting('app.recurring_followup', true), '');
begin
  perform set_config('app.recurring_followup', 'on', true);
  if new.status = 'merged' then
    for v_plan in
      update public.recurring_plans p set customer_id = new.merged_into_customer_id
      where p.tenant_id = new.tenant_id and p.customer_id = new.id returning *
    loop
      perform app.recurring_log(v_plan, 'customer_merged', p_details => jsonb_build_object('from_customer_id', new.id));
    end loop;
    update public.follow_up_items f set customer_id = new.merged_into_customer_id
    where f.tenant_id = new.tenant_id and f.customer_id = new.id and f.status = 'open';
    if exists (select 1 from public.customer_flags f join public.flag_types t on t.tenant_id = f.tenant_id and t.id = f.flag_type_id
               where f.tenant_id = new.tenant_id and f.customer_id = new.merged_into_customer_id and f.removed_at is null and t.stops_contact) then
      perform app.recurring_no_contact(new.tenant_id, array[new.merged_into_customer_id]);
    end if;
  else
    for v_plan in
      update public.recurring_plans p
      set status = 'cancelled', pause_kind = null, ended_at = now(), end_reason = 'Customer removed', next_on = null, due_on = null, needs_text = 'Removed', approval_note = null
      where p.tenant_id = new.tenant_id and p.customer_id = new.id and p.status in ('awaiting_confirmation', 'active', 'paused') returning *
    loop
      perform app.recurring_log(v_plan, 'customer_removed');
    end loop;
    update public.recurring_plans p
    set needs_text = 'Removed', approval_note = null, end_reason = case when p.end_reason is not null then 'Removed' end,
        declined_reason_text = case when p.declined_reason = 'other' then 'Removed' end
    where p.tenant_id = new.tenant_id and p.customer_id = new.id and p.needs_text <> 'Removed';
    update public.recurring_plan_dates x set reason = 'Removed'
    where x.tenant_id = new.tenant_id and x.reason is not null and x.plan_id in (select p.id from public.recurring_plans p where p.tenant_id = new.tenant_id and p.customer_id = new.id);
    update public.follow_up_items f set status = 'cancelled', done_at = now(), done_by = app.current_staff_id()
    where f.tenant_id = new.tenant_id and f.customer_id = new.id and f.status = 'open';
  end if;
  perform set_config('app.recurring_followup', v_was, true);
  return null;
end;
$$;
create trigger customers_recurring after update of status on public.customers
  for each row when (old.status = 'active' and new.status in ('merged', 'anonymised')) execute function app.tg_customers_recurring();

-- ------------------------------------------------------------------------------------ 5. the door
-- The plan, locked, for a person who may manage recurring orders at its location.
create function app.recurring_load(p jsonb) returns public.recurring_plans
language plpgsql
set search_path = ''
as $$
declare
  v_plan public.recurring_plans;
begin
  select * into v_plan from public.recurring_plans r
  where r.id = nullif(p ->> 'plan_id', '')::uuid and r.tenant_id = app.current_tenant_id() and r.branch_id = any (app.branch_ids_with('jobs.manage_recurring'))
  for update;
  if v_plan.id is null then
    perform app.jobs_fail('plan_not_found', 'This recurring order is not one of yours.', '42501');
  end if;
  if v_plan.ended_at is not null then
    perform app.jobs_fail('plan_ended', 'This recurring order has ended. Make a new one.');
  end if;
  return v_plan;
end;
$$;

create function app.recurring_reason(p jsonb) returns text
language plpgsql
set search_path = ''
as $$
declare
  v text := app.leads_text(p, 'reason', 300);
begin
  if v is null then
    perform app.jobs_fail('reason_required', 'Write the reason.');
  end if;
  return v;
end;
$$;

create function app.recurring_check_fit(p_plan public.recurring_plans) returns void
language plpgsql
set search_path = ''
as $$
declare
  v text := app.recurring_unfit(p_plan);
begin
  if v is not null then
    perform app.jobs_fail(v, case v
      when 'location_closed' then 'This location is closed.'
      when 'workspace_closed' then 'This location no longer offers that workspace.'
      when 'no_contact' then 'This customer asked not to be contacted.'
      else 'The address of this recurring order was removed. Choose another one first.' end);
  end if;
end;
$$;

-- What the form says, on top of what the plan was (all empty for a new one). Checked whole.
create function app.recurring_fill(p_plan public.recurring_plans, p jsonb) returns public.recurring_plans
language plpgsql
set search_path = ''
as $$
declare
  v_plan  public.recurring_plans := p_plan;
  v_today date := app.tenant_today(p_plan.tenant_id);
  v_max   smallint;
  v_new   boolean := p_plan.id is null;
begin
  if p ? 'branch_id' then v_plan.branch_id := nullif(p ->> 'branch_id', '')::uuid; end if;
  if p ? 'address_id' then v_plan.address_id := nullif(p ->> 'address_id', '')::uuid; end if;
  if p ? 'person_id' then v_plan.person_id := nullif(p ->> 'person_id', '')::uuid; end if;
  if p ? 'repeat_every' then v_plan.repeat_every := nullif(p ->> 'repeat_every', '')::smallint; end if;
  if p ? 'repeat_unit' then v_plan.repeat_unit := nullif(p ->> 'repeat_unit', ''); end if;
  if p ? 'day_of_month' then v_plan.day_of_month := nullif(p ->> 'day_of_month', '')::smallint; end if;
  if p ? 'first_on' then v_plan.first_on := nullif(p ->> 'first_on', '')::date; end if;
  if p ? 'ends_on' then v_plan.ends_on := nullif(p ->> 'ends_on', '')::date; end if;
  if p ? 'days_ahead' then v_plan.days_ahead := nullif(p ->> 'days_ahead', '')::smallint; end if;
  if p ? 'needs_text' then v_plan.needs_text := app.leads_text(p, 'needs_text', 2000); end if;
  if p ? 'expected_amount' then v_plan.expected_amount := nullif(p ->> 'expected_amount', '')::numeric; end if;
  if p ? 'signed_by_staff_id' then v_plan.signed_by_staff_id := nullif(p ->> 'signed_by_staff_id', '')::uuid; end if;
  if p ? 'approval_note' then v_plan.approval_note := app.leads_text(p, 'approval_note', 300); end if;
  if v_plan.repeat_unit is distinct from 'month' then v_plan.day_of_month := null; end if;

  if v_plan.branch_id is null or not v_plan.branch_id = any (app.branch_ids_with('jobs.manage_recurring')) then
    perform app.jobs_fail('not_allowed', 'You cannot manage recurring orders there.', '42501');
  end if;
  if v_plan.repeat_every is null or v_plan.repeat_every not between 1 and 366 or v_plan.repeat_unit is null or v_plan.repeat_unit not in ('day', 'week', 'month') then
    perform app.jobs_fail('repeat_invalid', 'Say how often it repeats.');
  end if;
  if v_plan.repeat_unit = 'month' and (v_plan.day_of_month is null or v_plan.day_of_month not between 1 and 28) then
    perform app.jobs_fail('day_of_month_invalid', 'Choose a day of the month from 1 to 28.');
  end if;
  if v_plan.days_ahead is null or v_plan.days_ahead not between 0 and 30 then
    perform app.jobs_fail('days_ahead_invalid', 'Days in advance: 0 to 30.');
  end if;
  if v_plan.needs_text is null then
    perform app.jobs_fail('needs_required', 'Write what is needed.');
  end if;
  if v_plan.expected_amount < 0 or v_plan.expected_amount >= 1e12 then
    perform app.jobs_fail('amount_invalid', 'The expected amount is not valid.');
  end if;
  if v_plan.first_on is null or v_plan.first_on < v_today and (v_new or (v_plan.first_on, v_plan.repeat_every, v_plan.repeat_unit, v_plan.day_of_month)
       is distinct from (p_plan.first_on, p_plan.repeat_every, p_plan.repeat_unit, p_plan.day_of_month)) then
    perform app.jobs_fail('first_date_past', 'Choose the date it starts from, today or later.');
  end if;
  if v_plan.ends_on is null then
    perform app.jobs_fail('end_date_required', 'A recurring order needs an end date.');
  end if;
  if v_plan.ends_on < v_plan.first_on or (v_plan.ends_on < v_today and v_plan.ends_on is distinct from p_plan.ends_on) then
    perform app.jobs_fail('end_before_first', 'The end date is before the first date.');
  end if;
  select ts.recurring_max_months into v_max from public.tenant_settings ts where ts.tenant_id = v_plan.tenant_id;
  if v_plan.ends_on > (coalesce(p_plan.began_on, v_plan.first_on) + make_interval(months => coalesce(v_max, 12)))::date and v_plan.ends_on is distinct from p_plan.ends_on then
    perform app.jobs_fail('plan_too_long', format('A recurring order runs for at most %s months from its first date.', coalesce(v_max, 12)));
  end if;
  if not exists (select 1 from app.recurring_dates(v_plan, v_plan.first_on, v_plan.ends_on)) then
    perform app.jobs_fail('no_dates', 'No date falls between the first date and the end date.');
  end if;
  if v_plan.signed_by_staff_id is null or (v_plan.signed_by_staff_id is distinct from p_plan.signed_by_staff_id and not exists (
       select 1 from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_plan.signed_by_staff_id and sp.status = 'active')) then
    perform app.jobs_fail('signer_invalid', 'Choose who signed the customer up.');
  end if;
  if v_plan.plan_type = 'standing_order' and v_plan.address_id is null then
    perform app.jobs_fail('address_required', 'Choose or add the address.');
  end if;
  if v_plan.address_id is not null and not exists (select 1 from public.customer_addresses a where a.tenant_id = v_plan.tenant_id and a.id = v_plan.address_id
       and a.customer_id = v_plan.customer_id and a.deleted_at is null and a.erased_at is null) then
    perform app.jobs_fail('address_invalid', 'Choose one of this customer''s addresses.');
  end if;
  if v_plan.person_id is not null and not exists (select 1 from public.customer_people cp where cp.tenant_id = v_plan.tenant_id and cp.id = v_plan.person_id
       and cp.customer_id = v_plan.customer_id and cp.erased_at is null) then
    perform app.jobs_fail('person_invalid', 'The person must be listed under this customer.');
  end if;
  return v_plan;
end;
$$;

create function app.recurring_create(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan public.recurring_plans;
begin
  v_plan.tenant_id := app.current_tenant_id();
  v_plan.days_ahead := 2;
  v_plan.repeat_every := 1;
  v_plan.signed_by_staff_id := app.current_staff_id();
  v_plan.plan_type := coalesce(nullif(p ->> 'plan_type', ''), 'standing_order');
  v_plan.customer_id := nullif(p ->> 'customer_id', '')::uuid;
  v_plan.workspace_id := nullif(p ->> 'workspace_id', '')::uuid;
  if v_plan.plan_type not in ('standing_order', 'reminder') then
    perform app.jobs_fail('value_invalid', 'Choose an order or a reminder.', '22023');
  end if;
  if not coalesce(nullif(p ->> 'branch_id', '')::uuid = any (app.branch_ids_with('jobs.manage_recurring')), false) then
    perform app.jobs_fail('not_allowed', 'You cannot manage recurring orders there.', '42501');
  end if;
  perform 1 from public.customers c where c.tenant_id = v_plan.tenant_id and c.id = v_plan.customer_id and c.status = 'active' for share;
  if not found then
    perform app.jobs_fail('customer_invalid', 'Choose a customer.');
  end if;
  v_plan := app.recurring_fill(v_plan, p);
  perform app.recurring_check_fit(v_plan);
  insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, person_id, plan_type, address_id, repeat_every, repeat_unit, day_of_month,
                                      first_on, ends_on, days_ahead, needs_text, expected_amount, signed_by_staff_id, approval_note, began_on, created_by)
  values (v_plan.tenant_id, v_plan.branch_id, v_plan.workspace_id, v_plan.customer_id, v_plan.person_id, v_plan.plan_type, v_plan.address_id, v_plan.repeat_every,
          v_plan.repeat_unit, v_plan.day_of_month, v_plan.first_on, v_plan.ends_on, v_plan.days_ahead, v_plan.needs_text, v_plan.expected_amount,
          v_plan.signed_by_staff_id, v_plan.approval_note, v_plan.first_on, app.current_staff_id())
  returning * into v_plan;
  v_plan := app.recurring_point(v_plan.id, null);
  perform app.recurring_log(v_plan, 'created');
  perform app.recurring_item(v_plan, 'recurring_confirm', now(), 'confirm:1');
  return jsonb_build_object('plan_id', v_plan.id);
end;
$$;

create function app.recurring_edit(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
  v_new    public.recurring_plans;
  v_old_j  jsonb;
  v_new_j  jsonb;
  v_diff   jsonb;
begin
  if (p ->> 'edits')::integer is distinct from v_plan.edits then
    perform app.jobs_fail('plan_changed', 'Somebody else changed this recurring order. Look at it again first.');
  end if;
  v_new := app.recurring_fill(v_plan, p - '{customer_id,workspace_id,plan_type}'::text[]);
  if v_plan.confirmed_at is not null and v_new.signed_by_staff_id is distinct from v_plan.signed_by_staff_id then
    perform app.jobs_fail('signer_fixed', 'Who signed the customer up cannot change once the customer said yes.');
  end if;
  v_old_j := to_jsonb(v_plan);
  v_new_j := to_jsonb(v_new);
  -- What was typed freely is named, not repeated: the history can never be cleared.
  select jsonb_object_agg(k, case when k in ('needs_text', 'approval_note') then 'true'::jsonb else jsonb_build_object('from', v_old_j -> k, 'to', v_new_j -> k) end)
  into v_diff from jsonb_object_keys(v_new_j) k where v_new_j -> k is distinct from v_old_j -> k;
  if v_diff is null then
    perform app.jobs_fail('nothing_changed', 'Nothing was changed.');
  end if;
  if v_diff ?| array['branch_id', 'address_id'] and v_plan.status <> 'paused' then
    perform app.recurring_check_fit(v_new);
  end if;
  update public.recurring_plans r
  set branch_id = v_new.branch_id, address_id = v_new.address_id, person_id = v_new.person_id, repeat_every = v_new.repeat_every, repeat_unit = v_new.repeat_unit,
      day_of_month = v_new.day_of_month, first_on = v_new.first_on, ends_on = v_new.ends_on, days_ahead = v_new.days_ahead, needs_text = v_new.needs_text,
      expected_amount = v_new.expected_amount, signed_by_staff_id = v_new.signed_by_staff_id, approval_note = v_new.approval_note, edits = r.edits + 1
  where r.id = v_plan.id;
  if v_diff ? 'branch_id' then
    update public.follow_up_items f set branch_id = v_new.branch_id where f.tenant_id = v_plan.tenant_id and f.recurring_plan_id = v_plan.id and f.status = 'open';
  end if;
  v_new := app.recurring_point(v_plan.id, case when v_diff ?| array['first_on', 'repeat_every', 'repeat_unit', 'day_of_month'] or v_plan.next_on is null
                                               then greatest(v_new.first_on, app.tenant_today(v_plan.tenant_id)) else v_plan.next_on end);
  perform app.recurring_log(v_new, 'edit', v_reason, p_details => v_diff);
  -- "Ends soon" is answered by a new last day; the new one brings its own reminder.
  if v_diff ? 'ends_on' then
    perform app.recurring_close_items(v_new, array['plan_expiry_reminder'], 'done', 'done');
  end if;
  return jsonb_build_object('plan_id', v_plan.id, 'edits', v_new.edits, 'next_on', v_new.next_on);
end;
$$;

-- Skips one date (no new_on) or moves it.
create function app.recurring_set_date(p jsonb, p_move boolean) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
  v_day    date := nullif(p ->> 'original_on', '')::date;
  v_new    date := case when p_move then nullif(p ->> 'new_on', '')::date end;
  v_today  date := app.tenant_today(v_plan.tenant_id);
begin
  if v_day is null or not (v_day in (select app.recurring_dates(v_plan, v_day, v_day))
       or exists (select 1 from public.recurring_plan_dates x where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.original_on = v_day)) then
    perform app.jobs_fail('date_invalid', 'That is not a date of this recurring order.');
  end if;
  if app.recurring_is_made(v_plan, v_day) then
    perform app.jobs_fail('date_made', 'The order for that date is already there. Change or cancel that order.');
  end if;
  if p_move then
    if v_new is null or v_new < v_today then
      perform app.jobs_fail('date_past', 'Choose a new date, today or later.');
    end if;
    if v_new > v_plan.ends_on + 31 then
      perform app.jobs_fail('date_too_late', 'That is more than a month after the recurring order ends.');
    end if;
    if v_plan.plan_type = 'standing_order' and not coalesce(app.branch_is_open_on(v_plan.branch_id, v_new), false) then
      perform app.jobs_fail('date_closed', 'The location is closed on that day.');
    end if;
  end if;
  insert into public.recurring_plan_dates as x (tenant_id, plan_id, original_on, state, new_on, reason, changed_by, created_by)
  values (v_plan.tenant_id, v_plan.id, v_day, case when p_move then 'moved' else 'skipped' end, v_new, v_reason, app.current_staff_id(), app.current_staff_id())
  on conflict (tenant_id, plan_id, original_on)
  do update set state = excluded.state, new_on = excluded.new_on, reason = excluded.reason, missed_why = null, changed_by = excluded.changed_by;
  perform app.recurring_log(v_plan, case when p_move then 'change_date' else 'skip_date' end, v_reason, v_day, v_new);
  -- The desk's task about a date that was missed is answered by this.
  update public.follow_up_items f set status = 'done', outcome = case when p_move then 'moved' else 'skipped' end, done_at = now(), done_by = app.current_staff_id()
  where f.tenant_id = v_plan.tenant_id and f.kind = 'recurring_problem' and f.dedupe_key = v_plan.id || ':missed:' || v_day and f.status = 'open';
  v_plan := app.recurring_point(v_plan.id, coalesce(v_plan.next_on, greatest(v_plan.first_on, v_today)));
  return jsonb_build_object('plan_id', v_plan.id, 'next_on', v_plan.next_on);
end;
$$;

create function app.recurring_pause(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
begin
  if v_plan.status = 'paused' then
    perform app.jobs_fail('plan_not_active', 'This recurring order is already paused.');
  end if;
  update public.recurring_plans r set status = 'paused', pause_kind = 'person', next_on = null where r.id = v_plan.id;
  v_plan := app.recurring_point(v_plan.id, null);
  perform app.recurring_log(v_plan, 'pause', v_reason);
  perform app.recurring_close_items(v_plan, array['recurring_confirm', 'reminder_plan_call'], 'cancelled');
  return jsonb_build_object('plan_id', v_plan.id);
end;
$$;

-- Confirmed before: it runs again from today. Not yet: it waits for the customer, with a new call.
create function app.recurring_resume(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
  v_today  date := app.tenant_today(v_plan.tenant_id);
begin
  if v_plan.status <> 'paused' then
    perform app.jobs_fail('plan_not_paused', 'This recurring order is not paused.');
  end if;
  perform app.recurring_check_fit(v_plan);
  if v_plan.ends_on < v_today then
    perform app.jobs_fail('plan_ended', 'This recurring order has ended. Make a new one.');
  end if;
  update public.recurring_plans r set status = case when r.confirmed_at is null then 'awaiting_confirmation' else 'active' end, pause_kind = null, unreachable_in_row = 0
  where r.id = v_plan.id;
  -- Dates that were moved into the time it stood still did not happen.
  update public.recurring_plan_dates x set state = 'missed', missed_why = 'paused', new_on = null, changed_by = null
  where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.state = 'moved' and x.new_on < v_today and not app.recurring_is_made(v_plan, x.original_on);
  v_plan := app.recurring_point(v_plan.id, greatest(v_plan.first_on, v_today));
  perform app.recurring_log(v_plan, 'resume', v_reason);
  -- What stopped it is answered by this; a date that was not made is still to be looked at.
  update public.follow_up_items f set status = 'done', outcome = 'resumed', done_at = now(), done_by = app.current_staff_id()
  where f.tenant_id = v_plan.tenant_id and f.recurring_plan_id = v_plan.id and f.kind = 'recurring_problem' and f.status = 'open'
    and f.dedupe_key like v_plan.id || ':problem:%';
  if v_plan.status = 'awaiting_confirmation' then
    perform app.recurring_item(v_plan, 'recurring_confirm', now(),
      'confirm:' || 1 + (select count(*) from public.follow_up_items f where f.tenant_id = v_plan.tenant_id and f.recurring_plan_id = v_plan.id and f.kind = 'recurring_confirm'));
  end if;
  return jsonb_build_object('plan_id', v_plan.id, 'next_on', v_plan.next_on);
end;
$$;

create function app.recurring_cancel(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_plan   public.recurring_plans := app.recurring_load(p);
  v_reason text := app.recurring_reason(p);
begin
  update public.recurring_plans r set status = 'cancelled', pause_kind = null, ended_at = now(), end_reason = v_reason, next_on = null, due_on = null
  where r.id = v_plan.id returning * into v_plan;
  perform app.recurring_log(v_plan, 'cancel', v_reason);
  perform app.recurring_close_items(v_plan, array['recurring_confirm', 'reminder_plan_call', 'recurring_problem', 'plan_expiry_reminder'], 'cancelled');
  -- Orders that are already there stay: the desk decides about each.
  return jsonb_build_object('plan_id', v_plan.id, 'open_orders', (select count(*) from public.jobs j
    where j.tenant_id = v_plan.tenant_id and j.recurring_plan_id = v_plan.id and j.completed_at is null and j.cancelled_at is null));
end;
$$;

-- What came of a call: the confirm call, a reminder, or a call before an order. Whoever works the
-- follow-up list may answer a call that is on it; without one, whoever manages recurring orders.
create function app.recurring_call(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_item    public.follow_up_items;
  v_plan    public.recurring_plans;
  v_outcome text := p ->> 'outcome';
  v_purpose text;
  v_why     text := nullif(p ->> 'declined_reason', '');
  v_text    text := app.leads_text(p, 'reason', 300);
  v_next    timestamptz := app.leads_next_call(p);
  v_back    date := nullif(p ->> 'call_back_on', '')::date;
  v_today   date := app.tenant_today(v_tenant);
  v_person  uuid;
begin
  select r.* into v_plan from public.recurring_plans r
  where r.tenant_id = v_tenant and r.id = coalesce(nullif(p ->> 'plan_id', '')::uuid,
    (select f.recurring_plan_id from public.follow_up_items f where f.tenant_id = v_tenant and f.id = nullif(p ->> 'item_id', '')::uuid))
  for update;
  if p ->> 'item_id' is not null then
    select f.* into v_item from public.follow_up_items f where f.tenant_id = v_tenant and f.id = (p ->> 'item_id')::uuid and f.recurring_plan_id = v_plan.id for update;
  else
    select f.* into v_item from public.follow_up_items f
    where f.tenant_id = v_tenant and f.recurring_plan_id = v_plan.id and f.status = 'open' and f.kind in ('recurring_confirm', 'reminder_plan_call')
    order by f.due_at limit 1 for update;
  end if;
  if v_plan.id is null or not (v_plan.branch_id = any (app.branch_ids_with('jobs.manage_recurring')) or (v_item.id is not null and app.recurring_can_call(v_item))) then
    perform app.jobs_fail('plan_not_found', 'This recurring order is not one of yours.', '42501');
  end if;
  if v_item.id is not null and v_item.kind not in ('recurring_confirm', 'reminder_plan_call') then
    perform app.jobs_fail('item_kind_invalid', 'This item is handled on its own screen.');
  end if;
  if v_item.status <> 'open' then
    perform app.jobs_fail('item_closed', 'This call is already done.');
  end if;
  -- The reminder for the last date can still be answered after that date.
  if v_plan.ended_at is not null and not (v_plan.status = 'expired' and coalesce(v_item.kind = 'reminder_plan_call', false)) then
    perform app.jobs_fail('plan_ended', 'This recurring order has ended. Make a new one.');
  end if;
  v_purpose := case v_item.kind when 'recurring_confirm' then 'confirm' when 'reminder_plan_call' then 'reminder' else 'before_job' end;
  if v_plan.status = 'paused' or (v_purpose = 'confirm') <> (v_plan.status = 'awaiting_confirmation') then
    perform app.jobs_fail('plan_not_active', 'Resume this recurring order first.');
  end if;
  if v_outcome is null or v_outcome not in ('confirmed', 'declined', 'call_later', 'no_answer', 'not_reachable') or (v_outcome = 'call_later' and v_item.id is null) then
    perform app.jobs_fail('outcome_invalid', 'Choose what happened on the call.');
  end if;
  if v_outcome = 'call_later' and v_next is null then
    perform app.jobs_fail('next_call_required', 'Choose when to call again.');
  end if;
  if v_outcome = 'declined' and (v_why is null or v_why not in ('price', 'not_needed_regularly', 'prefers_to_call', 'other') or (v_why = 'other' and v_text is null)) then
    perform app.jobs_fail('reason_required', 'Say why the customer does not want it.');
  end if;
  if v_back is not null and (v_outcome <> 'declined' or v_purpose <> 'confirm' or v_back < v_today or v_back > v_today + 366) then
    perform app.jobs_fail('call_back_invalid', 'Choose a call-back date from today to a year ahead.');
  end if;

  insert into public.recurring_plan_calls (tenant_id, branch_id, plan_id, follow_up_item_id, call_purpose, for_on, outcome, declined_reason, reason_text, call_back_at, request_key, created_by)
  values (v_tenant, v_plan.branch_id, v_plan.id, v_item.id, v_purpose, case v_purpose when 'reminder' then app.recurring_item_day(v_item) when 'before_job' then v_plan.next_on end, v_outcome,
          case when v_outcome = 'declined' then v_why end, case when v_outcome = 'declined' then v_text end,
          case when v_outcome in ('call_later', 'no_answer', 'not_reachable') then v_next end, gen_random_uuid(), app.current_staff_id());

  if v_outcome in ('no_answer', 'not_reachable') and v_plan.ended_at is not null then
    -- Nothing left to pause: after three tries this call is given up.
    if (select count(*) from public.recurring_plan_calls c where c.tenant_id = v_tenant and c.follow_up_item_id = v_item.id and c.outcome in ('no_answer', 'not_reachable')) >= 3 then
      update public.follow_up_items f set status = 'cancelled', outcome = v_outcome, done_at = now(), done_by = app.current_staff_id() where f.id = v_item.id;
    else
      update public.follow_up_items f set due_at = coalesce(v_next, now() + interval '1 day') where f.id = v_item.id;
    end if;
  elsif v_outcome in ('no_answer', 'not_reachable') then
    update public.recurring_plans r set unreachable_in_row = r.unreachable_in_row + 1 where r.id = v_plan.id returning * into v_plan;
    if v_plan.unreachable_in_row >= 3 then
      update public.recurring_plans r set status = 'paused', pause_kind = 'unreachable', next_on = null where r.id = v_plan.id;
      v_plan := app.recurring_point(v_plan.id, null);
      perform app.recurring_log(v_plan, 'unreachable_pause');
      perform app.recurring_close_items(v_plan, array['recurring_confirm', 'reminder_plan_call'], 'cancelled', v_outcome);
      for v_person in select x from app.recurring_people(v_tenant, v_plan.branch_id, v_plan.signed_by_staff_id) x loop
        perform app.notify(v_tenant, v_person, 'jobs.recurring_paused', jsonb_build_object('why', 'unreachable'), 'recurring_plans', v_plan.id, '/recurring/' || v_plan.id);
      end loop;
    elsif v_item.id is not null then
      update public.follow_up_items f set due_at = coalesce(v_next, now() + interval '1 day') where f.id = v_item.id;
    end if;
  else
    if v_plan.unreachable_in_row > 0 and v_plan.ended_at is null then
      update public.recurring_plans r set unreachable_in_row = 0 where r.id = v_plan.id;
    end if;
    if v_outcome = 'call_later' then
      update public.follow_up_items f set due_at = v_next where f.id = v_item.id;
    elsif v_item.id is not null then
      update public.follow_up_items f set status = 'done', outcome = v_outcome, done_at = now(), done_by = app.current_staff_id() where f.id = v_item.id;
    end if;
    if v_purpose = 'confirm' and v_outcome = 'confirmed' then
      update public.recurring_plans r set status = 'active', confirmed_at = now() where r.id = v_plan.id;
      v_plan := app.recurring_point(v_plan.id, greatest(v_plan.first_on, v_today));
      perform app.recurring_log(v_plan, 'confirmed');
    elsif v_purpose = 'confirm' and v_outcome = 'declined' then
      update public.recurring_plans r set status = 'declined', ended_at = now(), declined_reason = v_why, declined_reason_text = v_text, call_back_on = v_back,
                                          next_on = null, due_on = null
      where r.id = v_plan.id returning * into v_plan;
      perform app.recurring_log(v_plan, 'declined', p_details => jsonb_build_object('declined_reason', v_why));
      if v_back is not null then
        perform app.recurring_item(v_plan, 'declined_recurring_callback',
          (v_back + time '09:00') at time zone (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = v_tenant), 'declined');
      end if;
    end if;
  end if;
  select * into v_plan from public.recurring_plans r where r.id = v_plan.id;
  return jsonb_build_object('plan_id', v_plan.id, 'status', v_plan.status, 'next_on', v_plan.next_on);
end;
$$;

-- A reminder that a plan ends, a message about a plan that ended, a problem the desk looked at.
create function app.recurring_item_done(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_item public.follow_up_items;
begin
  select f.* into v_item from public.follow_up_items f where f.tenant_id = app.current_tenant_id() and f.id = nullif(p ->> 'item_id', '')::uuid for update;
  if v_item.id is null or not app.recurring_can_call(v_item) then
    perform app.jobs_fail('item_not_found', 'This is not on your list.', '42501');
  end if;
  if v_item.kind not in ('plan_expired_message', 'plan_expiry_reminder', 'recurring_problem') then
    perform app.jobs_fail('item_kind_invalid', 'This item is handled on its own screen.');
  end if;
  if v_item.status <> 'open' then
    perform app.jobs_fail('item_closed', 'This is already done.');
  end if;
  if coalesce(p ->> 'outcome', '') not in ('sent', 'done') then
    perform app.jobs_fail('outcome_invalid', 'Say what was done.');
  end if;
  update public.follow_up_items f set status = 'done', outcome = p ->> 'outcome', done_at = now(), done_by = app.current_staff_id() where f.id = v_item.id;
  return jsonb_build_object('plan_id', v_item.recurring_plan_id);
end;
$$;

create function public.recurring_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}');
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null or coalesce(app.session_is_ai_connector(), false) then
    perform app.jobs_fail('not_allowed', 'You cannot manage recurring orders.', '42501');
  end if;
  if not app.module_on(app.current_tenant_id(), 'recurring_orders') then
    perform app.jobs_fail('module_off', 'Recurring orders are switched off for your company.', '42501');
  end if;
  case p_action
    when 'create' then v_out := app.recurring_create(v);
    when 'edit' then v_out := app.recurring_edit(v);
    when 'skip_date' then v_out := app.recurring_set_date(v, false);
    when 'change_date' then v_out := app.recurring_set_date(v, true);
    when 'pause' then v_out := app.recurring_pause(v);
    when 'resume' then v_out := app.recurring_resume(v);
    when 'cancel' then v_out := app.recurring_cancel(v);
    when 'call' then v_out := app.recurring_call(v);
    when 'item_done' then v_out := app.recurring_item_done(v);
    else perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;
select pg_temp.swap('public.keyed_action(text,uuid,inet,text,jsonb,text)', '''briefing_action'',', '''briefing_action'', ''recurring_action'',');

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where (n.nspname = 'app' and p.proname like any (array['recurring\_%', 'tg\_recurring\_closed', 'tg\_customers\_recurring'])) or (n.nspname = 'public' and p.proname = 'recurring_action')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_f);
    execute format('grant execute on function %s to service_role', v_f);
  end loop;
end;
$$;
drop function pg_temp.swap(regprocedure, text, text);
