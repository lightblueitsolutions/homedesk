-- M9, the next-step helper (docs/next-steps.md; DL-6340 to DL-6357; card TC-P22M9-01). Tier C.
--
-- The Owner writes a suggestion for a workspace: after a first entry, a finished order, a good rating or an
-- ended recurring order. It shows on that order (or recurring order) until somebody answers it: done, not
-- now, or the customer said no. A "no" to a recurring order joins the list of customers who said no.
set local lock_timeout = '5s';

-- What was suggested when it was answered: a rule can be changed later. Nothing has been answered yet.
alter table public.next_step_answers add column action text check (action in ('create_recurring_plan', 'new_first_entry', 'send_template', 'add_follow_up_call', 'none'));
comment on column public.next_step_answers.action is 'The action the rule suggested at that moment.';
-- One answer for one suggestion on one order or one ended recurring order.
create unique index next_step_answers_job_key on public.next_step_answers (tenant_id, rule_id, job_id) where job_id is not null;
create unique index next_step_answers_plan_key on public.next_step_answers (tenant_id, rule_id, recurring_plan_id) where job_id is null and recurring_plan_id is not null;
-- The moment it was suggested after, and what the form behind the button made.
alter table public.next_step_answers
  add column shown_after text check (shown_after in ('first_entry_saved', 'job_completed', 'rating_received', 'plan_expired')),
  add column made_plan_id uuid,
  add column made_job_id uuid,
  add constraint next_step_answers_made_plan_fkey foreign key (tenant_id, made_plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  add constraint next_step_answers_made_job_fkey foreign key (tenant_id, made_job_id) references public.jobs (tenant_id, id) on delete restrict;
create index next_step_answers_made_plan_idx on public.next_step_answers (tenant_id, made_plan_id) where made_plan_id is not null;
create index next_step_answers_made_job_idx on public.next_step_answers (tenant_id, made_job_id) where made_job_id is not null;
comment on column public.next_step_answers.shown_after is 'The moment the rule was written for when it was answered.';
-- From when a rule counts: written, switched on again, or changed in what it suggests or when.
alter table public.next_step_rules add column shown_from timestamptz not null default now();
comment on column public.next_step_rules.shown_from is 'Moments from before this are left alone, so a rule never comes up on old orders.';

-- What a customer said, in words, goes into no other place, and goes when the customer is removed. Nothing
-- else in an answer ever changes. Nor does the activity log say that an answer came after a rating.
drop trigger next_step_answers_activity on public.next_step_answers;
create trigger next_step_answers_activity after insert on public.next_step_answers
  for each row execute function app.tg_activity_log('jobs.next_step_answer', 'declined_reason_text,shown_after,rule_id');

create function app.tg_next_step_answers_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.declined_reason_text = 'Removed'
     and to_jsonb(new) - 'declined_reason_text' = to_jsonb(old) - 'declined_reason_text'
     and exists (select 1 from public.customers x join public.customers c on c.tenant_id = x.tenant_id and c.id = coalesce(x.merged_into_customer_id, x.id)
                 where x.tenant_id = old.tenant_id and x.id = old.customer_id and c.status = 'anonymised') then
    return new;
  end if;
  raise exception 'An answer to a suggestion is never changed or deleted.' using errcode = '42501';
end;
$$;
drop trigger next_step_answers_refuse_change on public.next_step_answers;
create trigger next_step_answers_refuse_change before update or delete on public.next_step_answers
  for each row execute function app.tg_next_step_answers_guard();

create function app.tg_customers_next_steps() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.next_step_answers a set declined_reason_text = 'Removed'
  where a.tenant_id = new.tenant_id and a.customer_id = any (app.customer_family_ids(new.tenant_id, new.id)) and a.declined_reason_text is not null;
  return null;
end;
$$;
create trigger customers_next_steps after update of status on public.customers
  for each row when (old.status is distinct from new.status and new.status = 'anonymised') execute function app.tg_customers_next_steps();

-- An answer after a rating tells of the rating, and so does the rule it names: both are only for people who may
-- see ratings, and the answer also for who gave it. Each rule stands as it was, without the part for Support,
-- which is then made anew from it.
do $$
declare
  v_table text;
  v_more  text;
  v_rule  text;
begin
  for v_table, v_more in values
    ('next_step_answers', 'created_by = (select app.current_staff_id()) or branch_id = any ((select app.scorecard_rating_branch_ids())::uuid[])'),
    ('next_step_rules', '(select app.can_view_ratings())')
  loop
    select coalesce(
      (select f.source_qual from app.p4_support_folds f join pg_catalog.pg_policies p on p.schemaname = 'public' and p.tablename = f.tablename and p.policyname = f.policyname and p.qual = f.folded_qual
       where f.tablename = v_table and f.policyname = v_table || '_select'),
      (select p.qual from pg_catalog.pg_policies p where p.schemaname = 'public' and p.tablename = v_table and p.policyname = v_table || '_select')) into v_rule;
    if v_rule is null then
      raise exception 'The read rule of % has a new shape: add the rating limit by hand.', v_table;
    end if;
    execute format('alter policy %I on public.%I using ((%s) and (shown_after is distinct from ''rating_received'' or %s or (select app.is_super_admin())))',
                   v_table || '_select', v_table, v_rule, v_more);
  end loop;
  perform app.p4_mirror_support_reads();
end;
$$;

-- ------------------------------------------------------------------------------ 1. what is suggested
-- The workspace takes orders at that location.
create function app.next_step_open_at(p_tenant uuid, p_branch uuid, p_workspace uuid) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (select 1 from public.branch_workspaces b join public.workspaces w on w.tenant_id = b.tenant_id and w.id = b.workspace_id and w.is_active
                 where b.tenant_id = p_tenant and b.branch_id = p_branch and b.workspace_id = p_workspace and b.is_enabled)
$$;

-- The open suggestions on one order or one ended recurring order, as far as this person has a part in it: at
-- the desk of the location, or as the field person who did the order. For seven days after the moment, and
-- never for a moment from before the rule was written or switched on. Nothing in a company that is read-only,
-- or where the location or the workspace is closed. p_but_plan: the recurring order just made from the
-- suggestion, which does not count as one the customer has already.
create function app.next_step_open(p_job_id uuid, p_plan_id uuid, p_but_plan uuid default null)
returns table (rule_id uuid, branch_id uuid, customer_id uuid, workspace_id uuid, is_desk boolean, can_act boolean, no_contact boolean)
language sql stable security definer
set search_path = ''
as $$
  with source as (
    select j.tenant_id, j.branch_id, j.customer_id, j.workspace_id, m.shown_after, m.at
    from public.jobs j
    left join public.ratings r on r.tenant_id = j.tenant_id and r.job_id = j.id
    cross join lateral (values
      ('first_entry_saved', case when j.completed_at is null then j.created_at end),
      ('job_completed', j.completed_at),
      -- Only a good rating, and only for people who may see ratings there: the suggestion would tell of it.
      ('rating_received', case when r.lowest_stars >= 4 and j.branch_id = any (app.scorecard_rating_branch_ids()) then r.created_at end)) m(shown_after, at)
    where p_job_id is not null and j.id = p_job_id and j.tenant_id = app.current_tenant_id() and j.cancelled_at is null
    union all
    select p.tenant_id, p.branch_id, p.customer_id, p.workspace_id, 'plan_expired', p.ended_at
    from public.recurring_plans p
    where p_job_id is null and p.id = p_plan_id and p.tenant_id = app.current_tenant_id() and p.status = 'expired'
  ),
  reader as (
    -- Whose order it is, is only asked for somebody who is not at the desk: that list can be long.
    select d.is_desk, case when d.is_desk then false else coalesce(p_job_id = any (app.my_job_ids_for('jobs')), false) end as is_field
    from (select coalesce(app.has_permission('jobs.view_queue') and app.can_see_branch_for(s.branch_id, 'jobs'), false) as is_desk from source s limit 1) d
  )
  select n.id, s.branch_id, c.id, s.workspace_id, r.is_desk,
         -- Whether this person can do what is suggested. A field person writes the call down, no more.
         coalesce(case n.action
           when 'create_recurring_plan' then s.branch_id = any (app.branch_ids_with('jobs.manage_recurring'))
           when 'new_first_entry' then r.is_desk and app.has_permission('jobs.create_first_entry')
           when 'send_template' then (select app.msg_can_message(j) from public.jobs j where j.tenant_id = s.tenant_id and j.id = p_job_id)
           else true end, false),
         k.no_contact
  from source s
  join reader r on r.is_desk or r.is_field
  join public.next_step_rules n on n.tenant_id = s.tenant_id and n.workspace_id = s.workspace_id and n.shown_after = s.shown_after and n.is_active
  join public.customers x on x.tenant_id = s.tenant_id and x.id = s.customer_id
  join public.customers c on c.tenant_id = s.tenant_id and c.id = coalesce(x.merged_into_customer_id, x.id) and c.status = 'active'
  join public.branches b on b.tenant_id = s.tenant_id and b.id = s.branch_id and b.is_active
  cross join lateral (select exists (
    select 1 from public.customer_flags f join public.flag_types t on t.tenant_id = f.tenant_id and t.id = f.flag_type_id
    where f.tenant_id = s.tenant_id and f.customer_id = c.id and f.removed_at is null and t.stops_contact) as no_contact) k
  where not coalesce(app.session_is_ai_connector(), false) and app.tenant_status(s.tenant_id) = 'active'
    and s.at > now() - interval '7 days' and s.at >= n.shown_from
    and app.next_step_open_at(s.tenant_id, s.branch_id, s.workspace_id)
    and not exists (select 1 from public.next_step_answers a where a.tenant_id = s.tenant_id and a.rule_id = n.id
                    and case when p_job_id is not null then a.job_id = p_job_id else a.job_id is null and a.recurring_plan_id = p_plan_id end)
    and (not n.is_only_without_active_plan or not exists (
      select 1 from public.recurring_plans p where p.tenant_id = s.tenant_id and p.workspace_id = n.workspace_id and p.ended_at is null and p.id is distinct from p_but_plan
        and p.customer_id = any (app.customer_family_ids(s.tenant_id, c.id))))
    -- What can't be done is not suggested.
    and case n.action
          when 'create_recurring_plan' then app.module_on(s.tenant_id, 'recurring_orders')
          when 'add_follow_up_call' then app.module_on(s.tenant_id, 'leads')
          when 'send_template' then p_job_id is not null and exists (select 1 from public.message_templates t where t.tenant_id = s.tenant_id and t.id = n.action_template_id and t.is_active and t.when_used = 'custom')
            and exists (select 1 from public.jobs j where j.tenant_id = s.tenant_id and j.id = p_job_id and app.msg_whatsapp_number(j) is not null)
          -- The form of a new order finds the customer by the number.
          when 'new_first_entry' then c.mobile is not null and app.next_step_open_at(s.tenant_id, s.branch_id, n.action_workspace_id)
          else true end
    -- "Do not contact": nothing that would call, write or come by itself.
    and (n.action in ('none', 'new_first_entry') or not k.no_contact)
$$;

-- What the panel shows. Null when there is nothing for this person.
create function public.next_steps(p jsonb) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job  uuid := nullif(p ->> 'job_id', '')::uuid;
  v_plan uuid := nullif(p ->> 'plan_id', '')::uuid;
  v_out  jsonb;
begin
  if app.current_staff_id() is null or num_nonnulls(v_job, v_plan) <> 1 then
    return null;
  end if;
  select jsonb_build_object(
    'today', app.leads_today(min(w.tenant_id::text)::uuid),
    'steps', jsonb_agg(jsonb_build_object(
      'rule_id', n.id, 'text', n.suggestion_text, 'action', n.action, 'customer_id', o.customer_id, 'workspace_id', o.workspace_id, 'branch_id', o.branch_id,
      'template_id', n.action_template_id, 'action_workspace_id', n.action_workspace_id,
      'action_workspace_name', (select a.display_name from public.workspaces a where a.tenant_id = n.tenant_id and a.id = n.action_workspace_id),
      'can_act', o.can_act,
      -- A day to call back can be given: calls are on, and the customer did not ask to be left alone.
      'can_call_back', app.module_on(n.tenant_id, 'leads') and not o.no_contact,
      -- A field person never has to answer: they stand at a door. Nor who can't do what is suggested.
      'must_answer', o.is_desk and o.can_act and w.is_next_step_compulsory) order by n.sort_order, n.created_at, n.id))
  into v_out
  from app.next_step_open(v_job, v_plan) o
  join public.next_step_rules n on n.id = o.rule_id
  join public.workspaces w on w.tenant_id = n.tenant_id and w.id = o.workspace_id
  having count(*) > 0;
  return v_out;
exception when invalid_text_representation then
  return null;
end;
$$;
comment on function public.next_steps(jsonb) is 'The open suggestions on one order or one ended recurring order, for people who have a part in it.';

-- ------------------------------------------------------------------------------------- 2. the answer
-- When a call of that day is due: at nine; for today, after nine, in an hour, before the day is over.
create function app.next_step_due(p_day date, p_now timestamptz, p_zone text) returns timestamptz
language sql stable
set search_path = ''
as $$
  select case when d.nine > p_now then d.nine
              else greatest(p_now, least(p_now + interval '1 hour', (p_day + 1)::timestamp at time zone p_zone - interval '1 minute')) end
  from (select (p_day + time '09:00') at time zone p_zone as nine) d
$$;

create function app.next_step_answer(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job    uuid := nullif(p ->> 'job_id', '')::uuid;
  v_plan   uuid := nullif(p ->> 'plan_id', '')::uuid;
  v_rule   uuid := nullif(p ->> 'rule_id', '')::uuid;
  v_made   uuid := nullif(p ->> 'made_plan_id', '')::uuid;
  v_entry  uuid;
  v_answer text := p ->> 'answer';
  v_why    text := nullif(p ->> 'declined_reason', '');
  v_text   text := nullif(btrim(coalesce(p ->> 'reason_text', '')), '');
  v_back   date := nullif(p ->> 'call_back_on', '')::date;
  v_call   date := nullif(p ->> 'call_on', '')::date;
  v_open   record;
  v_n      public.next_step_rules;
  v_today  date;
  v_id     uuid;
  v_item   uuid;
begin
  if num_nonnulls(v_job, v_plan) <> 1 or v_rule is null or v_answer is null or v_answer not in ('done', 'not_now', 'customer_declined') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_n from public.next_step_rules n where n.tenant_id = app.current_tenant_id() and n.id = v_rule;
  -- The new order this answer names: one of those just made, for the same customer, where it was suggested.
  if p ? 'made_job_ids' then
    if v_answer = 'done' and v_n.action = 'new_first_entry' and jsonb_typeof(p -> 'made_job_ids') = 'array' then
      select m.id into v_entry from public.jobs m
      where m.tenant_id = v_n.tenant_id and m.id in (select e::uuid from jsonb_array_elements_text(p -> 'made_job_ids') e) and m.workspace_id = v_n.action_workspace_id
        and m.created_by = app.current_staff_id() and m.created_at > now() - interval '1 hour'
        and app.resolve_merged_customer(m.tenant_id, m.customer_id) = app.resolve_merged_customer(m.tenant_id, coalesce(
          (select j.customer_id from public.jobs j where j.tenant_id = m.tenant_id and j.id = v_job),
          (select e.customer_id from public.recurring_plans e where e.tenant_id = m.tenant_id and e.id = v_plan)))
      order by m.created_at, m.id limit 1;
    end if;
    if v_entry is null then
      perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
    end if;
  end if;
  -- The recurring order this answer names: of the same customer and workspace, made just now from the suggestion.
  if v_made is not null then
    if v_answer <> 'done' or v_n.action is distinct from 'create_recurring_plan' or not exists (
      select 1 from public.recurring_plans m
      where m.tenant_id = v_n.tenant_id and m.id = v_made and m.workspace_id = v_n.workspace_id and m.created_by = app.current_staff_id() and m.created_at > now() - interval '1 hour'
        and app.resolve_merged_customer(m.tenant_id, m.customer_id) = app.resolve_merged_customer(m.tenant_id, coalesce(
          (select j.customer_id from public.jobs j where j.tenant_id = m.tenant_id and j.id = v_job),
          (select e.customer_id from public.recurring_plans e where e.tenant_id = m.tenant_id and e.id = v_plan)))) then
      perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
    end if;
  end if;
  select o.* into v_open from app.next_step_open(v_job, v_plan, v_made) o where o.rule_id = v_rule;
  if v_open.rule_id is null then
    -- Somebody else answered it a moment ago: nothing to tell off. Only for who could have answered it.
    if exists (select 1 from public.next_step_answers a where a.tenant_id = v_n.tenant_id and a.rule_id = v_n.id
               and case when v_job is not null then a.job_id = v_job else a.job_id is null and a.recurring_plan_id = v_plan end
               and (a.created_by = app.current_staff_id()
                    or ((v_job = any (app.my_job_ids_for('jobs')) or (app.has_permission('jobs.view_queue') and app.can_see_branch_for(a.branch_id, 'jobs')))
                        and (a.shown_after is distinct from 'rating_received' or a.branch_id = any (app.scorecard_rating_branch_ids()))))) then
      return jsonb_build_object('answered', true);
    end if;
    perform app.jobs_fail('not_there', 'This suggestion is not there any more.');
  end if;
  -- Who can't do it leaves it to somebody who can, but may write down that the customer said no.
  if v_answer <> 'customer_declined' and not v_open.can_act then
    perform app.jobs_fail('not_allowed', 'Leave this one to the office.', '42501');
  end if;
  v_today := app.leads_today(v_n.tenant_id);

  if v_answer = 'customer_declined' then
    if v_why is null or v_why not in ('price', 'not_needed_regularly', 'prefers_to_call', 'other') then
      perform app.jobs_fail('reason_needed', 'Choose why the customer said no.');
    end if;
    if v_why = 'other' and v_text is null then
      perform app.jobs_fail('reason_text_needed', 'Write the reason.');
    end if;
    if char_length(v_text) > 300 then
      perform app.jobs_fail('value_invalid', 'Too long.', '22023');
    end if;
    if v_back is not null and v_open.no_contact then
      perform app.jobs_fail('no_contact', 'This customer asked not to be contacted.');
    end if;
    if v_back is not null and (v_back < v_today or v_back > v_today + 366 or not app.module_on(v_n.tenant_id, 'leads')) then
      perform app.jobs_fail('day_invalid', 'Choose a day from today, within a year.');
    end if;
    v_call := null;
  else
    v_why := null; v_text := null; v_back := null;
    if v_answer = 'done' and v_n.action = 'add_follow_up_call' then
      if v_call is null then
        perform app.jobs_fail('day_needed', 'Choose the day of the call.');
      elsif v_call < v_today or v_call > v_today + 366 then
        perform app.jobs_fail('day_invalid', 'Choose a day from today, within a year.');
      end if;
    else
      v_call := null;
    end if;
  end if;

  -- Their details may be removed at this very moment: then nothing is written about them any more.
  perform 1 from public.customers c where c.tenant_id = v_n.tenant_id and c.id = v_open.customer_id and c.status = 'active' for share;
  if not found then
    perform app.jobs_fail('not_there', 'This suggestion is not there any more.');
  end if;
  insert into public.next_step_answers (tenant_id, branch_id, rule_id, customer_id, job_id, recurring_plan_id, made_plan_id, made_job_id, answer, action, shown_after, workspace_id, declined_reason, declined_reason_text, call_back_on, request_key, created_by)
  values (v_n.tenant_id, v_open.branch_id, v_n.id, v_open.customer_id, v_job, v_plan, v_made, v_entry, v_answer, v_n.action, v_n.shown_after,
          case when v_answer = 'customer_declined' then coalesce(v_n.action_workspace_id, v_n.workspace_id) end, v_why, v_text, v_back, gen_random_uuid(), app.current_staff_id())
  on conflict do nothing
  returning id into v_id;
  if v_id is not null and coalesce(v_back, v_call) is not null then
    insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, workspace_id, job_id, assigned_staff_id, due_at, note, dedupe_key, created_by)
    values (v_n.tenant_id, v_open.branch_id, 'next_step_call', v_open.customer_id, coalesce(v_n.action_workspace_id, v_n.workspace_id), v_job,
            (select s from app.branch_staff_with(v_n.tenant_id, v_open.branch_id, 'leads.work_own') s where s = app.current_staff_id()),
            app.next_step_due(coalesce(v_back, v_call), now(), (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = v_n.tenant_id)),
            v_n.suggestion_text, 'answer:' || v_id, app.current_staff_id())
    returning id into v_item;
  end if;
  return jsonb_build_object('answered', true, 'item_id', v_item);
end;
$$;

-- -------------------------------------------------------------------------------------- 3. the rules
create function app.next_step_save_rule(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_ws     uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_name   text := btrim(coalesce(p ->> 'name', ''));
  v_text   text := btrim(coalesce(p ->> 'suggestion_text', ''));
  v_after  text := coalesce(p ->> 'shown_after', '');
  v_action text := coalesce(p ->> 'action', '');
  v_to     uuid := nullif(p ->> 'action_workspace_id', '')::uuid;
  v_tpl    uuid := nullif(p ->> 'action_template_id', '')::uuid;
  v_old    public.next_step_rules;
  v_off    boolean;
begin
  if char_length(v_name) not between 2 and 80 then
    perform app.jobs_fail('name_invalid', 'Write a name of 2 to 80 letters.');
  end if;
  if char_length(v_text) not between 1 and 300 then
    perform app.jobs_fail('text_invalid', 'Write what to suggest, up to 300 letters.');
  end if;
  if v_after not in ('first_entry_saved', 'job_completed', 'rating_received', 'plan_expired')
     or v_action not in ('create_recurring_plan', 'new_first_entry', 'send_template', 'add_follow_up_call', 'none')
     or jsonb_typeof(p -> 'only_without_plan') is distinct from 'boolean' or jsonb_typeof(p -> 'is_active') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if not exists (select 1 from public.workspaces w where w.tenant_id = v_tenant and w.id = v_ws) then
    perform app.jobs_fail('workspace_invalid', 'Choose a workspace.');
  end if;
  if v_id is not null then
    select * into v_old from public.next_step_rules n where n.tenant_id = v_tenant and n.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('rule_not_found', 'This suggestion is not there any more.');
    end if;
  end if;
  -- Switching one off never fails on what it led to: that may be closed by now.
  v_off := v_old.id is not null and not (p ->> 'is_active')::boolean and v_old.action = v_action and v_old.shown_after = v_after and v_old.workspace_id = v_ws;
  if v_action <> 'new_first_entry' then
    v_to := null;
  elsif v_off and v_to = v_old.action_workspace_id then
    null;
  elsif v_to is null or not exists (select 1 from public.workspaces w where w.tenant_id = v_tenant and w.id = v_to and w.is_active) then
    perform app.jobs_fail('action_workspace_invalid', 'Choose the workspace of the new order.');
  end if;
  if v_action <> 'send_template' then
    v_tpl := null;
  elsif v_off and v_tpl = v_old.action_template_id then
    null;
  elsif v_after = 'plan_expired' then
    perform app.jobs_fail('action_not_there', 'After a recurring order has ended, use its own ready message.');
  elsif v_tpl is null or not exists (select 1 from public.message_templates t where t.tenant_id = v_tenant and t.workspace_id = v_ws and t.id = v_tpl and t.when_used = 'custom') then
    perform app.jobs_fail('action_template_invalid', 'Choose a message of this workspace.');
  end if;
  if v_id is null then
    insert into public.next_step_rules (tenant_id, workspace_id, name, shown_after, suggestion_text, action, action_workspace_id, action_template_id, is_only_without_active_plan, is_active, created_by)
    values (v_tenant, v_ws, v_name, v_after, v_text, v_action, v_to, v_tpl, (p ->> 'only_without_plan')::boolean, (p ->> 'is_active')::boolean, app.current_staff_id())
    returning id into v_id;
  else
    update public.next_step_rules n
    set workspace_id = v_ws, name = v_name, shown_after = v_after, suggestion_text = v_text, action = v_action, action_workspace_id = v_to, action_template_id = v_tpl,
        is_only_without_active_plan = (p ->> 'only_without_plan')::boolean, is_active = (p ->> 'is_active')::boolean,
        -- Better words change nothing; anything else starts it afresh, so it never comes up on old orders.
        shown_from = case when ((p ->> 'is_active')::boolean and not n.is_active)
                            or (n.workspace_id, n.shown_after, n.action, n.action_workspace_id, n.action_template_id, n.is_only_without_active_plan)
                               is distinct from (v_ws, v_after, v_action, v_to, v_tpl, (p ->> 'only_without_plan')::boolean)
                          then now() else n.shown_from end
    where n.tenant_id = v_tenant and n.id = v_id;
  end if;
  return jsonb_build_object('id', v_id);
end;
$$;

create function public.next_step_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if p_action = 'answer' then
    return jsonb_build_object('ok', true, 'data', app.next_step_answer(v));
  end if;
  if p_action not in ('save_rule', 'save_compulsory') or p_action is null then
    perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end if;
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner changes the next steps.', '42501');
  end if;
  if p_action = 'save_rule' then
    v_out := app.next_step_save_rule(v);
  else
    if jsonb_typeof(v -> 'on') is distinct from 'boolean' then
      perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
    end if;
    update public.workspaces w set is_next_step_compulsory = (v ->> 'on')::boolean
    where w.tenant_id = app.current_tenant_id() and w.id = nullif(v ->> 'workspace_id', '')::uuid;
    if not found then
      perform app.jobs_fail('workspace_invalid', 'Choose a workspace.');
    end if;
  end if;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;
comment on function public.next_step_action(uuid, inet, text, jsonb) is 'Answers to a suggestion, and the Owner''s rules. Server only.';

-- --------------------------------------------------------------------- 4. customers who said no
-- Those who said no to a recurring order when it was suggested, and have none now. It runs with the reader's
-- own rights, but a recurring order at a location the reader does not see counts too.
create function app.next_step_has_order(p_answer_id uuid) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return exists (
    select 1 from public.next_step_answers a
    join public.recurring_plans r on r.tenant_id = a.tenant_id and r.workspace_id = a.workspace_id and r.ended_at is null
    where a.id = p_answer_id and a.tenant_id = app.current_tenant_id()
      and (a.created_by = app.current_staff_id() or a.branch_id = any (app.branch_ids_with('jobs.view_queue')))
      and r.customer_id = any (app.customer_family_ids(a.tenant_id, app.resolve_merged_customer(a.tenant_id, a.customer_id))));
end;
$$;

create function public.next_step_declined(p jsonb default '{}') returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_branch uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_ws     uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_page   integer := least(greatest(coalesce((p ->> 'page')::integer, 1), 1), 10000);
  -- A name or a part of a number, as in the list of recurring orders.
  v_text   text := replace(replace(replace(left(nullif(btrim(p ->> 'search'), ''), 80), '\', '\\'), '%', '\%'), '_', '\_');
  v_digits text := nullif(regexp_replace(coalesce(p ->> 'search', ''), '\D', '', 'g'), '');
  v_out    jsonb;
begin
  if v_tenant is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_tenant, 'recurring_orders') then
    return null;
  end if;
  with said as (
    select distinct on (c.id, a.workspace_id) a.*, c.id as now_customer_id, c.name as customer_name, c.mobile
    from public.next_step_answers a
    join public.customers x on x.tenant_id = a.tenant_id and x.id = a.customer_id
    join public.customers c on c.tenant_id = a.tenant_id and c.id = coalesce(x.merged_into_customer_id, x.id) and c.status = 'active'
    where a.tenant_id = v_tenant and a.answer = 'customer_declined' and a.action = 'create_recurring_plan'
      and (v_branch is null or a.branch_id = v_branch) and (v_ws is null or a.workspace_id = v_ws)
      and (v_text is null or c.name ilike '%' || v_text || '%' or (char_length(v_digits) >= 3 and c.mobile like '%' || v_digits || '%'))
    order by c.id, a.workspace_id, a.created_at desc
  ),
  listed as (
    select s.*, row_number() over (order by s.created_at desc, s.id) as n from said s
    where not app.next_step_has_order(s.id)
  )
  select jsonb_build_object('total', (select count(*) from listed), 'page', v_page, 'page_size', 50,
    'rows', coalesce((select jsonb_agg(jsonb_build_object(
        'id', l.id, 'customer_id', l.now_customer_id, 'customer_name', l.customer_name, 'mobile', l.mobile, 'workspace_id', l.workspace_id,
        'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = l.tenant_id and w.id = l.workspace_id),
        'branch_name', (select b.name from public.branches b where b.tenant_id = l.tenant_id and b.id = l.branch_id),
        'declined_reason', l.declined_reason, 'reason_text', l.declined_reason_text, 'call_back_on', l.call_back_on, 'at', l.created_at,
        'by', (select sd.full_name from public.staff_directory() sd where sd.id = l.created_by)) order by l.n)
      from listed l where l.n > (v_page - 1) * 50 and l.n <= v_page * 50), '[]'::jsonb))
  into v_out;
  return v_out;
exception when invalid_text_representation or numeric_value_out_of_range then
  return null;
end;
$$;
comment on function public.next_step_declined(jsonb) is 'Customers who said no to a suggested recurring order and have none now.';

-- The one door for saves with a one-time key knows this one too. Its live text is kept.
do $$
declare v_def text := pg_get_functiondef('public.keyed_action(text, uuid, inet, text, jsonb, text)'::regprocedure);
begin
  if position('''next_step_action''' in v_def) = 0 then
    if position('''scorecard_action'',' in v_def) = 0 then
      raise exception 'keyed_action has a new shape: add next_step_action by hand.';
    end if;
    execute replace(v_def, '''scorecard_action'',', '''scorecard_action'', ''next_step_action'',');
  end if;
end;
$$;

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where (n.nspname = 'app' and (p.proname ~ '^next_step_' or p.proname in ('tg_next_step_answers_guard', 'tg_customers_next_steps'))) or (n.nspname = 'public' and p.proname in ('next_steps', 'next_step_declined', 'next_step_action'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', v_f);
  end loop;
end;
$$;
grant execute on function public.next_steps(jsonb), public.next_step_declined(jsonb), app.next_step_has_order(uuid) to authenticated;
grant execute on function public.next_step_action(uuid, inet, text, jsonb) to service_role;
