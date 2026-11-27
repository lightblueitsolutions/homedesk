-- Phase 3 step 6: referrals and promoter pay, migration 1/2 (rules). Tier C (schema, money,
-- permissions). Cards TC-P3M6-01 to TC-P3M6-06 (docs/tier-c/p3-m6-referrals.md); decisions DL-1400
-- to DL-1412.
--
-- What this adds:
--   * referrals: the job a reward was paid on, and the reason when a manager cancels one (DL-1401,
--     DL-1408). Step 1 made the table; these two columns belong to this step.
--   * promoter_pay_lines: what the company owes a promoter for one new customer (DL-1400). Same life
--     as an incentive line: Pending approval -> Approved or Rejected; Approved -> Settled. Never
--     deleted; amount, promoter, job and referral never change; a settled or rejected line never
--     changes again. HomeDesk records promoter pay; it never pays anyone.
--   * The reward, made once, when the new customer's first job is Completed: points to the
--     referring customer, the optional points for the new customer, and the promoter pay line.
--   * "No double pay" (section 7): when the promoter is a staff member who is also that job's
--     first-entry person, the first-entry incentive is not made for that job (DL-1404).

-- ===========================================================================
-- 1. Columns this step owns on referrals
-- ===========================================================================

alter table public.referrals
  add column rewarded_job_id uuid,
  add column cancel_reason   text check (char_length(btrim(cancel_reason)) between 1 and 300),
  add column cancelled_at    timestamptz,
  add column cancelled_by    uuid,
  add foreign key (tenant_id, rewarded_job_id) references public.jobs (tenant_id, id) on delete restrict,
  add foreign key (tenant_id, cancelled_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  add constraint referrals_rewarded_job_ck check ((status = 'rewarded') = (rewarded_job_id is not null)),
  add constraint referrals_cancelled_ck check ((status = 'cancelled') = (cancelled_at is not null and cancel_reason is not null));

create index referrals_rewarded_job_idx on public.referrals (tenant_id, rewarded_job_id);
create index referrals_cancelled_by_idx on public.referrals (tenant_id, cancelled_by);
create index referrals_waiting_idx on public.referrals (tenant_id, new_customer_id) where status = 'waiting';

-- A referral moves once: waiting -> rewarded, or waiting -> cancelled. Its outcome never changes.
create or replace function app.tg_referrals_status() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status <> 'waiting'
     and (new.status, new.rewarded_at, new.rewarded_job_id, new.cancel_reason, new.cancelled_at, new.cancelled_by)
         is distinct from (old.status, old.rewarded_at, old.rewarded_job_id, old.cancel_reason, old.cancelled_at, old.cancelled_by) then
    raise exception 'A % referral never changes.', old.status using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger referrals_status before update on public.referrals
  for each row execute function app.tg_referrals_status();

-- ===========================================================================
-- 2. promoter_pay_lines
-- ===========================================================================

create table public.promoter_pay_lines (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  referral_id     uuid not null,
  job_id          uuid not null,
  promoter_id     uuid not null,
  -- The promoter's staff profile when the promoter is a staff member (copied, never changes).
  staff_id        uuid,
  amount          numeric(14, 2) not null check (amount > 0),
  status          text not null check (status in ('pending_approval', 'approved', 'rejected', 'settled')),
  -- The day the new customer's first job was completed (company time zone).
  earned_on       date not null,
  decided_by      uuid,
  decided_at      timestamptz,
  reject_reason   text check (char_length(btrim(reject_reason)) between 1 and 300),
  settled_by      uuid,
  settled_at      timestamptz,
  settle_note     text check (char_length(btrim(settle_note)) between 1 and 200),
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  -- One promoter pay line per referral, ever (DL-1406).
  unique (tenant_id, referral_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, referral_id) references public.referrals (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, promoter_id) references public.promoters (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, decided_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, settled_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (status <> 'rejected' or reject_reason is not null),
  check (status <> 'pending_approval' or (decided_at is null and reject_reason is null)),
  check ((status = 'settled') = (settled_at is not null and settled_by is not null)),
  check (decided_by is null or decided_at is not null)
);

create index promoter_pay_lines_branch_idx on public.promoter_pay_lines (tenant_id, branch_id, earned_on desc);
create index promoter_pay_lines_status_idx on public.promoter_pay_lines (tenant_id, status, earned_on desc);
create index promoter_pay_lines_job_idx on public.promoter_pay_lines (tenant_id, job_id);
create index promoter_pay_lines_promoter_idx on public.promoter_pay_lines (tenant_id, promoter_id, earned_on desc);
create index promoter_pay_lines_staff_idx on public.promoter_pay_lines (tenant_id, staff_id, earned_on desc);
create index promoter_pay_lines_decided_by_idx on public.promoter_pay_lines (tenant_id, decided_by);
create index promoter_pay_lines_settled_by_idx on public.promoter_pay_lines (tenant_id, settled_by);
create index promoter_pay_lines_created_by_idx on public.promoter_pay_lines (tenant_id, created_by);

comment on table public.promoter_pay_lines is
  'Promoter pay owed for one new customer (Phase 3 section 7). Never deleted; amount fixed; status moves forward only.';

-- Lines: never deleted, for anyone; only the status and its who/when/why move, and only forward.
create or replace function app.tg_promoter_pay_lines_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Promoter pay lines can never be deleted.' using errcode = '42501';
  end if;
  if (new.tenant_id, new.branch_id, new.referral_id, new.job_id, new.promoter_id, new.staff_id, new.amount, new.earned_on,
      new.created_at, new.created_by)
     is distinct from
     (old.tenant_id, old.branch_id, old.referral_id, old.job_id, old.promoter_id, old.staff_id, old.amount, old.earned_on,
      old.created_at, old.created_by) then
    raise exception 'A promoter pay line''s amount, promoter, job and referral never change.' using errcode = '42501';
  end if;
  if old.status in ('settled', 'rejected') then
    raise exception 'A % promoter pay line never changes.', old.status using errcode = '42501';
  end if;
  if not ((old.status = 'pending_approval' and new.status in ('approved', 'rejected'))
          or (old.status = 'approved' and new.status in ('settled', 'rejected'))) then
    raise exception 'A promoter pay line cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  if old.decided_at is not null and (new.decided_at, new.decided_by) is distinct from (old.decided_at, old.decided_by)
     and new.status <> 'rejected' then
    raise exception 'The approval of a promoter pay line never changes.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger promoter_pay_lines_guard before update or delete on public.promoter_pay_lines
  for each row execute function app.tg_promoter_pay_lines_guard();
create trigger promoter_pay_lines_refuse_truncate before truncate on public.promoter_pay_lines
  for each statement execute function app.tg_refuse_change();
create trigger promoter_pay_lines_row_defaults before insert or update on public.promoter_pay_lines
  for each row execute function app.tg_row_defaults();
create trigger promoter_pay_lines_activity after insert or update on public.promoter_pay_lines
  for each row execute function app.tg_activity_log('loyalty.promoter_pay_line', 'reject_reason,settle_note');

-- Reading: the promoter themself when they are staff ("View own incentives"); people who approve or
-- settle incentives, for the branches they see; the loyalty settings managers (the Owner by
-- default). Nobody has a direct write right: lines are made by the reward and moved by the door.
alter table public.promoter_pay_lines enable row level security;
revoke all on public.promoter_pay_lines from public, anon, authenticated, service_role;
grant select on public.promoter_pay_lines to authenticated, service_role;

create policy promoter_pay_lines_select on public.promoter_pay_lines for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((staff_id = (select app.current_staff_id()) and (select app.earnings_can_view_own()))
               or branch_id = any ((select app.earnings_branch_ids())::uuid[])
               or (select app.has_permission('loyalty.manage_settings'))))
         or (select app.is_super_admin()));

-- ===========================================================================
-- 3. The reward: once, when the new customer's first job is Completed (DL-1401)
-- ===========================================================================

-- A points batch of kind 'referral' for one customer, expiring like earned points. Taken under the
-- same per-customer lock the points step uses, so a batch never lands in the middle of a spend.
-- Idempotent by its request key. Nothing when loyalty is off (DL-1403).
create or replace function app.referral_points_batch(p_tenant_id uuid, p_branch_id uuid, p_customer_id uuid,
                                                     p_points numeric, p_job_id uuid, p_key uuid) returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set    public.loyalty_settings;
  v_active uuid;
  v_date   date;
  v_n      integer;
begin
  select * into v_set from public.loyalty_settings s where s.tenant_id = p_tenant_id;
  if not coalesce(v_set.is_loyalty_on, false) or coalesce(p_points, 0) <= 0 then
    return false;
  end if;
  v_active := coalesce(app.pay_later_active_customer(p_tenant_id, p_customer_id), p_customer_id);
  perform pg_advisory_xact_lock(hashtextextended('points:' || p_tenant_id::text || ':' || v_active::text, 0));
  v_date := app.money_open_date(p_tenant_id, p_branch_id);
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id,
                                    business_date, request_key, created_by)
  values (p_tenant_id, p_branch_id, v_active, 'referral', round(p_points, 2),
          case when v_set.expiry_months is not null then (v_date + make_interval(months => v_set.expiry_months))::date end,
          p_job_id, v_date, p_key,
          (select sp.id from public.staff_profiles sp where sp.tenant_id = p_tenant_id and sp.id = app.current_staff_id()))
  on conflict (tenant_id, request_key) do nothing;
  get diagnostics v_n = row_count;
  return v_n > 0;
end;
$$;

-- Has this family a Completed job with a sale (an invoice amount above zero, not cancelled), other
-- than p_except_job? Such a customer is an existing customer: they can refer others, and they can no
-- longer be referred or rewarded as a new customer (DL-1413, DL-1415). A job marked "No invoice"
-- (amount 0) does not count.
create or replace function app.referral_has_sale_job(p_tenant_id uuid, p_family uuid[], p_except_job uuid default null)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.jobs j
                 where j.tenant_id = p_tenant_id and j.customer_id = any (p_family)
                   and j.completed_at is not null and j.cancelled_at is null
                   and j.id is distinct from p_except_job
                   and app.money_job_invoice_amount(j.tenant_id, j.id) > 0)
$$;

-- Pays the waiting referral of this job's customer, if there is one. The referral row is locked
-- first, so two jobs of the same new customer completed at the same moment pay once (race test).
create or replace function app.referral_reward_for_job(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_ref      public.referrals;
  v_set      public.loyalty_settings;
  v_promoter public.promoters;
  v_tz       text;
  v_day      date;
  v_status   text;
  v_family   uuid[];
begin
  v_family := app.customer_family_ids(p_job.tenant_id,
                coalesce(app.pay_later_active_customer(p_job.tenant_id, p_job.customer_id), p_job.customer_id));
  select * into v_ref from public.referrals r
  where r.tenant_id = p_job.tenant_id and r.new_customer_id = any (v_family) and r.status = 'waiting'
  order by r.created_at
  limit 1
  for update;
  if v_ref.id is null or v_ref.status <> 'waiting' then
    return;
  end if;
  -- Only a real sale pays (DL-1413): a job marked "No invoice", or one whose number is still pending,
  -- leaves the referral waiting for the customer's next job.
  if p_job.is_number_pending or app.money_job_invoice_amount(p_job.tenant_id, p_job.id) <= 0 then
    return;
  end if;
  -- The customer already had a sale (a job completed while the referral was being recorded, or a
  -- record merged into an older customer): not a new customer, so nothing is paid (DL-1415).
  if app.referral_has_sale_job(p_job.tenant_id, v_family, p_job.id) then
    update public.referrals r
    set status = 'cancelled', cancelled_at = now(), cancelled_by = null,
        cancel_reason = 'Not a new customer: an earlier job was already completed.'
    where r.tenant_id = v_ref.tenant_id and r.id = v_ref.id;
    return;
  end if;
  select * into v_set from public.loyalty_settings s where s.tenant_id = p_job.tenant_id;

  -- Points to the referring customer.
  if v_ref.referrer_customer_id is not null then
    perform app.referral_points_batch(p_job.tenant_id, p_job.branch_id, v_ref.referrer_customer_id,
                                      v_set.referrer_reward_points, p_job.id,
                                      md5('referral-referrer:' || v_ref.id::text)::uuid);
  end if;
  -- Points to the new customer, when the company gives them (a voucher waits for step 4, DL-1407).
  if v_set.new_customer_reward = 'points' then
    perform app.referral_points_batch(p_job.tenant_id, p_job.branch_id, v_ref.new_customer_id,
                                      v_set.new_customer_reward_points, p_job.id,
                                      md5('referral-new:' || v_ref.id::text)::uuid);
  end if;
  -- Promoter pay, fixed now (DL-1406).
  if v_ref.promoter_id is not null and coalesce(v_set.promoter_pay_amount, 0) > 0 then
    select * into v_promoter from public.promoters p where p.tenant_id = p_job.tenant_id and p.id = v_ref.promoter_id;
    select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
    v_day := (p_job.completed_at at time zone v_tz)::date;
    -- Outside promoters always wait for approval; staff follow their own "needs approval" (DL-1405).
    v_status := case when v_promoter.staff_id is null then 'pending_approval'
                     when coalesce((select sp.is_incentive_approval_needed from public.staff_profiles sp
                                    where sp.tenant_id = p_job.tenant_id and sp.id = v_promoter.staff_id), true)
                       then 'pending_approval'
                     else 'approved' end;
    insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, staff_id, amount, status,
                                           earned_on, decided_at, created_by)
    values (p_job.tenant_id, p_job.branch_id, v_ref.id, p_job.id, v_promoter.id, v_promoter.staff_id,
            v_set.promoter_pay_amount, v_status, v_day, case when v_status = 'approved' then now() end,
            (select sp.id from public.staff_profiles sp where sp.tenant_id = p_job.tenant_id and sp.id = app.current_staff_id()))
    on conflict (tenant_id, referral_id) do nothing;
  end if;

  update public.referrals r
  set status = 'rewarded', rewarded_at = now(), rewarded_job_id = p_job.id
  where r.tenant_id = v_ref.tenant_id and r.id = v_ref.id;

  -- No double pay: a staff promoter who is also this job's first-entry person keeps only the
  -- promoter pay. The incentive calculation now says "does not apply" for first-entry rules on
  -- this job; recalculating takes back the open first-entry line the completion just made (DL-1404).
  if v_promoter.staff_id is not null and v_promoter.staff_id = p_job.first_entry_by then
    perform app.incentive_recalc_job(p_job.id, 'Promoter pay made instead');
  end if;
end;
$$;

create or replace function app.tg_jobs_referral_reward() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.referral_reward_for_job(new);
  return null;
end;
$$;

create trigger jobs_referral_reward after update of completed_at on public.jobs
  for each row when (old.completed_at is null and new.completed_at is not null and new.cancelled_at is null)
  execute function app.tg_jobs_referral_reward();

-- A sale cut to zero after the reward takes the reward back (DL-1414): the referral points batches
-- are reversed in full, less what already expired (points already spent become a debt), and a
-- promoter pay line not yet settled is rejected. Runs when a correction row is added to the job the
-- referral was paid on. Idempotent: each reversal has a fixed request key.
create or replace function app.referral_take_back_for_job(p_tenant_id uuid, p_job_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_ref    public.referrals;
  v_job    public.jobs;
  v_batch  public.point_entries;
  v_left   numeric;
  v_line   public.promoter_pay_lines;
begin
  if app.money_job_invoice_amount(p_tenant_id, p_job_id) > 0 then
    return;
  end if;
  select * into v_ref from public.referrals r
  where r.tenant_id = p_tenant_id and r.rewarded_job_id = p_job_id and r.status = 'rewarded'
  for update;
  if v_ref.id is null then
    return;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = p_tenant_id and j.id = p_job_id;
  for v_batch in
    select * from public.point_entries e
    where e.tenant_id = p_tenant_id and e.entry_kind = 'referral' and e.batch_id is null
      and e.request_key in (md5('referral-referrer:' || v_ref.id::text)::uuid, md5('referral-new:' || v_ref.id::text)::uuid)
  loop
    -- The same per-customer lock a spend takes (the family's active record, as the points step does).
    perform pg_advisory_xact_lock(hashtextextended('points:' || p_tenant_id::text || ':'
      || coalesce(app.pay_later_active_customer(p_tenant_id, v_batch.customer_id), v_batch.customer_id)::text, 0));
    -- Everything granted that has not already expired or been taken back. Points the customer spent
    -- are taken back too: the batch goes below zero, a debt later points pay off (DL-1414, as DL-1032).
    v_left := v_batch.points - coalesce((select sum(m.points) from public.point_entries m
                                         where m.tenant_id = p_tenant_id and m.batch_id = v_batch.id
                                           and m.entry_kind in ('expire', 'reverse')), 0);
    if v_left > 0 then
      insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, job_id, reason,
                                        business_date, request_key, created_by)
      values (p_tenant_id, v_job.branch_id, v_batch.customer_id, 'reverse', v_left, v_batch.id, p_job_id,
              'Referral taken back: the sale was cut to zero.', app.money_open_date(p_tenant_id, v_job.branch_id),
              md5('referral-take-back:' || v_batch.id::text)::uuid,
              (select sp.id from public.staff_profiles sp where sp.tenant_id = p_tenant_id and sp.id = app.current_staff_id()))
      on conflict (tenant_id, request_key) do nothing;
    end if;
  end loop;
  update public.promoter_pay_lines l
  set status = 'rejected', reject_reason = 'The sale was cut to zero.', decided_at = now(), decided_by = null
  where l.tenant_id = p_tenant_id and l.referral_id = v_ref.id and l.status in ('pending_approval', 'approved')
  returning * into v_line;
  -- A staff promoter's first-entry incentive comes back under the usual rules (DL-1404).
  if v_line.staff_id is not null then
    perform app.incentive_recalc_job(p_job_id, 'Promoter pay rejected');
  end if;
end;
$$;

create or replace function app.tg_invoice_rows_referral_take_back() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.referral_take_back_for_job(new.tenant_id, new.job_id);
  return null;
end;
$$;

create trigger invoice_rows_referral_take_back after insert on public.invoice_rows
  for each row when (new.row_kind = 'correction')
  execute function app.tg_invoice_rows_referral_take_back();

-- ===========================================================================
-- 4. No double pay in the incentive calculation (DL-1404)
-- ===========================================================================

-- Is this staff member paid promoter pay on this job (a line that is not rejected)?
create or replace function app.referral_promoter_paid_on_job(p_tenant_id uuid, p_job_id uuid, p_staff_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_staff_id is not null and exists (
    select 1 from public.promoter_pay_lines l
    where l.tenant_id = p_tenant_id and l.job_id = p_job_id and l.staff_id = p_staff_id and l.status <> 'rejected')
$$;

-- The calculation as it stands (Phase 1, and any wrapper another step put in front of it) is
-- renamed, not copied, so nothing in it can drift; a first-entry rule is stopped in front of it for
-- a job whose first-entry person is paid promoter pay on it.
alter function app.incentive_job_calc(jsonb, uuid) rename to incentive_job_calc_before_referrals;

create or replace function app.incentive_job_calc(p_rule jsonb, p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  if p_rule ->> 'who_earns' = 'first_entry' then
    select * into v_job from public.jobs j where j.id = p_job_id;
    -- A settled first-entry line is never taken back (as PR 61 and DL-120 do for their guards).
    if v_job.id is not null and v_job.tenant_id = (p_rule ->> 'tenant_id')::uuid
       and app.referral_promoter_paid_on_job(v_job.tenant_id, v_job.id, v_job.first_entry_by)
       and not exists (select 1 from public.incentive_lines l
                       where l.tenant_id = v_job.tenant_id and l.job_id = v_job.id
                         and l.rule_id = nullif(p_rule ->> 'id', '')::uuid and l.status = 'settled') then
      return jsonb_build_object('applies', false, 'reason', 'promoter_pay', 'lines', '[]'::jsonb);
    end if;
  end if;
  return app.incentive_job_calc_before_referrals(p_rule, p_job_id);
end;
$$;

comment on function app.incentive_job_calc(jsonb, uuid) is
  'One rule''s incentive lines for one completed job. A first-entry rule does not apply when the first-entry person is paid promoter pay on the job (Phase 3 section 7); otherwise the calculation before it.';

-- ===========================================================================
-- Rights: these are called by the reward and the door only.
-- ===========================================================================

revoke execute on function app.referral_has_sale_job(uuid, uuid[], uuid), app.referral_take_back_for_job(uuid, uuid),
  app.tg_invoice_rows_referral_take_back()
from public, anon, authenticated;
grant execute on function app.referral_has_sale_job(uuid, uuid[], uuid), app.referral_take_back_for_job(uuid, uuid)
to service_role;
revoke execute on function app.tg_referrals_status(), app.tg_promoter_pay_lines_guard(),
  app.referral_points_batch(uuid, uuid, uuid, numeric, uuid, uuid), app.referral_reward_for_job(public.jobs),
  app.tg_jobs_referral_reward(), app.referral_promoter_paid_on_job(uuid, uuid, uuid),
  app.incentive_job_calc_before_referrals(jsonb, uuid), app.incentive_job_calc(jsonb, uuid)
from public, anon, authenticated;
grant execute on function app.referral_points_batch(uuid, uuid, uuid, numeric, uuid, uuid),
  app.referral_reward_for_job(public.jobs), app.referral_promoter_paid_on_job(uuid, uuid, uuid),
  app.incentive_job_calc_before_referrals(jsonb, uuid), app.incentive_job_calc(jsonb, uuid)
to service_role;
