-- Milestone 8 (Phase 2 section 9): disputes on incentive lines, corrections of paid lines, and one rule
-- for the amount to pay. Decisions DL-6200 to DL-6207.
-- Nothing already stored is changed: the new columns start empty (or at their standing default).

-- ------------------------------------------------------------------ 1. what a line can carry now
alter table public.incentive_lines
  add column override_amount   numeric(14, 2),
  add column origin            text not null default 'calculated'
    check (origin in ('calculated', 'by_hand', 'carried')),
  add column corrects_line_id  uuid,
  add column correct_reason    text check (char_length(btrim(correct_reason)) between 1 and 300),
  add column by_hand_staff_ids uuid[] not null default '{}';

alter table public.incentive_lines
  add constraint incentive_lines_corrects_fkey foreign key (tenant_id, corrects_line_id)
    references public.incentive_lines (tenant_id, id) on delete restrict,
  -- A plus stays a plus and a minus stays a minus.
  add constraint incentive_lines_override_check check (override_amount is null or override_amount * amount > 0),
  add constraint incentive_lines_origin_link_check check (
    case origin when 'calculated' then corrects_line_id is null and correct_reason is null
                when 'by_hand' then corrects_line_id is not null and correct_reason is not null and line_kind = 'correction'
                else corrects_line_id is not null and line_kind = 'correction' end);
create index incentive_lines_corrects_idx on public.incentive_lines (tenant_id, corrects_line_id)
  where corrects_line_id is not null;
-- The minus lines that wait for a person's next payment.
create index incentive_lines_waiting_minus_idx on public.incentive_lines (tenant_id, staff_id)
  where status = 'approved' and amount < 0;

comment on column public.incentive_lines.override_amount is
  'The amount an approver decided in a dispute. The first amount stays in "amount"; read app.incentive_to_pay(line).';
comment on column public.incentive_lines.origin is
  'calculated = made by a rule; by_hand = a correction an approver added to a paid line; carried = the part of a minus that did not fit in a payment.';
comment on column public.incentive_lines.by_hand_staff_ids is
  'Who raised this amount by hand. They cannot also mark it paid (the Owner can).';

-- The one rule for "amount to pay". Everything that shows or adds up incentives reads this.
create function app.incentive_to_pay(p_line public.incentive_lines) returns numeric
language sql immutable as $$ select coalesce((p_line).override_amount, (p_line).amount) $$;
comment on function app.incentive_to_pay(public.incentive_lines) is
  'The amount to pay for an incentive line: what a dispute decided, or else what the rule gave.';

-- The part of a line that a person decided and no rule gave, for the amount the rule gives now:
--   a correction by hand                    counts in full
--   an amount somebody raised               the extra counts in full
--   an amount somebody lowered              the cut counts in full, or by its share when the rule gives less now
--   an amount to take back that was eased   not here: see app.incentive_eased
create function app.incentive_by_hand(p_line public.incentive_lines, p_given numeric) returns numeric
language sql immutable as $$
  select case
    when (p_line).origin = 'by_hand' then coalesce((p_line).override_amount, (p_line).amount)
    when (p_line).override_amount is null then 0
    when (p_line).override_amount < (p_line).amount then
      round(((p_line).override_amount - (p_line).amount)
            * least(1, p_given / coalesce(nullif(coalesce((p_line).calc ->> 'calculated', (p_line).calc ->> 'due')::numeric, 0),
                                          nullif(p_given, 0), 1)), 2)
    when (p_line).amount > 0 then (p_line).override_amount - (p_line).amount
    else 0 end
$$;

-- How much of an amount to take back somebody let go: by changing it, or by rejecting the rest of a
-- correction by hand. It counts only while there is something to take back.
create function app.incentive_eased(p_line public.incentive_lines) returns numeric
language sql immutable as $$
  select case
    when (p_line).origin = 'by_hand' or (p_line).amount > 0 then 0
    when (p_line).status = 'rejected' and (p_line).decided_by is not null then -(p_line).amount
    else greatest(0, coalesce((p_line).override_amount, (p_line).amount) - (p_line).amount) end
$$;

-- A correction by hand, or what was carried on from one.
create function app.incentive_line_is_by_hand(p_line public.incentive_lines) returns boolean
language sql stable set search_path = '' as $$
  select (p_line).origin = 'by_hand'
         or (p_line).origin = 'carried'
            and exists (select 1 from public.incentive_lines r
                        where r.tenant_id = (p_line).tenant_id and r.id = (p_line).corrects_line_id and r.origin = 'by_hand')
$$;

-- Whether the rule gave the person anything on the order when the line was made.
create function app.incentive_line_earned(p_line public.incentive_lines) returns boolean
language sql immutable as $$
  select coalesce(coalesce((p_line).calc ->> 'calculated', (p_line).calc ->> 'due')::numeric, 1) > 0
$$;

-- ------------------------------------------------------------------ 2. one dispute per line, for ever
alter table public.incentive_disputes drop constraint incentive_disputes_status_check;
alter table public.incentive_disputes drop constraint incentive_disputes_new_amount_check;
alter table public.incentive_disputes
  add constraint incentive_disputes_status_check check (status in ('open', 'kept', 'changed', 'rejected', 'closed')),
  -- A disputed minus is changed to another minus.
  add constraint incentive_disputes_new_amount_check check (new_amount * old_amount > 0),
  -- "Closed" = the order changed and the line was worked out again: nobody decided.
  add constraint incentive_disputes_closed_check check (status <> 'closed' or decided_by is null);
drop index public.incentive_disputes_open_uq;
create unique index incentive_disputes_line_uq on public.incentive_disputes (tenant_id, line_id);
create index incentive_disputes_open_idx on public.incentive_disputes (tenant_id, line_id) where status = 'open';

-- ------------------------------------------------------------------ 3. guards
create or replace function app.tg_incentive_lines_guard() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_override boolean;
begin
  if tg_op = 'DELETE' then
    raise exception 'Incentive lines can never be deleted.' using errcode = '42501';
  end if;
  if (new.tenant_id, new.branch_id, new.workspace_id, new.job_id, new.rule_id, new.staff_id, new.line_kind, new.amount,
      new.earned_on, new.calc, new.origin, new.corrects_line_id, new.correct_reason)
     is distinct from
     (old.tenant_id, old.branch_id, old.workspace_id, old.job_id, old.rule_id, old.staff_id, old.line_kind, old.amount,
      old.earned_on, old.calc, old.origin, old.corrects_line_id, old.correct_reason) then
    raise exception 'An incentive line''s amount, person, job and rule never change. Add a correction instead.'
      using errcode = '42501';
  end if;
  if old.status in ('settled', 'rejected') then
    raise exception 'A % incentive line never changes.', old.status using errcode = '42501';
  end if;
  -- The amount a dispute decided is written once, together with who decided it.
  v_override := old.override_amount is null and new.override_amount is not null;
  if new.override_amount is distinct from old.override_amount and not v_override then
    raise exception 'A decided amount never changes.' using errcode = '42501';
  end if;
  -- So is the name of whoever rejects an amount to take back.
  if new.by_hand_staff_ids is distinct from old.by_hand_staff_ids and not v_override
     and not (new.status = 'rejected' and old.status <> 'rejected' and new.amount < 0 and new.decided_by is not null
              and new.by_hand_staff_ids @> old.by_hand_staff_ids) then
    raise exception 'Who decided an amount never changes.' using errcode = '42501';
  end if;
  if new.status = old.status and not v_override then
    raise exception 'An incentive line changes only by moving its status forward.' using errcode = '42501';
  end if;
  if v_override and new.status <> 'approved' then
    raise exception 'A line with a decided amount is approved.' using errcode = '42501';
  end if;
  if new.status <> old.status
     and not ((old.status = 'pending_approval' and new.status in ('approved', 'rejected'))
              or (old.status = 'approved' and new.status in ('settled', 'rejected'))) then
    raise exception 'An incentive line cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  -- What was decided earlier stays: approving keeps nothing to overwrite; settling keeps the approval.
  if old.decided_at is not null and (new.decided_at, new.decided_by) is distinct from (old.decided_at, old.decided_by)
     and new.status <> 'rejected' then
    raise exception 'The approval of an incentive line never changes.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- While a dispute is open the line stands still; a decided amount comes only from a dispute.
create or replace function app.tg_incentive_lines_open_dispute() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status <> old.status
     and exists (select 1 from public.incentive_disputes d
                 where d.tenant_id = new.tenant_id and d.line_id = new.id and d.status = 'open') then
    raise exception 'This line is disputed. Decide the dispute first.' using errcode = '23514', hint = 'line_disputed';
  end if;
  if new.override_amount is distinct from old.override_amount
     and not exists (select 1 from public.incentive_disputes d
                     where d.tenant_id = new.tenant_id and d.line_id = new.id and d.status = 'changed'
                       and d.new_amount = new.override_amount) then
    raise exception 'The amount of a line is changed only by deciding its dispute.' using errcode = '23514';
  end if;
  return new;
end;
$$;
drop trigger incentive_lines_open_dispute on public.incentive_lines;
create trigger incentive_lines_open_dispute before update of status, override_amount on public.incentive_lines
  for each row execute function app.tg_incentive_lines_open_dispute();

-- ------------------------------------------------------------------ 4. who is told, who may decide
create function app.earnings_is_owner(p_tenant_id uuid, p_staff_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.staff_profiles sp
                 join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                 where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and r.is_built_in and r.base_key = 'owner')
$$;

-- Everybody who may decide a dispute of this person at this location: people with the approve right
-- there, the named approver, and every Owner. Never the person themselves; an Owner's dispute is
-- decided by another Owner only (DL-6202).
create function app.earnings_approvers_of(p_tenant_id uuid, p_branch_id uuid, p_staff_id uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select x from (
    select s as x from app.branch_staff_with(p_tenant_id, p_branch_id, 'earnings.approve') s
    union
    select sp.id from public.staff_profiles sp
    join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and r.is_active
    where sp.tenant_id = p_tenant_id and sp.status = 'active'
      and ((r.is_built_in and r.base_key = 'owner')
           or (exists (select 1 from public.role_permissions rp where rp.tenant_id = sp.tenant_id and rp.role_id = r.id
                         and rp.permission_key = 'earnings.approve' and rp.is_granted)
               and not app.staff_area_off_at(p_tenant_id, sp.id, p_branch_id, 'earnings')
               and (exists (select 1 from public.staff_profiles m where m.tenant_id = p_tenant_id and m.id = p_staff_id
                              and m.incentive_approver_staff_id = sp.id)
                    or exists (select 1 from public.role_permissions rp where rp.tenant_id = sp.tenant_id and rp.role_id = r.id
                                 and rp.permission_key = 'access.all_branches' and rp.is_granted))))
  ) q where x <> p_staff_id
        and (not app.earnings_is_owner(p_tenant_id, p_staff_id) or app.earnings_is_owner(p_tenant_id, x))
$$;

-- Tells one active person about their own incentive.
create function app.earnings_tell(p_tenant_id uuid, p_staff_id uuid, p_event text, p_params jsonb, p_type text, p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.staff_profiles sp where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'active') then
    perform app.notify(p_tenant_id, p_staff_id, p_event, p_params, p_type, p_id,
                       case when app.auth_landing(p_staff_id) = 'field' then '/field/earnings' else '/earnings/mine' end);
  end if;
end;
$$;

-- ------------------------------------------------------------------ 5. working an order out again
-- As before, with three additions: what a person decided by hand is kept on top of what the rule gives
-- (DL-6203), a dispute on a line that is replaced is closed and the person told (DL-6204), and a person
-- whose paid line is corrected is told.
create or replace function app.incentive_recalc_job(p_job_id uuid, p_reason text) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_job      public.jobs;
  v_tz       text;
  v_today    date;
  v_rule     public.incentive_rules;
  v_calc     jsonb;
  v_line     jsonb;
  v_key      record;
  v_open     numeric;
  v_kept     numeric;
  v_settled  numeric;
  v_given    numeric;
  v_due      numeric;
  v_new      numeric;
  v_new_id   uuid;
  v_by_hand  numeric;
  v_eased    numeric;
  v_hand_ids uuid[];
  v_dispute  public.incentive_disputes;
  v_status   text;
  v_was_settled boolean;
  v_made     integer := 0;
  v_due_all  jsonb := '[]'::jsonb;
  v_d        jsonb;
begin
  -- One recalculation of a job at a time (two edits saved at once cannot both add a line): lock the
  -- job's row. A row lock, not an advisory lock, so a bulk change of thousands of jobs in one
  -- transaction does not fill the shared lock table (max_locks_per_transaction). "No key update",
  -- not "update": an invoice row or assignment being added already holds the light key-share lock
  -- on its job, and a full update lock would make two such saves deadlock (review R1).
  select * into v_job from public.jobs j where j.id = p_job_id for no key update;
  if v_job.id is null then
    return 0;
  end if;
  -- Nothing to do for a job that is not completed and never had a line (the common case).
  if v_job.completed_at is null
     and not exists (select 1 from public.incentive_lines l where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id) then
    return 0;
  end if;

  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  v_today := (now() at time zone v_tz)::date;

  if v_job.completed_at is not null and v_job.cancelled_at is null then
    for v_rule in
      select r.* from public.incentive_rules r
      where r.tenant_id = v_job.tenant_id and r.workspace_ids @> array[v_job.workspace_id]
        and (r.is_active
             or exists (select 1 from public.incentive_lines l
                        where l.tenant_id = r.tenant_id and l.job_id = v_job.id and l.rule_id = r.id))
      order by r.created_at, r.id
    loop
      v_calc := app.incentive_job_calc(app.incentive_rule_json(v_rule), v_job.id);
      if (v_calc ->> 'applies')::boolean then
        for v_line in select x from jsonb_array_elements(v_calc -> 'lines') x loop
          v_due_all := v_due_all || jsonb_build_array(jsonb_build_object(
            'rule_id', v_rule.id, 'staff_id', v_line -> 'staff_id', 'amount', v_line -> 'amount',
            'earned_on', v_calc -> 'earned_on',
            'calc', v_line || jsonb_strip_nulls(jsonb_build_object(
                      'rule_name', v_rule.rule_name, 'basis', v_rule.basis, 'sales', v_calc -> 'sales',
                      'percent', v_rule.percent, 'flat_amount', v_rule.flat_amount, 'tier_measure', v_rule.tier_measure))));
        end loop;
      end if;
    end loop;
  end if;

  for v_key in
    select k.rule_id, k.staff_id from (
      select (d ->> 'rule_id')::uuid as rule_id, (d ->> 'staff_id')::uuid as staff_id from jsonb_array_elements(v_due_all) d
      union
      select l.rule_id, l.staff_id from public.incentive_lines l where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
    ) k
    order by k.rule_id, k.staff_id
  loop
    -- A line an approver rejected stays rejected: nothing more for this person from this rule (DL-116).
    -- A rejected correction by hand, or the rest of one, only takes that correction away.
    continue when exists (select 1 from public.incentive_lines l
                          where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id
                            and l.staff_id = v_key.staff_id and l.status = 'rejected' and l.decided_by is not null
                            and not app.incentive_line_is_by_hand(l));
    v_d := (select d from jsonb_array_elements(v_due_all) d
            where (d ->> 'rule_id')::uuid = v_key.rule_id and (d ->> 'staff_id')::uuid = v_key.staff_id limit 1);
    v_given := coalesce((v_d ->> 'amount')::numeric, 0);

    -- What people decided stays decided, also on a line that was replaced. What was decided while the
    -- person earned from the order counts while they earn from it; what was decided about a line that
    -- took everything back counts while nothing is due. Together never below zero. An amount to take back
    -- that was eased leaves the person at most what they were paid: it is never paid out on top.
    select coalesce(sum(app.incentive_to_pay(l)) filter (where l.status = 'settled'), 0),
           coalesce(sum(app.incentive_to_pay(l)) filter (where l.status in ('pending_approval', 'approved')), 0),
           coalesce(sum(app.incentive_to_pay(l)) filter (where l.status in ('pending_approval', 'approved')
                      and l.origin = 'by_hand' and app.incentive_line_earned(l) = (v_given > 0)), 0),
           coalesce(sum(app.incentive_by_hand(l, v_given)) filter (where not (l.status = 'rejected' and l.decided_by is not null)
                      and app.incentive_line_earned(l) = (v_given > 0)), 0),
           coalesce(sum(app.incentive_eased(l)) filter (where app.incentive_line_earned(l) = (v_given > 0)), 0),
           coalesce(bool_or(l.status = 'settled'), false)
    into v_settled, v_open, v_kept, v_by_hand, v_eased, v_was_settled
    from public.incentive_lines l
    where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id and l.staff_id = v_key.staff_id;
    v_due := greatest(0, v_given + v_by_hand);
    v_due := v_due + least(v_eased, greatest(0, v_settled - v_due));
    continue when v_due = v_settled + v_open;

    for v_dispute in
      update public.incentive_disputes d set status = 'closed', decided_at = now()
      from public.incentive_lines l
      where d.tenant_id = v_job.tenant_id and d.status = 'open' and l.tenant_id = d.tenant_id and l.id = d.line_id
        and l.job_id = v_job.id and l.rule_id = v_key.rule_id and l.staff_id = v_key.staff_id
        and not (l.origin = 'by_hand' and app.incentive_line_earned(l) = (v_given > 0))
      returning d.*
    loop
      perform app.earnings_tell(v_job.tenant_id, v_dispute.staff_id, 'earnings.dispute_closed',
                                jsonb_build_object('job_number', v_job.job_number), 'incentive_disputes', v_dispute.id);
    end loop;

    -- Corrections by hand stay as they are, with their reason; the rest is replaced by one line.
    update public.incentive_lines l
    set status = 'rejected', reject_reason = p_reason, decided_at = now(), decided_by = null
    where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id
      and l.staff_id = v_key.staff_id and l.status in ('pending_approval', 'approved')
      and not (l.origin = 'by_hand' and app.incentive_line_earned(l) = (v_given > 0));

    v_new := v_due - v_settled - v_kept;
    if v_new <> 0 then
      select case when sp.is_incentive_approval_needed then 'pending_approval' else 'approved' end
      into v_status from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = v_key.staff_id;
      -- Whoever raised an amount that now sits in the new line still cannot mark it paid.
      select coalesce(array_agg(distinct h), '{}') into v_hand_ids
      from public.incentive_lines l cross join lateral unnest(l.by_hand_staff_ids) h
      where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id and l.rule_id = v_key.rule_id
        and l.staff_id = v_key.staff_id
        and (l.status = 'rejected' and l.decided_by is null
             -- An amount given again after it was taken back brings its decided part with it.
             or v_new > 0 and l.status <> 'rejected' and app.incentive_line_earned(l) = (v_given > 0));
      -- So does whoever gives an amount by correcting who did the order.
      if v_new > 0 and nullif(current_setting('app.incentive_given_by', true), '') is not null
         and not current_setting('app.incentive_given_by', true)::uuid = any (v_hand_ids) then
        v_hand_ids := v_hand_ids || current_setting('app.incentive_given_by', true)::uuid;
      end if;
      insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount,
                                          status, earned_on, calc, decided_at, by_hand_staff_ids, created_by)
      select v_job.tenant_id, v_job.branch_id, v_job.workspace_id, v_job.id, v_key.rule_id, v_key.staff_id,
             case when v_was_settled or v_new < 0 then 'correction' else 'earning' end,
             v_new, v_status,
             -- A correction after a payout belongs to today; a first earning to the job's day (review N1).
             case when v_was_settled then v_today else coalesce((v_d ->> 'earned_on')::date, v_today) end,
             coalesce(v_d -> 'calc', '{}'::jsonb)
               || jsonb_build_object('reason', p_reason, 'due', v_due, 'settled_before', v_settled, 'calculated', v_given)
               || case when v_by_hand <> 0 then jsonb_build_object('by_hand', v_by_hand) else '{}'::jsonb end,
             case when v_status = 'approved' then now() end, v_hand_ids,
             -- Whoever's action made the line, when they are of this company (a background run: nobody).
             (select sp.id from public.staff_profiles sp
              where sp.tenant_id = v_job.tenant_id and sp.id = app.current_staff_id())
      returning id into v_new_id;
      v_made := v_made + 1;
      if v_was_settled then
        perform app.earnings_tell(v_job.tenant_id, v_key.staff_id, 'earnings.line_corrected',
                                  jsonb_build_object('job_number', v_job.job_number), 'incentive_lines', v_new_id);
      end if;
      update public.incentive_rules r set first_used_at = now()
      where r.tenant_id = v_job.tenant_id and r.id = v_key.rule_id and r.first_used_at is null;
    end if;
  end loop;
  return v_made;
end;
$$;

-- ------------------------------------------------------------------ 6. raising and deciding a dispute
-- Locks the line's order first and then the line: the order every other change of a line takes (DL-115).
create function app.earnings_lock_line(p_tenant_id uuid, p_line_id uuid) returns public.incentive_lines
language plpgsql set search_path = '' as $$
declare
  v_line public.incentive_lines;
begin
  perform 1 from public.jobs j
  where j.tenant_id = p_tenant_id
    and j.id = (select l.job_id from public.incentive_lines l where l.tenant_id = p_tenant_id and l.id = p_line_id)
  for no key update;
  select * into v_line from public.incentive_lines l where l.tenant_id = p_tenant_id and l.id = p_line_id for update;
  if v_line.id is null then
    perform app.jobs_fail('not_found', 'Line not found.', 'P0002');
  end if;
  return v_line;
end;
$$;

-- A rest that was carried to the next payment is the same matter as the minus it comes from.
create function app.incentive_line_was_disputed(p_line public.incentive_lines) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.incentive_disputes d
    join public.incentive_lines l on l.tenant_id = d.tenant_id and l.id = d.line_id
    where d.tenant_id = (p_line).tenant_id and d.staff_id = (p_line).staff_id
      and case when l.origin = 'carried' then l.corrects_line_id else l.id end
          = case when (p_line).origin = 'carried' then (p_line).corrects_line_id else (p_line).id end)
$$;

create function app.earnings_dispute_line(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller record;
  v_line   public.incentive_lines;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_id     uuid;
  v_job    text;
begin
  select * into v_caller from app.jobs_caller();
  if not app.earnings_can_view_own() then
    perform app.jobs_fail('not_allowed', 'Your role does not show incentives.', '42501');
  end if;
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  v_line := app.earnings_lock_line(v_caller.tenant_id, (p_args ->> 'line_id')::uuid);
  -- Somebody else's line is not named: it is simply not there.
  if v_line.staff_id <> v_caller.staff_id then
    perform app.jobs_fail('not_found', 'Line not found.', 'P0002');
  end if;
  if v_line.status = 'settled' then
    perform app.jobs_fail('line_paid', 'A paid line cannot be disputed.');
  end if;
  if v_line.status = 'rejected' then
    perform app.jobs_fail('line_status_changed', 'This line was rejected.');
  end if;
  if app.incentive_line_was_disputed(v_line) then
    perform app.jobs_fail('already_disputed', 'A line can be disputed once.');
  end if;
  insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key, created_by)
  values (v_line.tenant_id, v_line.branch_id, v_line.id, v_line.staff_id, v_reason, v_line.amount, gen_random_uuid(), v_caller.staff_id)
  returning id into v_id;
  select j.job_number into v_job from public.jobs j where j.tenant_id = v_line.tenant_id and j.id = v_line.job_id;
  perform app.notify(v_line.tenant_id, s, 'earnings.dispute_raised',
                     jsonb_build_object('job_number', v_job,
                                        'staff_name', (select sp.full_name from public.staff_profiles sp
                                                       where sp.tenant_id = v_line.tenant_id and sp.id = v_line.staff_id)),
                     'incentive_disputes', v_id, '/earnings/lines?status=disputed')
  from app.earnings_approvers_of(v_line.tenant_id, v_line.branch_id, v_line.staff_id) s;
  return jsonb_build_object('dispute_id', v_id);
end;
$$;

-- A signed amount with at most two decimals, never zero.
create function app.earnings_signed(p_value text) returns numeric
language plpgsql immutable set search_path = '' as $$
begin
  if p_value is null or p_value !~ '^-?[0-9]{1,9}(\.[0-9]{1,2})?$' or p_value::numeric = 0 then
    perform app.jobs_fail('amount_invalid', 'Type an amount with at most two decimals.');
  end if;
  return p_value::numeric(14, 2);
end;
$$;

-- What can still be taken back from a person for one order and one rule: what was paid, less every amount
-- to take back that waits. An amount that is not paid yet does not count: it can still be rejected.
create function app.incentive_net(p_line public.incentive_lines) returns numeric
language sql stable set search_path = '' as $$
  select coalesce(sum(app.incentive_to_pay(l)), 0) from public.incentive_lines l
  where l.tenant_id = (p_line).tenant_id and l.job_id = (p_line).job_id and l.rule_id = (p_line).rule_id
    and l.staff_id = (p_line).staff_id
    and (l.status = 'settled' or l.status <> 'rejected' and l.amount < 0)
$$;

-- After somebody rejected or lowered an amount: when the rest would come out below zero because a
-- correction by hand went with it, the order is worked out again.
create function app.incentive_not_below_zero(p_line public.incentive_lines) returns void
language plpgsql set search_path = '' as $$
begin
  if (select sum(app.incentive_to_pay(l)) from public.incentive_lines l
      where l.tenant_id = (p_line).tenant_id and l.job_id = (p_line).job_id and l.rule_id = (p_line).rule_id
        and l.staff_id = (p_line).staff_id and l.status <> 'rejected') < 0 then
    perform app.incentive_recalc_job((p_line).job_id, 'Worked out again after a decision');
  end if;
end;
$$;

create function app.earnings_decide_dispute(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller   record;
  v_line     public.incentive_lines;
  v_dispute  public.incentive_disputes;
  v_decision text := p_args ->> 'decision';
  v_note     text := nullif(btrim(coalesce(p_args ->> 'note', '')), '');
  v_new      numeric;
begin
  select * into v_caller from app.jobs_caller();
  if v_decision is null or v_decision not in ('keep', 'change', 'reject') then
    perform app.jobs_fail('value_invalid', 'Choose keep, change or reject.', '22023');
  end if;
  select * into v_dispute from public.incentive_disputes d
  where d.tenant_id = v_caller.tenant_id and d.id = (p_args ->> 'dispute_id')::uuid;
  if v_dispute.id is null then
    perform app.jobs_fail('not_found', 'Dispute not found.', 'P0002');
  end if;
  v_line := app.earnings_lock_line(v_caller.tenant_id, v_dispute.line_id);
  -- Nobody decides their own dispute, the Owner included (DL-6202).
  if v_line.staff_id = v_caller.staff_id then
    perform app.jobs_fail('own_dispute', 'Somebody else must decide your dispute.', '42501');
  end if;
  if not app.earnings_may_approve(v_line)
     or (app.earnings_is_owner(v_line.tenant_id, v_line.staff_id) and not coalesce(app.is_owner(), false)) then
    perform app.jobs_fail('not_allowed', 'You cannot decide this dispute.', '42501');
  end if;
  select * into v_dispute from public.incentive_disputes d
  where d.tenant_id = v_caller.tenant_id and d.id = v_dispute.id for update;
  if v_dispute.status <> 'open' then
    perform app.jobs_fail('dispute_decided', 'This dispute is no longer open.');
  end if;
  if v_note is null or char_length(v_note) > 300 then
    perform app.jobs_fail('note_required', 'Write a note of up to 300 characters.');
  end if;
  if v_decision = 'change' then
    v_new := app.earnings_signed(p_args ->> 'new_amount');
    if v_new * v_line.amount < 0 or v_new = v_line.amount then
      perform app.jobs_fail('new_amount_invalid', 'Type another amount, a plus for a plus and a minus for a minus.');
    end if;
    if v_line.amount < 0 and app.incentive_net(v_line) - v_line.amount + v_new < 0 then
      perform app.jobs_fail('more_than_paid', 'Not more can be taken back than was paid for this order.');
    end if;
  end if;

  update public.incentive_disputes d
  set status = case v_decision when 'keep' then 'kept' when 'change' then 'changed' else 'rejected' end,
      new_amount = v_new, decision_note = v_note, decided_by = v_caller.staff_id, decided_at = now()
  where d.tenant_id = v_caller.tenant_id and d.id = v_dispute.id;

  if v_decision = 'reject' then
    update public.incentive_lines l
    set status = 'rejected', reject_reason = v_note, decided_by = v_caller.staff_id, decided_at = now(),
        by_hand_staff_ids = case when l.amount < 0 and not v_caller.staff_id = any (l.by_hand_staff_ids)
                                 then l.by_hand_staff_ids || v_caller.staff_id else l.by_hand_staff_ids end
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
  elsif v_decision = 'change' or v_line.status = 'pending_approval' then
    -- An approval given earlier stays on the line; the dispute says who decided the amount.
    update public.incentive_lines l
    set status = 'approved',
        decided_by = case when v_line.decided_at is null then v_caller.staff_id else v_line.decided_by end,
        decided_at = coalesce(v_line.decided_at, now()),
        override_amount = v_new,
        by_hand_staff_ids = case when v_new > v_line.amount and not v_caller.staff_id = any (v_line.by_hand_staff_ids)
                                 then v_line.by_hand_staff_ids || v_caller.staff_id else v_line.by_hand_staff_ids end
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
  end if;
  if v_decision <> 'keep' then
    perform app.incentive_not_below_zero(v_line);
  end if;
  perform app.earnings_tell(v_line.tenant_id, v_line.staff_id, 'earnings.dispute_decided',
                            jsonb_build_object('job_number', (select j.job_number from public.jobs j
                                                              where j.tenant_id = v_line.tenant_id and j.id = v_line.job_id)),
                            'incentive_disputes', v_dispute.id);
  return jsonb_build_object('dispute_id', v_dispute.id);
end;
$$;

-- ------------------------------------------------------------------ 7. correcting a paid line
create function app.earnings_correct_line(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller record;
  v_line   public.incentive_lines;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_amount numeric := app.earnings_signed(p_args ->> 'amount');
  v_rule   public.incentive_rules;
  v_job    public.jobs;
  v_calc   jsonb;
  v_given  numeric := 0;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  v_line := app.earnings_lock_line(v_caller.tenant_id, (p_args ->> 'line_id')::uuid);
  if v_line.staff_id = v_caller.staff_id then
    perform app.jobs_fail('own_line', 'Somebody else must correct your own incentive.', '42501');
  end if;
  if not app.earnings_may_approve(v_line) then
    perform app.jobs_fail('not_allowed', 'You cannot correct this line.', '42501');
  end if;
  if v_line.status <> 'settled' or v_line.origin = 'carried' then
    perform app.jobs_fail('line_not_paid', 'Only a paid line is corrected.');
  end if;
  if v_amount < 0 and app.incentive_net(v_line) + v_amount < 0 then
    perform app.jobs_fail('more_than_paid', 'Not more can be taken back than was paid for this order.');
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_line.tenant_id and j.id = v_line.job_id;
  select * into v_rule from public.incentive_rules r where r.tenant_id = v_line.tenant_id and r.id = v_line.rule_id;
  if v_job.completed_at is not null and v_job.cancelled_at is null then
    v_calc := app.incentive_job_calc(app.incentive_rule_json(v_rule), v_job.id);
    if (v_calc ->> 'applies')::boolean then
      select coalesce(sum((x ->> 'amount')::numeric), 0) into v_given from jsonb_array_elements(v_calc -> 'lines') x
      where (x ->> 'staff_id')::uuid = v_line.staff_id;
    end if;
  end if;
  insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status,
                                      earned_on, calc, decided_by, decided_at, origin, corrects_line_id, correct_reason,
                                      by_hand_staff_ids, created_by)
  values (v_line.tenant_id, v_line.branch_id, v_line.workspace_id, v_line.job_id, v_line.rule_id, v_line.staff_id, 'correction',
          v_amount, 'approved', app.tenant_today(v_line.tenant_id), jsonb_build_object('calculated', v_given),
          v_caller.staff_id, now(), 'by_hand', v_line.id, v_reason,
          case when v_amount > 0 then array[v_caller.staff_id] else '{}'::uuid[] end, v_caller.staff_id)
  returning id into v_id;
  perform app.earnings_tell(v_line.tenant_id, v_line.staff_id, 'earnings.line_corrected',
                            jsonb_build_object('job_number', v_job.job_number), 'incentive_lines', v_id);
  return jsonb_build_object('line_id', v_id);
end;
$$;

-- ------------------------------------------------------------------ 8. ordinary approving, and paying
create or replace function app.earnings_decide_lines(p_args jsonb, p_approve boolean) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller record;
  v_line   public.incentive_lines;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_n      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not p_approve and (v_reason is null or char_length(v_reason) > 300) then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  for v_line in select * from app.earnings_load_lines(v_caller.tenant_id, p_args) loop
    if not app.earnings_may_approve(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot decide this line.', '42501');
    end if;
    if v_line.status <> 'pending_approval' then
      perform app.jobs_fail('line_status_changed', 'This line is no longer waiting for approval.');
    end if;
    if exists (select 1 from public.incentive_disputes d
               where d.tenant_id = v_line.tenant_id and d.line_id = v_line.id and d.status = 'open') then
      perform app.jobs_fail('line_disputed', 'This line is disputed. Decide the dispute first.');
    end if;
    update public.incentive_lines l
    set status = case when p_approve then 'approved' else 'rejected' end,
        decided_by = v_caller.staff_id, decided_at = now(),
        reject_reason = case when p_approve then null else v_reason end,
        -- Letting go of an amount to take back raises what the person gets.
        by_hand_staff_ids = case when not p_approve and l.amount < 0 and not v_caller.staff_id = any (l.by_hand_staff_ids)
                                 then l.by_hand_staff_ids || v_caller.staff_id else l.by_hand_staff_ids end
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    if not p_approve then
      perform app.incentive_not_below_zero(v_line);
    end if;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('count', v_n);
end;
$$;

-- What a payment of the chosen lines comes to, line by line. The screen shows it before paying and the
-- payment itself follows it, so the two can never differ. "What":
--   pay        a chosen plus, paid in full
--   take       a minus that waits, taken off in full
--   split      a minus of which only a part fits; the rest waits for the next payment
--   waits      a minus with no room left in this payment
--   disputed   left out: its dispute is open
--   by_you     left out: the payer raised an amount of this person by hand, so somebody else pays them
--   not_approved  a minus nobody approved yet: it is taken off a later payment
create function app.earnings_settle_rows(p_tenant_id uuid, p_line_ids uuid[])
returns table (staff_id uuid, line_id uuid, to_pay numeric, used numeric, what text)
language plpgsql stable set search_path = '' as $$
#variable_conflict use_column
declare
  v_me    uuid := app.current_staff_id();
  v_owner boolean := coalesce(app.is_owner(), false);
  v_staff uuid;
  v_left  numeric;
  v_block boolean;
  v_row   record;
begin
  for v_staff in
    select distinct l.staff_id from public.incentive_lines l
    where l.tenant_id = p_tenant_id and l.id = any (p_line_ids) order by 1
  loop
    v_left := 0;
    v_block := false;
    if not v_owner then
      -- An amount raised by hand inside the minus lines holds up the whole payment of the person.
      v_block := exists (
        select 1 from public.incentive_lines l
        where l.tenant_id = p_tenant_id and l.staff_id = v_staff and l.status = 'approved' and l.amount < 0
          and v_me = any (l.by_hand_staff_ids) and app.earnings_may_settle(l))
        -- So does an amount to take back that the payer rejected, until others have paid the person as
        -- much as it would have taken off.
        or exists (
        select 1 from public.incentive_lines l
        where l.tenant_id = p_tenant_id and l.staff_id = v_staff and l.status = 'rejected' and l.amount < 0
          and l.decided_by = v_me and v_me = any (l.by_hand_staff_ids)
          and (select coalesce(sum(-app.incentive_to_pay(m)), 0) from public.incentive_lines m
               where m.tenant_id = p_tenant_id and m.staff_id = v_staff and m.status = 'rejected' and m.amount < 0
                 and m.decided_by = v_me and v_me = any (m.by_hand_staff_ids) and m.decided_at >= l.decided_at)
              > (select coalesce(sum(app.incentive_to_pay(q)), 0) from public.incentive_lines q
                 where q.tenant_id = p_tenant_id and q.staff_id = v_staff and q.status = 'settled'
                   and q.settled_at > l.decided_at and q.settled_by is distinct from v_me));
    end if;
    for v_row in
      select l.id, l.status, app.incentive_to_pay(l) as pay,
             (not v_owner and v_me = any (l.by_hand_staff_ids)) as mine,
             exists (select 1 from public.incentive_disputes d
                     where d.tenant_id = l.tenant_id and d.line_id = l.id and d.status = 'open') as is_disputed
      from public.incentive_lines l
      where l.tenant_id = p_tenant_id and l.staff_id = v_staff
        and l.status in ('approved', 'pending_approval')
        and (l.id = any (p_line_ids) or (l.amount < 0 and app.earnings_may_settle(l)))
      -- Every plus first, then the minus lines, the oldest first.
      order by (l.amount < 0), l.earned_on, l.created_at, l.id
    loop
      staff_id := v_staff; line_id := v_row.id; to_pay := v_row.pay; used := 0;
      if v_row.is_disputed then
        what := 'disputed';
      elsif v_row.status = 'pending_approval' then
        what := 'not_approved';
      elsif v_block or v_row.mine then
        what := 'by_you';
      elsif v_row.pay > 0 then
        what := 'pay'; used := v_row.pay; v_left := v_left + v_row.pay;
      elsif v_left <= 0 then
        what := 'waits';
      elsif -v_row.pay <= v_left then
        what := 'take'; used := v_row.pay; v_left := v_left + v_row.pay;
      else
        what := 'split'; used := -v_left; v_left := 0;
      end if;
      return next;
    end loop;
  end loop;
end;
$$;

-- The rows above for the screen, per person, with names. Only lines the reader may mark paid.
create function public.earnings_settle_preview(p_line_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or app.current_staff_id() is null or p_line_ids is null
     or cardinality(p_line_ids) not between 1 and 500 then
    return null;
  end if;
  if exists (select 1 from unnest(p_line_ids) x(id)
             left join public.incentive_lines l on l.tenant_id = v_tenant and l.id = x.id
             where l.id is null or not app.earnings_may_settle(l)) then
    return null;
  end if;
  return (
    with rows as (
      select r.*, l.line_kind, l.earned_on, l.created_at, l.correct_reason, l.calc ->> 'reason' as reason,
             j.job_number
      from app.earnings_settle_rows(v_tenant, p_line_ids) r
      join public.incentive_lines l on l.tenant_id = v_tenant and l.id = r.line_id
      join public.jobs j on j.tenant_id = v_tenant and j.id = l.job_id
    )
    select jsonb_build_object(
      'total', coalesce(sum(p.pays), 0),
      'people', coalesce(jsonb_agg(jsonb_build_object(
        'staff_id', p.staff_id, 'name', p.full_name, 'added', p.added, 'taken_off', p.taken_off, 'pays', p.pays,
        'waits', p.waits, 'lines', p.lines) order by p.full_name, p.staff_id), '[]'))
    from (
      select s.full_name, r.staff_id,
             coalesce(sum(r.used) filter (where r.used > 0), 0) as added,
             coalesce(sum(r.used) filter (where r.used < 0), 0) as taken_off,
             coalesce(sum(r.used), 0) as pays,
             -- The minus that stays for the next payment.
             coalesce(sum(r.to_pay - r.used) filter (where r.what in ('split', 'waits')), 0) as waits,
             jsonb_agg(jsonb_build_object('line_id', r.line_id, 'job_number', r.job_number, 'amount', r.to_pay,
                                          'used', r.used, 'what', r.what, 'earned_on', r.earned_on,
                                          'reason', coalesce(r.correct_reason, case when r.to_pay < 0 then r.reason end))
                       order by (r.to_pay < 0), r.earned_on, r.created_at, r.line_id) as lines
      from rows r join public.staff_profiles s on s.tenant_id = v_tenant and s.id = r.staff_id
      group by s.full_name, r.staff_id
    ) p);
end;
$$;
comment on function public.earnings_settle_preview(uuid[]) is
  'What marking these incentive lines settled comes to, per person: added, taken off, paid, left out and why.';

create or replace function app.earnings_settle_lines(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller  record;
  v_line    public.incentive_lines;
  v_row     record;
  v_note    text := nullif(btrim(coalesce(p_args ->> 'note', '')), '');
  v_ids     uuid[] := app.earnings_uuid_list(p_args -> 'line_ids');
  v_all     uuid[];
  v_total   numeric := 0;
  v_n       integer := 0;
  v_out     integer := 0;
  v_out_why text;
  v_root    uuid;
begin
  select * into v_caller from app.jobs_caller();
  if char_length(v_note) > 200 then
    perform app.jobs_fail('note_invalid', 'Keep the note to 200 characters.');
  end if;
  if cardinality(v_ids) not between 1 and 500 then
    perform app.jobs_fail('lines_required', 'Choose 1 to 500 lines.');
  end if;
  if (select count(*) from public.incentive_lines l where l.tenant_id = v_caller.tenant_id and l.id = any (v_ids))
     <> cardinality(v_ids) then
    perform app.jobs_fail('not_found', 'Line not found.', 'P0002');
  end if;
  -- The chosen lines and every minus that can be taken off: orders first in id order, then the lines.
  select array_agg(l.id) into v_all from public.incentive_lines l
  where l.tenant_id = v_caller.tenant_id
    and (l.id = any (v_ids)
         or (l.status in ('approved', 'pending_approval') and l.amount < 0
             and l.staff_id in (select c.staff_id from public.incentive_lines c
                                where c.tenant_id = v_caller.tenant_id and c.id = any (v_ids))));
  perform 1 from public.jobs j
  where j.tenant_id = v_caller.tenant_id
    and j.id in (select l.job_id from public.incentive_lines l where l.tenant_id = v_caller.tenant_id and l.id = any (v_all))
  order by j.id for no key update;
  perform 1 from public.incentive_lines l
  where l.tenant_id = v_caller.tenant_id and l.id = any (v_all) order by l.id for update;

  for v_line in select * from public.incentive_lines l
                where l.tenant_id = v_caller.tenant_id and l.id = any (v_ids) order by l.id loop
    if not app.earnings_may_settle(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot mark this line settled.', '42501');
    end if;
    -- A disputed line may be among them, also one still waiting for approval: it is left out and named.
    if v_line.status <> 'approved'
       and not (v_line.status = 'pending_approval'
                and exists (select 1 from public.incentive_disputes d
                            where d.tenant_id = v_line.tenant_id and d.line_id = v_line.id and d.status = 'open')) then
      perform app.jobs_fail('line_status_changed', 'Only approved lines can be marked settled.');
    end if;
  end loop;

  for v_row in select * from app.earnings_settle_rows(v_caller.tenant_id, v_ids) loop
    -- A minus that appeared while this payment waited for its turn: show the new figure first.
    if not v_row.line_id = any (v_all) then
      perform app.jobs_fail('payment_changed', 'What is to be paid has changed. Look at it again.');
    end if;
    if v_row.used = 0 then
      v_out := v_out + 1;
      v_out_why := case when v_row.what in ('disputed', 'by_you') then v_row.what else coalesce(v_out_why, 'waits') end;
      continue;
    end if;
    v_total := v_total + v_row.used;
    v_n := v_n + 1;
    update public.incentive_lines l
    set status = 'settled', settled_by = v_caller.staff_id, settled_at = now(), settle_note = v_note
    where l.tenant_id = v_caller.tenant_id and l.id = v_row.line_id
    returning * into v_line;
    if v_row.what = 'split' then
      -- The minus is closed, and what did not fit is written once as given back now and once as still
      -- to be taken: the two are equal, so nothing is won or lost (DL-6206).
      v_root := case when v_line.origin = 'carried' then v_line.corrects_line_id else v_line.id end;
      insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount,
                                          status, earned_on, calc, decided_at, settled_by, settled_at, settle_note, origin,
                                          corrects_line_id, correct_reason, by_hand_staff_ids, created_by)
      select v_line.tenant_id, v_line.branch_id, v_line.workspace_id, v_line.job_id, v_line.rule_id, v_line.staff_id,
             'correction', x.amount, x.status, v_line.earned_on, v_line.calc, now(),
             case when x.status = 'settled' then v_caller.staff_id end, case when x.status = 'settled' then now() end,
             case when x.status = 'settled' then v_note end, 'carried', v_root, v_line.correct_reason,
             v_line.by_hand_staff_ids, v_caller.staff_id
      from (values (v_row.used - v_row.to_pay, 'settled'), (v_row.to_pay - v_row.used, 'approved')) x(amount, status);
    end if;
  end loop;
  if v_n = 0 then
    if v_out_why = 'disputed' then
      perform app.jobs_fail('line_disputed', 'This line is disputed. Decide the dispute first.');
    elsif v_out_why = 'by_you' then
      perform app.jobs_fail('paid_by_other', 'You changed an amount of this person, so somebody else must mark it paid.', '42501');
    end if;
    perform app.jobs_fail('nothing_to_pay', 'There is nothing to pay: only amounts to take back.');
  end if;
  -- The figure the person saw is the figure that is paid.
  if p_args ->> 'total' is not null and (p_args ->> 'total')::numeric <> v_total then
    perform app.jobs_fail('payment_changed', 'What is to be paid has changed. Look at it again.');
  end if;
  return jsonb_build_object('count', v_n, 'total', v_total, 'left_out_count', v_out);
end;
$$;

-- ------------------------------------------------------------------ 9. what the screens read
-- "amount" is always the amount to pay; the first amount is added when a dispute changed it.
create or replace function app.earnings_line_json(p_line public.incentive_lines, p_job_number text, p_staff_name text,
                                                  p_rule_name text, p_branch_name text) returns jsonb
language plpgsql stable set search_path = '' as $$
begin
  return jsonb_build_object(
    'id', p_line.id, 'job_id', p_line.job_id, 'job_number', p_job_number, 'staff_id', p_line.staff_id,
    'staff_name', p_staff_name, 'rule_id', p_line.rule_id, 'rule_name', p_rule_name, 'branch_name', p_branch_name,
    'line_kind', p_line.line_kind, 'amount', app.incentive_to_pay(p_line), 'status', p_line.status, 'earned_on', p_line.earned_on,
    'first_amount', case when p_line.override_amount is not null then p_line.amount end,
    'origin', p_line.origin, 'correct_reason', p_line.correct_reason,
    'made_reason', case when p_line.line_kind = 'correction' and p_line.origin <> 'by_hand' then p_line.calc ->> 'reason' end,
    'reject_reason', p_line.reject_reason, 'is_system_rejection', p_line.status = 'rejected' and p_line.decided_by is null,
    'decided_at', p_line.decided_at, 'settled_at', p_line.settled_at, 'settle_note', p_line.settle_note,
    'share_percent', p_line.calc -> 'share_percent', 'sales', p_line.calc -> 'sales', 'basis', p_line.calc -> 'basis',
    'is_lead', p_line.calc -> 'is_lead', 'tier', p_line.calc -> 'tier', 'note', p_line.calc -> 'note',
    'created_at', p_line.created_at,
    'dispute', (select jsonb_build_object('id', d.id, 'status', d.status, 'reason', d.reason, 'old_amount', d.old_amount,
                                          'new_amount', d.new_amount, 'decision_note', d.decision_note,
                                          'decided_by', sp.full_name, 'decided_at', d.decided_at, 'created_at', d.created_at)
                from public.incentive_disputes d
                left join public.staff_profiles sp on sp.tenant_id = d.tenant_id and sp.id = d.decided_by
                where d.tenant_id = p_line.tenant_id and d.line_id = p_line.id));
end;
$$;

create or replace function public.earnings_lines(p_status text default null, p_staff_id uuid default null,
                                                 p_month text default null, p_branch_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_branches uuid[];
  v_approvees uuid[];
  v_off      uuid[];
  v_owner    boolean;
  v_approve  boolean;
  v_settle   boolean;
  v_m        record;
begin
  if v_tenant is null or v_me is null then
    return null;
  end if;
  v_owner := coalesce(app.is_owner(), false);
  v_approve := v_owner or coalesce(app.has_permission('earnings.approve'), false);
  v_settle := v_owner or coalesce(app.has_permission('earnings.mark_settled'), false);
  v_branches := app.earnings_branch_ids();
  v_approvees := app.earnings_approvee_ids();
  v_off := coalesce(app.area_off_branch_ids('earnings'), '{}');
  if not (v_approve or v_settle) then
    return null;
  end if;
  select * into v_m from app.earnings_month(p_month);

  return (
    with visible as (
      select l as line, l.id, l.status, l.staff_id, l.branch_id, l.earned_on, l.created_at, l.origin, l.by_hand_staff_ids,
             app.incentive_to_pay(l) as to_pay, d.id is not null as is_disputed
      from public.incentive_lines l
      left join public.incentive_disputes d on d.tenant_id = l.tenant_id and d.line_id = l.id and d.status = 'open'
      where l.tenant_id = v_tenant
        and (l.branch_id = any (v_branches) or (l.staff_id = any (v_approvees) and not l.branch_id = any (v_off)))
        and (p_status is null or l.status = p_status or (p_status = 'disputed' and d.id is not null))
        and (p_staff_id is null or l.staff_id = p_staff_id)
        and (p_branch_id is null or l.branch_id = p_branch_id)
        and (v_m.first_day is null or l.earned_on between v_m.first_day and v_m.last_day)
    ),
    page as (
      select v.* from visible v order by v.earned_on desc, v.created_at desc, v.id limit 500
    )
    select jsonb_build_object(
      'lines', coalesce((
        select jsonb_agg(app.earnings_line_json(p.line, j.job_number, s.full_name, r.rule_name, b.name)
                         || jsonb_build_object(
                              'can_decide', p.status = 'pending_approval' and not p.is_disputed
                                            and v_approve and (v_owner or p.staff_id <> v_me),
                              'can_decide_dispute', p.is_disputed and v_approve and p.staff_id <> v_me
                                                    and (v_owner or not app.earnings_is_owner(v_tenant, p.staff_id)),
                              -- Nobody but the person themselves could decide: another Owner is needed.
                              'nobody_can_decide', case when p.is_disputed then not exists (
                                select 1 from app.earnings_approvers_of(v_tenant, p.branch_id, p.staff_id)) else false end,
                              'can_settle', p.status = 'approved' and not p.is_disputed
                                            and (v_owner or (v_settle and p.staff_id <> v_me and p.branch_id = any (v_branches)
                                                             and not v_me = any (p.by_hand_staff_ids))),
                              'held_by_dispute', p.is_disputed and (v_owner or (v_settle and p.staff_id <> v_me and p.branch_id = any (v_branches))),
                              'settle_by_other', p.status = 'approved' and v_settle and not v_owner and v_me = any (p.by_hand_staff_ids),
                              'can_correct', p.status = 'settled' and p.origin <> 'carried' and v_approve and p.staff_id <> v_me)
                         order by p.earned_on desc, p.created_at desc, p.id)
        from page p
        join public.jobs j on j.tenant_id = v_tenant and j.id = (p.line).job_id
        join public.staff_profiles s on s.tenant_id = v_tenant and s.id = p.staff_id
        join public.incentive_rules r on r.tenant_id = v_tenant and r.id = (p.line).rule_id
        join public.branches b on b.tenant_id = v_tenant and b.id = p.branch_id), '[]'),
      'totals', (select jsonb_build_object(
                   'pending_approval', coalesce(sum(to_pay) filter (where status = 'pending_approval'), 0),
                   'approved', coalesce(sum(to_pay) filter (where status = 'approved'), 0),
                   'settled', coalesce(sum(to_pay) filter (where status = 'settled'), 0),
                   'rejected', coalesce(sum(to_pay) filter (where status = 'rejected'), 0),
                   'disputed_count', count(*) filter (where is_disputed),
                   'count', count(*))
                 from visible),
      'people', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name) order by s.full_name)
                          from public.staff_profiles s
                          where s.tenant_id = v_tenant
                            and s.id in (select l.staff_id from public.incentive_lines l
                                         where l.tenant_id = v_tenant
                                           and (l.branch_id = any (v_branches)
                                                or (l.staff_id = any (v_approvees) and not l.branch_id = any (v_off))))), '[]'),
      'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                            from public.branches b where b.tenant_id = v_tenant and b.id = any (v_branches)), '[]'),
      'can_approve', v_approve, 'can_settle', v_settle, 'may_pay_raised', v_owner, 'is_truncated',
      (select count(*) from visible) > 500));
end;
$$;

create or replace function public.earnings_mine(p_month text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_m      record;
  v_month  text := coalesce(nullif(p_month, ''), to_char(app.tenant_today(app.current_tenant_id()), 'YYYY-MM'));
begin
  if v_tenant is null or v_me is null or not coalesce(app.has_permission('earnings.view_own'), false) then
    return null;
  end if;
  select * into v_m from app.earnings_month(v_month);
  if v_m.first_day is null then
    perform app.jobs_fail('value_invalid', 'Choose a month.', '22023');
  end if;
  return (
    with own as (
      select l as line, l.id, l.status, l.earned_on, l.created_at, l.branch_id, app.incentive_to_pay(l) as to_pay,
             case when l.origin = 'carried' then l.corrects_line_id else l.id end as root
      from public.incentive_lines l
      where l.tenant_id = v_tenant and l.staff_id = v_me
        and (l.earned_on between v_m.first_day and v_m.last_day or l.status in ('pending_approval', 'approved'))
    ),
    -- What was disputed before; a carried rest counts as the line it comes from.
    was as (
      select case when l.origin = 'carried' then l.corrects_line_id else l.id end as root
      from public.incentive_disputes d
      join public.incentive_lines l on l.tenant_id = d.tenant_id and l.id = d.line_id
      where d.tenant_id = v_tenant and d.staff_id = v_me
    ),
    mine as (select o.* from own o where o.earned_on between v_m.first_day and v_m.last_day),
    shown as (
      select o.*, app.earnings_line_json(o.line, j.job_number, null, r.rule_name, b.name) as j
      from own o
      join public.jobs j on j.tenant_id = v_tenant and j.id = (o.line).job_id
      join public.incentive_rules r on r.tenant_id = v_tenant and r.id = (o.line).rule_id
      join public.branches b on b.tenant_id = v_tenant and b.id = o.branch_id
      where o.earned_on between v_m.first_day and v_m.last_day or o.to_pay < 0
    )
    select jsonb_build_object(
      'month', v_month,
      'lines', coalesce((select jsonb_agg(s.j || jsonb_build_object(
                                            'can_dispute', s.status in ('pending_approval', 'approved')
                                                           and s.root not in (select w.root from was w),
                                            'nobody_can_decide', case when s.j -> 'dispute' ->> 'status' = 'open' then not exists (
                                              select 1 from app.earnings_approvers_of(v_tenant, s.branch_id, v_me)) else false end)
                                          order by s.earned_on desc, s.created_at desc, s.id)
                         from shown s where s.earned_on between v_m.first_day and v_m.last_day), '[]'),
      -- What will be taken off the next payment, of every month, with its reason.
      'to_take_back', coalesce((select jsonb_agg(s.j || jsonb_build_object(
                                                   'can_dispute', s.root not in (select w.root from was w))
                                                 order by s.earned_on, s.created_at, s.id)
                                from shown s where s.to_pay < 0 and s.status in ('pending_approval', 'approved')), '[]'),
      'totals', (select jsonb_build_object(
                   'pending_approval', coalesce(sum(to_pay) filter (where status = 'pending_approval'), 0),
                   'approved', coalesce(sum(to_pay) filter (where status = 'approved'), 0),
                   'settled', coalesce(sum(to_pay) filter (where status = 'settled'), 0),
                   'rejected', coalesce(sum(to_pay) filter (where status = 'rejected'), 0))
                 from mine),
      -- Approved but not yet paid, over every month: what the company still owes the person.
      'unpaid_total', (select coalesce(sum(o.to_pay), 0) from own o where o.status = 'approved')));
end;
$$;

-- ------------------------------------------------------------------ 10. the door
create or replace function public.earnings_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_rule' then v_out := app.earnings_save_rule(v);
    when 'set_rule_active' then v_out := app.earnings_set_rule_active(v);
    when 'approve_lines' then v_out := app.earnings_decide_lines(v, true);
    when 'reject_lines' then v_out := app.earnings_decide_lines(v, false);
    when 'settle_lines' then v_out := app.earnings_settle_lines(v);
    when 'set_job_shares' then v_out := app.earnings_set_job_shares(v);
    when 'dispute_line' then v_out := app.earnings_dispute_line(v);
    when 'decide_dispute' then v_out := app.earnings_decide_dispute(v);
    when 'correct_line' then v_out := app.earnings_correct_line(v);
    when 'correct_team' then v_out := app.earnings_correct_team(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown earnings action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number or date from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

revoke execute on function
  app.incentive_to_pay(public.incentive_lines), app.incentive_by_hand(public.incentive_lines, numeric),
  app.incentive_eased(public.incentive_lines), app.incentive_line_is_by_hand(public.incentive_lines),
  app.incentive_not_below_zero(public.incentive_lines),
  app.incentive_line_earned(public.incentive_lines), app.earnings_is_owner(uuid, uuid), app.earnings_approvers_of(uuid, uuid, uuid),
  app.earnings_tell(uuid, uuid, text, jsonb, text, uuid), app.earnings_lock_line(uuid, uuid),
  app.incentive_line_was_disputed(public.incentive_lines), app.earnings_dispute_line(jsonb), app.earnings_signed(text),
  app.incentive_net(public.incentive_lines), app.earnings_decide_dispute(jsonb), app.earnings_correct_line(jsonb),
  app.earnings_settle_rows(uuid, uuid[])
from public, anon, authenticated;
grant execute on function app.incentive_to_pay(public.incentive_lines), app.incentive_by_hand(public.incentive_lines, numeric),
  app.incentive_eased(public.incentive_lines), app.incentive_line_is_by_hand(public.incentive_lines),
  app.incentive_not_below_zero(public.incentive_lines),
  app.incentive_line_earned(public.incentive_lines), app.earnings_is_owner(uuid, uuid), app.earnings_approvers_of(uuid, uuid, uuid),
  app.earnings_tell(uuid, uuid, text, jsonb, text, uuid), app.earnings_lock_line(uuid, uuid),
  app.incentive_line_was_disputed(public.incentive_lines), app.earnings_dispute_line(jsonb), app.earnings_signed(text),
  app.incentive_net(public.incentive_lines), app.earnings_decide_dispute(jsonb), app.earnings_correct_line(jsonb),
  app.earnings_settle_rows(uuid, uuid[])
to service_role;
revoke execute on function public.earnings_settle_preview(uuid[]) from public, anon;
grant execute on function public.earnings_settle_preview(uuid[]) to authenticated, service_role;
