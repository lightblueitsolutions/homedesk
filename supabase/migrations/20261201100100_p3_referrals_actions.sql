-- Phase 3 step 6: referrals and promoter pay, migration 2/2 (actions and reads). Tier C (money,
-- permissions). Cards TC-P3M6-01 to TC-P3M6-06; decisions DL-1400 to DL-1412.
--
-- Every change goes through ONE server-only door, public.referrals_action, which acts as the live
-- session of the person and records the verified visitor address (same design as earnings_action).
-- Each action checks the person's permission and branch inside. Reads run as the signed-in person.

-- ===========================================================================
-- Helpers
-- ===========================================================================

-- Customer ids of a customer's family (the record, what was merged into it, or what it was merged into).
create or replace function app.referral_family(p_tenant_id uuid, p_customer_id uuid) returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select app.customer_family_ids(p_tenant_id, coalesce(app.pay_later_active_customer(p_tenant_id, p_customer_id), p_customer_id))
$$;

-- Has this customer (any record of the family) a Completed job with a sale? Then they are an
-- existing customer: they may refer others and can no longer be referred (DL-1402, DL-1413, DL-1415).
create or replace function app.referral_has_completed_job(p_tenant_id uuid, p_customer_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.referral_has_sale_job(p_tenant_id, app.referral_family(p_tenant_id, p_customer_id))
$$;

-- The person a promoter is: their staff name and mobile, or the outside name and mobile.
create or replace function app.referral_promoter_json(p_promoter public.promoters) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_promoter.id, 'is_staff', p_promoter.staff_id is not null, 'staff_id', p_promoter.staff_id,
    'name', coalesce(p_promoter.name, sp.full_name), 'mobile', coalesce(p_promoter.mobile, sp.mobile),
    'is_active', p_promoter.is_active and (sp.id is null or sp.status = 'active'))
  from (select 1) x
  left join public.staff_profiles sp on sp.tenant_id = p_promoter.tenant_id and sp.id = p_promoter.staff_id
$$;

-- ===========================================================================
-- Actions
-- ===========================================================================

-- Referral settings (section 7 settings table). "Manage loyalty settings" (the Owner by default).
create or replace function app.referrals_save_settings(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller  record;
  v_on      boolean := (p_args ->> 'is_referrals_on')::boolean;
  v_ref_pts numeric;
  v_reward  text := coalesce(p_args ->> 'new_customer_reward', 'none');
  v_new_pts numeric;
  v_pay     numeric;
  v_row     public.loyalty_settings;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change referral settings.', '42501');
  end if;
  begin
    v_ref_pts := round((p_args ->> 'referrer_reward_points')::numeric, 2);
    v_new_pts := round(nullif(p_args ->> 'new_customer_reward_points', '')::numeric, 2);
    v_pay := round(nullif(p_args ->> 'promoter_pay_amount', '')::numeric, 2);
  exception when others then
    perform app.jobs_fail('value_invalid', 'Give numbers only.', '22023');
  end;
  if v_on is null or v_ref_pts is null or v_ref_pts < 0 or v_ref_pts > 1000000 then
    perform app.jobs_fail('points_invalid', 'Give the points for the referring customer (0 to 10,00,000).');
  end if;
  if v_reward = 'voucher' then
    -- A voucher for the new customer needs the vouchers step (DL-1407).
    perform app.jobs_fail('voucher_reward_not_ready', 'A voucher reward is not available yet.');
  end if;
  if v_reward not in ('none', 'points') then
    perform app.jobs_fail('value_invalid', 'Choose None or Points.', '22023');
  end if;
  if v_reward = 'points' and (v_new_pts is null or v_new_pts <= 0 or v_new_pts > 1000000) then
    perform app.jobs_fail('new_points_invalid', 'Give the points for the new customer.');
  end if;
  if v_pay is not null and (v_pay < 0 or v_pay > 10000000) then
    perform app.jobs_fail('amount_invalid', 'Give a promoter pay amount of 0 or more.');
  end if;
  insert into public.loyalty_settings (tenant_id) values (v_caller.tenant_id) on conflict (tenant_id) do nothing;
  update public.loyalty_settings s
  set is_referrals_on = v_on, referrer_reward_points = v_ref_pts, new_customer_reward = v_reward,
      new_customer_reward_points = case when v_reward = 'points' then v_new_pts end,
      promoter_pay_amount = nullif(v_pay, 0)
  where s.tenant_id = v_caller.tenant_id
  returning * into v_row;
  return jsonb_build_object('is_referrals_on', v_row.is_referrals_on, 'referrer_reward_points', v_row.referrer_reward_points,
                            'new_customer_reward', v_row.new_customer_reward,
                            'new_customer_reward_points', v_row.new_customer_reward_points,
                            'promoter_pay_amount', v_row.promoter_pay_amount);
end;
$$;

-- Add a promoter (a staff member, or an outside person with name and mobile), or change one:
-- an outside promoter's name and mobile, and Active. A promoter is never deleted (DL-1409).
create or replace function app.referrals_save_promoter(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller  record;
  v_id      uuid;
  v_staff   uuid;
  v_name    text := nullif(btrim(coalesce(p_args ->> 'name', '')), '');
  v_mobile  text;
  v_active  boolean := coalesce((p_args ->> 'is_active')::boolean, true);
  v_row     public.promoters;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change promoters.', '42501');
  end if;
  begin
    v_id := nullif(p_args ->> 'id', '')::uuid;
    v_staff := nullif(p_args ->> 'staff_id', '')::uuid;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown promoter.', '22023');
  end;
  if v_id is not null then
    select * into v_row from public.promoters p where p.tenant_id = v_caller.tenant_id and p.id = v_id for update;
    if v_row.id is null then
      perform app.jobs_fail('not_found', 'Promoter not found.', 'P0002');
    end if;
    if v_staff is not null and v_staff is distinct from v_row.staff_id then
      perform app.jobs_fail('value_invalid', 'A promoter stays the same person.', '22023');
    end if;
  end if;
  if (v_id is null and v_staff is null) or (v_row.id is not null and v_row.staff_id is null) then
    -- An outside person: name and a valid mobile of the company's country.
    v_mobile := app.leads_mobile(v_caller.tenant_id, p_args ->> 'mobile');
    if v_name is null or char_length(v_name) > 120 then
      perform app.jobs_fail('name_required', 'Give the promoter''s name.');
    end if;
    if v_mobile is null then
      perform app.jobs_fail('mobile_invalid', 'Give a valid mobile number.');
    end if;
  elsif v_id is null and not exists (select 1 from public.staff_profiles sp
                                     where sp.tenant_id = v_caller.tenant_id and sp.id = v_staff and sp.status = 'active') then
    perform app.jobs_fail('not_found', 'Staff member not found.', 'P0002');
  end if;
  begin
    if v_id is null then
      insert into public.promoters (tenant_id, staff_id, name, mobile, is_active, created_by)
      values (v_caller.tenant_id, v_staff, case when v_staff is null then v_name end,
              case when v_staff is null then v_mobile end, v_active, v_caller.staff_id)
      returning * into v_row;
    else
      update public.promoters p
      set name = case when p.staff_id is null then v_name end,
          mobile = case when p.staff_id is null then v_mobile end,
          is_active = v_active
      where p.tenant_id = v_caller.tenant_id and p.id = v_id
      returning * into v_row;
    end if;
  exception when unique_violation then
    perform app.jobs_fail('promoter_exists', 'This person is already a promoter.');
  end;
  return app.referral_promoter_json(v_row);
end;
$$;

-- "Referred by" for a job's customer (first entry, or later on the job before it is Completed).
-- The customer must be new: no Completed job and no referral yet. The referrer is another customer
-- of the company or an active promoter, never the new customer themself (DL-1402, DL-1410).
create or replace function app.referrals_record(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_set      public.loyalty_settings;
  v_family   uuid[];
  v_cust_id  uuid;
  v_prom_id  uuid;
  v_referrer public.customers;
  v_promoter public.promoters;
  v_new      public.customers;
  v_row      public.referrals;
begin
  select * into v_caller from app.jobs_caller();
  begin
    v_cust_id := nullif(p_args ->> 'referrer_customer_id', '')::uuid;
    v_prom_id := nullif(p_args ->> 'promoter_id', '')::uuid;
    select * into v_job from public.jobs j where j.tenant_id = v_caller.tenant_id and j.id = (p_args ->> 'job_id')::uuid;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown job or referrer.', '22023');
  end;
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_caller.tenant_id;
  if not coalesce(v_set.is_referrals_on, false) then
    perform app.jobs_fail('referrals_off', 'Referrals are switched off.');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('referral_job_closed', 'A referral is added before the job is Completed.');
  end if;
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot change this job.', '42501');
  end if;
  if (v_cust_id is null) = (v_prom_id is null) then
    perform app.jobs_fail('referrer_required', 'Choose one customer or one promoter.');
  end if;
  -- One new customer's referral at a time: lock the new customer's record.
  select * into v_new from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_job.customer_id for update;
  v_family := app.referral_family(v_caller.tenant_id, v_job.customer_id);
  if exists (select 1 from public.referrals r where r.tenant_id = v_caller.tenant_id and r.new_customer_id = any (v_family)) then
    perform app.jobs_fail('referral_exists', 'This customer already has a referral.');
  end if;
  if app.referral_has_completed_job(v_caller.tenant_id, v_job.customer_id) then
    perform app.jobs_fail('not_new_customer', 'Only a new customer (no completed job yet) can be referred.');
  end if;
  if v_cust_id is not null then
    select * into v_referrer from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_cust_id;
    if v_referrer.id is null or v_referrer.status = 'anonymised' then
      perform app.jobs_fail('not_found', 'Referring customer not found.', 'P0002');
    end if;
    v_cust_id := coalesce(app.pay_later_active_customer(v_caller.tenant_id, v_cust_id), v_cust_id);
    if v_cust_id = any (v_family) then
      perform app.jobs_fail('self_referral', 'A customer cannot refer themself.');
    end if;
    -- Only an existing customer refers: no loops between two new customers (DL-1415).
    if not app.referral_has_completed_job(v_caller.tenant_id, v_cust_id) then
      perform app.jobs_fail('referrer_not_customer', 'The referring customer needs a completed job first.');
    end if;
  else
    select * into v_promoter from public.promoters p where p.tenant_id = v_caller.tenant_id and p.id = v_prom_id;
    if v_promoter.id is null or not (app.referral_promoter_json(v_promoter) ->> 'is_active')::boolean then
      perform app.jobs_fail('promoter_inactive', 'This promoter is not active.');
    end if;
    if (app.referral_promoter_json(v_promoter) ->> 'mobile') is not distinct from v_new.mobile then
      perform app.jobs_fail('self_referral', 'A customer cannot refer themself.');
    end if;
  end if;
  insert into public.referrals (tenant_id, branch_id, new_customer_id, referrer_customer_id, promoter_id, first_job_id,
                                created_by)
  values (v_caller.tenant_id, v_job.branch_id, v_job.customer_id, v_cust_id, v_prom_id, v_job.id, v_caller.staff_id)
  returning * into v_row;
  return jsonb_build_object('id', v_row.id, 'status', v_row.status);
end;
$$;

-- Cancel a waiting referral (wrong referrer chosen). "Manage loyalty settings", reason required.
-- A rewarded referral is never undone; points are corrected by the Owner's points correction (DL-1408).
create or replace function app.referrals_cancel(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_row    public.referrals;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot cancel referrals.', '42501');
  end if;
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  begin
    select * into v_row from public.referrals r
    where r.tenant_id = v_caller.tenant_id and r.id = (p_args ->> 'referral_id')::uuid
    for update;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown referral.', '22023');
  end;
  if v_row.id is null then
    perform app.jobs_fail('not_found', 'Referral not found.', 'P0002');
  end if;
  if v_row.status <> 'waiting' then
    perform app.jobs_fail('referral_not_waiting', 'Only a referral still waiting can be cancelled.');
  end if;
  update public.referrals r
  set status = 'cancelled', cancel_reason = v_reason, cancelled_at = now(), cancelled_by = v_caller.staff_id
  where r.tenant_id = v_caller.tenant_id and r.id = v_row.id;
  return jsonb_build_object('id', v_row.id, 'status', 'cancelled');
end;
$$;

-- May the signed-in user approve or reject this promoter pay line? Same rule as incentive lines:
-- the Owner any line; otherwise "Approve incentives" and the line's branch or the staff promoter's
-- chosen approver; nobody but the Owner decides their own line (DL-1405, as DL-117).
create or replace function app.referrals_may_approve(p_line public.promoter_pay_lines) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.approve'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and (coalesce(app.can_see_branch(p_line.branch_id), false)
          or exists (select 1 from public.staff_profiles sp
                     where sp.tenant_id = p_line.tenant_id and sp.id = p_line.staff_id
                       and sp.incentive_approver_staff_id = app.current_staff_id()));
end;
$$;

create or replace function app.referrals_may_settle(p_line public.promoter_pay_lines) returns boolean
language plpgsql stable
set search_path = ''
as $$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.mark_settled'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and coalesce(app.can_see_branch(p_line.branch_id), false);
end;
$$;

-- Locks and returns the lines named by the screen, in id order; all must be of the caller's company.
create or replace function app.referrals_load_lines(p_tenant_id uuid, p_args jsonb) returns setof public.promoter_pay_lines
language plpgsql
set search_path = ''
as $$
declare
  v_ids uuid[];
  v_n   integer;
begin
  begin
    v_ids := array(select jsonb_array_elements_text(coalesce(p_args -> 'line_ids', '[]'))::uuid);
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown line.', '22023');
  end;
  if cardinality(v_ids) not between 1 and 500 then
    perform app.jobs_fail('lines_required', 'Choose 1 to 500 lines.');
  end if;
  select count(distinct l.id) into v_n from public.promoter_pay_lines l where l.tenant_id = p_tenant_id and l.id = any (v_ids);
  if v_n <> (select count(distinct x) from unnest(v_ids) x) then
    perform app.jobs_fail('not_found', 'Line not found.', 'P0002');
  end if;
  return query select * from public.promoter_pay_lines l
               where l.tenant_id = p_tenant_id and l.id = any (v_ids) order by l.id for update;
end;
$$;

create or replace function app.referrals_decide_lines(p_args jsonb, p_approve boolean) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_line   public.promoter_pay_lines;
  v_reason text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_n      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not p_approve and (v_reason is null or char_length(v_reason) > 300) then
    perform app.jobs_fail('reason_required', 'Give a reason of up to 300 characters.');
  end if;
  for v_line in select * from app.referrals_load_lines(v_caller.tenant_id, p_args) loop
    if not app.referrals_may_approve(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot decide this line.', '42501');
    end if;
    if v_line.status <> 'pending_approval' then
      perform app.jobs_fail('line_status_changed', 'This line is no longer waiting for approval.');
    end if;
    update public.promoter_pay_lines l
    set status = case when p_approve then 'approved' else 'rejected' end,
        decided_by = v_caller.staff_id, decided_at = now(),
        reject_reason = case when p_approve then null else v_reason end
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    -- A rejected promoter pay gives the first-entry incentive back to a staff promoter (DL-1404).
    if not p_approve and v_line.staff_id is not null then
      perform app.incentive_recalc_job(v_line.job_id, 'Promoter pay rejected');
    end if;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('count', v_n);
end;
$$;

create or replace function app.referrals_settle_lines(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_line   public.promoter_pay_lines;
  v_note   text := nullif(btrim(coalesce(p_args ->> 'note', '')), '');
  v_n      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if char_length(v_note) > 200 then
    perform app.jobs_fail('note_invalid', 'Keep the note to 200 characters.');
  end if;
  for v_line in select * from app.referrals_load_lines(v_caller.tenant_id, p_args) loop
    if not app.referrals_may_settle(v_line) then
      perform app.jobs_fail('not_allowed', 'You cannot mark this line settled.', '42501');
    end if;
    if v_line.status <> 'approved' then
      perform app.jobs_fail('line_status_changed', 'Only approved lines can be marked settled.');
    end if;
    update public.promoter_pay_lines l
    set status = 'settled', settled_by = v_caller.staff_id, settled_at = now(), settle_note = v_note
    where l.tenant_id = v_caller.tenant_id and l.id = v_line.id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('count', v_n);
end;
$$;

-- The server-only door.
create or replace function public.referrals_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_settings' then v_out := app.referrals_save_settings(v_args);
    when 'save_promoter' then v_out := app.referrals_save_promoter(v_args);
    when 'record' then v_out := app.referrals_record(v_args);
    when 'cancel' then v_out := app.referrals_cancel(v_args);
    when 'approve' then v_out := app.referrals_decide_lines(v_args, true);
    when 'reject' then v_out := app.referrals_decide_lines(v_args, false);
    when 'settle' then v_out := app.referrals_settle_lines(v_args);
    else
      perform app.jobs_fail('value_invalid', 'Unknown referrals action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.referrals_action(uuid, inet, text, jsonb) is
  'Server only: referral settings, promoters, "Referred by", and promoter pay approval and settlement, as the person of a live session.';

-- ===========================================================================
-- Reads (as the signed-in person)
-- ===========================================================================

-- "Referred by" search at first entry: an exact mobile number gives the customer and the active
-- promoter with that number (name only). People who create first entries or read loyalty only;
-- nothing else of the customer is shown, and there is no browsing (DL-1409).
create or replace function public.referral_find(p_mobile text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_mobile text;
  v_out    jsonb := '[]'::jsonb;
begin
  if v_tenant is null or app.current_staff_id() is null
     or not (app.has_permission('jobs.create_first_entry') or app.can_read_loyalty()) then
    return jsonb_build_object('matches', '[]'::jsonb);
  end if;
  v_mobile := app.leads_mobile(v_tenant, p_mobile);
  if v_mobile is null then
    return jsonb_build_object('matches', '[]'::jsonb, 'invalid', true);
  end if;
  -- Customers only for people who may see them (the customers read rule, DL-1416): field staff with
  -- "own customers" find only their own customers; promoters are found by everyone allowed here.
  select coalesce(jsonb_agg(jsonb_build_object('kind', 'customer', 'id', c.id, 'name', coalesce(c.name, ''))), '[]'::jsonb)
  into v_out
  from public.customers c
  where c.tenant_id = v_tenant and c.mobile = v_mobile and c.status not in ('merged', 'anonymised')
    and app.can_view_customer(c.id);
  select v_out || coalesce(jsonb_agg(jsonb_build_object('kind', 'promoter', 'id', p.id,
                                                        'name', app.referral_promoter_json(p) ->> 'name')), '[]'::jsonb)
  into v_out
  from public.promoters p
  left join public.staff_profiles sp on sp.tenant_id = p.tenant_id and sp.id = p.staff_id
  where p.tenant_id = v_tenant and p.is_active and coalesce(p.mobile, sp.mobile) = v_mobile
    and (sp.id is null or sp.status = 'active');
  return jsonb_build_object('matches', v_out);
end;
$$;

-- The referral card of a job: who referred the job's customer, and whether the reward is paid.
-- Anyone who can see the job sees the card; only the name of the referrer is shown.
create or replace function public.referral_for_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_set    public.loyalty_settings;
  v_ref    public.referrals;
  v_name   text;
  v_new    boolean;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or app.current_staff_id() is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_tenant;
  select * into v_ref from public.referrals r
  where r.tenant_id = v_tenant and r.new_customer_id = any (app.referral_family(v_tenant, v_job.customer_id))
  order by r.created_at desc limit 1;
  if v_ref.id is not null then
    if v_ref.referrer_customer_id is not null then
      -- The referring customer's name only for people who may see that customer (DL-1416).
      select case when app.can_view_customer(c.id) then coalesce(c.name, '') end into v_name from public.customers c
      where c.tenant_id = v_tenant and c.id = v_ref.referrer_customer_id;
    else
      select app.referral_promoter_json(p) ->> 'name' into v_name from public.promoters p
      where p.tenant_id = v_tenant and p.id = v_ref.promoter_id;
    end if;
  end if;
  v_new := not app.referral_has_completed_job(v_tenant, v_job.customer_id);
  return jsonb_build_object(
    'is_referrals_on', coalesce(v_set.is_referrals_on, false),
    'can_record', v_ref.id is null and v_new and coalesce(v_set.is_referrals_on, false)
                  and v_job.completed_at is null and v_job.cancelled_at is null and app.jobs_can_edit(v_job),
    'can_cancel', v_ref.status = 'waiting' and coalesce(app.has_permission('loyalty.manage_settings'), false),
    'referral', case when v_ref.id is null then null else jsonb_build_object(
      'id', v_ref.id, 'status', v_ref.status,
      'kind', case when v_ref.referrer_customer_id is not null then 'customer' else 'promoter' end,
      'name', v_name, 'rewarded_at', v_ref.rewarded_at,
      'rewarded_job_number', (select j.job_number from public.jobs j where j.tenant_id = v_tenant and j.id = v_ref.rewarded_job_id),
      'cancel_reason', case when app.has_permission('loyalty.manage_settings') then v_ref.cancel_reason end) end);
end;
$$;

-- The promoters list for the settings screen ("Manage loyalty settings"), with the staff the
-- company could add.
create or replace function public.promoters_list() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    return null;
  end if;
  return jsonb_build_object(
    'promoters', coalesce((select jsonb_agg(app.referral_promoter_json(p) || jsonb_build_object(
                             'referrals', (select count(*) from public.referrals r where r.tenant_id = v_tenant and r.promoter_id = p.id))
                           order by p.is_active desc, coalesce(p.name, sp.full_name))
                           from public.promoters p
                           left join public.staff_profiles sp on sp.tenant_id = p.tenant_id and sp.id = p.staff_id
                           where p.tenant_id = v_tenant), '[]'::jsonb),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name) order by sp.full_name)
                       from public.staff_profiles sp
                       where sp.tenant_id = v_tenant and sp.status = 'active'
                         and not exists (select 1 from public.promoters p where p.tenant_id = v_tenant and p.staff_id = sp.id)),
                      '[]'::jsonb));
end;
$$;

-- Promoter pay lines the signed-in person may see (the read rule of the table), for a month
-- ('YYYY-MM', default this month) and a status (null = all), with what they may do to each.
-- p_mine true: only the person's own lines (a staff promoter's "My earnings").
create or replace function public.promoter_pay_list(p_month text default null, p_status text default null,
                                                    p_mine boolean default false) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_first    date;
  v_last     date;
  v_branches uuid[];
  v_all      boolean;
  v_own      boolean;
begin
  if v_tenant is null or v_me is null then
    return null;
  end if;
  if p_status is not null and p_status not in ('pending_approval', 'approved', 'rejected', 'settled') then
    return null;
  end if;
  begin
    v_first := to_date(coalesce(p_month, to_char(app.tenant_today(v_tenant), 'YYYY-MM')) || '-01', 'YYYY-MM-DD');
  exception when others then
    return null;
  end;
  v_last := (v_first + interval '1 month' - interval '1 day')::date;
  v_branches := app.earnings_branch_ids();
  v_all := coalesce(app.has_permission('loyalty.manage_settings'), false);
  v_own := coalesce(app.earnings_can_view_own(), false);
  return jsonb_build_object('month', to_char(v_first, 'YYYY-MM'), 'lines', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', l.id, 'amount', l.amount, 'status', l.status, 'earned_on', l.earned_on,
             'promoter', app.referral_promoter_json(p) ->> 'name', 'is_staff', l.staff_id is not null,
             'is_mine', l.staff_id = v_me,
             'job_id', l.job_id, 'job_number', j.job_number, 'branch_id', l.branch_id,
             'reject_reason', l.reject_reason, 'settle_note', l.settle_note, 'settled_at', l.settled_at,
             'can_decide', l.status = 'pending_approval' and app.referrals_may_approve(l),
             'can_settle', l.status = 'approved' and app.referrals_may_settle(l))
           order by l.earned_on desc, l.created_at desc)
    from public.promoter_pay_lines l
    join public.promoters p on p.tenant_id = l.tenant_id and p.id = l.promoter_id
    join public.jobs j on j.tenant_id = l.tenant_id and j.id = l.job_id
    where l.tenant_id = v_tenant and l.earned_on between v_first and v_last
      and (p_status is null or l.status = p_status)
      and (case when p_mine then l.staff_id = v_me and v_own
                else (l.staff_id = v_me and v_own) or l.branch_id = any (v_branches) or v_all end)), '[]'::jsonb));
end;
$$;

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function app.referral_family(uuid, uuid), app.referral_has_completed_job(uuid, uuid),
  app.referral_promoter_json(public.promoters), app.referrals_save_settings(jsonb), app.referrals_save_promoter(jsonb),
  app.referrals_record(jsonb), app.referrals_cancel(jsonb), app.referrals_may_approve(public.promoter_pay_lines),
  app.referrals_may_settle(public.promoter_pay_lines), app.referrals_load_lines(uuid, jsonb),
  app.referrals_decide_lines(jsonb, boolean), app.referrals_settle_lines(jsonb)
from public, anon, authenticated;
grant execute on function app.referral_family(uuid, uuid), app.referral_has_completed_job(uuid, uuid),
  app.referral_promoter_json(public.promoters), app.referrals_save_settings(jsonb), app.referrals_save_promoter(jsonb),
  app.referrals_record(jsonb), app.referrals_cancel(jsonb), app.referrals_may_approve(public.promoter_pay_lines),
  app.referrals_may_settle(public.promoter_pay_lines), app.referrals_load_lines(uuid, jsonb),
  app.referrals_decide_lines(jsonb, boolean), app.referrals_settle_lines(jsonb)
to service_role;

revoke execute on function public.referral_find(text), public.referral_for_job(uuid), public.promoters_list(),
  public.promoter_pay_list(text, text, boolean)
from public, anon;
grant execute on function public.referral_find(text), public.referral_for_job(uuid), public.promoters_list(),
  public.promoter_pay_list(text, text, boolean)
to authenticated, service_role;

revoke execute on function public.referrals_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.referrals_action(uuid, inet, text, jsonb) to service_role;
