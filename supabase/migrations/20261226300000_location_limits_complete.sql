-- Standard 6.4 (limits per person and location), completed. Tier C (permissions, tenant separation).
-- Card TC-P10M4-02, decisions DL-3221 (corrected) and DL-5240.
--
-- 20261213200200 moved the shared location lists. The checks below still asked only "is this one of
-- the person's locations?", so an area switched off for someone at a location stayed open through
-- them. Each now asks for its own area. With nothing switched off every answer is the same as before.
--
-- The changes are made to the text of each function and rule as it stands, never from a copy, so a
-- change that another update made to the same function is kept. Every replacement must be found, or
-- this migration stops and nothing is applied.
set local lock_timeout = '5s';

-- ------------------------------------------------------------------------------------- helpers
-- Is this area switched off for me at any location? (Never for the Owner.)
create or replace function app.is_area_limited(p_area text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return not coalesce(app.is_owner(), false) and cardinality(app.excluded_branch_ids(p_area)) > 0;
end;
$$;
revoke all on function app.is_area_limited(text) from public, anon;
grant execute on function app.is_area_limited(text) to authenticated, service_role;
comment on function app.is_area_limited(text) is
  'Is this area switched off for the signed-in person at one of their locations (standard 6.4)? Such a person never gets the "every location" shortcut for the area (DL-5240).';

-- Do I see every location, for this area too?
create or replace function app.sees_every_branch_for(p_area text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce(app.has_permission('access.all_branches'), false) and not app.is_area_limited(p_area);
end;
$$;
revoke all on function app.sees_every_branch_for(text) from public, anon;
grant execute on function app.sees_every_branch_for(text) to authenticated, service_role;

-- Is this area switched off for me at this one location? (Never for the Owner.)
create or replace function app.is_area_off_at(p_branch_id uuid, p_area text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return not coalesce(app.is_owner(), false) and coalesce(p_branch_id = any (app.excluded_branch_ids(p_area)), false);
end;
$$;
revoke all on function app.is_area_off_at(uuid, text) from public, anon;
grant execute on function app.is_area_off_at(uuid, text) to authenticated, service_role;

-- Every location where this area is switched off for me (none for the Owner). For lists that are open
-- to the whole company by a right, and so must leave these locations out.
create or replace function app.area_off_branch_ids(p_area text) returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return case when coalesce(app.is_owner(), false) then '{}'::uuid[] else app.excluded_branch_ids(p_area) end;
end;
$$;
revoke all on function app.area_off_branch_ids(text) from public, anon;
grant execute on function app.area_off_branch_ids(text) to authenticated, service_role;

-- My own orders, for one area. Where the area is on for me: every order I took or am on. Where it is
-- switched off: an order I took, or one that somebody else put me on. Someone who sends orders out
-- can put themselves on any order, and that must not open what was switched off for them. Who chose
-- the driver is not kept, so where such a person sends orders out, being the driver does not count.
create or replace function app.my_job_ids_for(p_area text) returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_mine uuid[] := app.my_job_ids();
  v_off  uuid[] := app.area_off_branch_ids(p_area);
  v_me   uuid := app.current_staff_id();
  v_send uuid[];
begin
  if cardinality(v_off) = 0 or cardinality(v_mine) = 0 then
    return v_mine;
  end if;
  v_send := case when app.has_permission('jobs.dispatch') then app.visible_branch_ids_for('jobs') else '{}'::uuid[] end;
  return coalesce((
    select array_agg(j.id)
    from public.jobs j
    where j.id = any (v_mine)
      and (not (j.branch_id = any (v_off))
           or j.first_entry_by = v_me or j.created_by = v_me
           or (j.driver_staff_id = v_me and not (j.branch_id = any (v_send)))
           or exists (select 1 from public.job_assignments a
                      where a.tenant_id = j.tenant_id and a.job_id = j.id and a.staff_id = v_me and a.removed_at is null
                        and a.created_by is distinct from v_me))), '{}'::uuid[]);
end;
$$;
revoke all on function app.my_job_ids_for(text) from public, anon;
grant execute on function app.my_job_ids_for(text) to authenticated, service_role;
comment on function app.my_job_ids_for(text) is
  'My own orders for one area (standard 6.4, DL-5240): where the area is off for me, only orders I took or that somebody else put me on.';

-- May I read this area's part of an order: its money, its points? Where the area is on for me, or
-- the order is my own (above). Seeing the order itself is a separate question.
create or replace function app.can_see_job_part(p_branch_id uuid, p_job_id uuid, p_area text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return not app.is_area_off_at(p_branch_id, p_area) or coalesce(p_job_id = any (app.my_job_ids_for(p_area)), false);
end;
$$;
revoke all on function app.can_see_job_part(uuid, uuid, text) from public, anon;
grant execute on function app.can_see_job_part(uuid, uuid, text) to authenticated, service_role;
comment on function app.can_see_job_part(uuid, uuid, text) is
  'The area''s part of an order the person may already see (standard 6.4, DL-5240). Ask app.can_see_job first.';

-- The same for a save: stops with "not allowed".
create or replace function app.require_job_part(p_job public.jobs, p_area text) returns void
language plpgsql stable
set search_path = ''
as $$
begin
  if not app.can_see_job_part(p_job.branch_id, p_job.id, p_area) then
    perform app.jobs_fail('not_allowed', 'This part of the order is switched off for you at this location.', '42501');
  end if;
end;
$$;
revoke all on function app.require_job_part(public.jobs, text) from public, anon, authenticated;
grant execute on function app.require_job_part(public.jobs, text) to service_role;

-- Vehicles and external drivers are read by two kinds of people: those who look after the list
-- (Field area) and those who send orders out (Jobs area). Each through their own area's locations.
create or replace function app.fleet_branch_ids() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_list uuid[] := '{}'::uuid[];
begin
  if app.is_owner() or app.has_permission('field.manage_vehicles') or app.has_permission('access.manage_settings')
     or app.may_setting('vehicles', 'view') or app.may_setting('external_drivers', 'view') then
    v_list := app.visible_branch_ids_for('field');
  end if;
  if app.has_permission('jobs.dispatch') then
    v_list := v_list || app.visible_branch_ids_for('jobs');
  end if;
  return v_list;
end;
$$;
revoke all on function app.fleet_branch_ids() from public, anon;
grant execute on function app.fleet_branch_ids() to authenticated, service_role;
comment on function app.fleet_branch_ids() is
  'Locations whose vehicles and external drivers the signed-in person may read (standard 6.4, DL-5240).';

-- The same question about somebody else: used to choose who is told about something.
create or replace function app.staff_area_off_at(p_tenant_id uuid, p_staff_id uuid, p_branch_id uuid, p_area text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.staff_module_exclusions e
                 where e.tenant_id = p_tenant_id and e.staff_id = p_staff_id and e.branch_id = p_branch_id
                   and e.area = p_area and e.is_active)
     and not exists (select 1 from public.staff_profiles sp
                     join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                     where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and r.is_built_in and r.base_key = 'owner');
$$;
revoke all on function app.staff_area_off_at(uuid, uuid, uuid, text) from public, anon, authenticated;
grant execute on function app.staff_area_off_at(uuid, uuid, uuid, text) to service_role;
comment on function app.staff_area_off_at(uuid, uuid, uuid, text) is
  'Is this area switched off for this staff member at this location (standard 6.4)? For senders of alerts: never tell someone about an area that is off for them (DL-5240).';

-- The managers of a location, for one area. The older form without an area goes away below, once
-- every caller has moved: a sender has to say what its alert is about.
create or replace function app.money_branch_managers(p_tenant_id uuid, p_branch_id uuid, p_area text) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select distinct bm.staff_id
  from public.branch_managers bm
  join public.branches b on b.tenant_id = bm.tenant_id and b.id = p_branch_id
  join public.staff_profiles sp on sp.tenant_id = bm.tenant_id and sp.id = bm.staff_id and sp.status = 'active'
  where bm.tenant_id = p_tenant_id and bm.is_active and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
    and not app.staff_area_off_at(p_tenant_id, bm.staff_id, p_branch_id, p_area)
$$;
revoke all on function app.money_branch_managers(uuid, uuid, text) from public, anon, authenticated;
grant execute on function app.money_branch_managers(uuid, uuid, text) to service_role;

-- ----------------------------------------------------------------------------------- functions
create function pg_temp.swap(p_function regprocedure, p_from text, p_to text, p_times integer default 1)
returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> p_times then
    raise exception 'location limits: % has "%" % times, expected %', p_function, p_from, v_found, p_times;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- Money.
select pg_temp.swap('app.money_is_level2(uuid)', 'app.can_see_branch(p_branch_id)', 'app.can_see_branch_for(p_branch_id, ''money'')');
select pg_temp.swap('app.pay_later_record_settlement(jsonb)', 'app.can_see_branch(v_branch)', 'app.can_see_branch_for(v_branch, ''money'')');
select pg_temp.swap('app.money_override_driver_limit(jsonb)', 'app.manages_branch(v_job.branch_id)',
  '(app.manages_branch(v_job.branch_id) and app.can_see_branch_for(v_job.branch_id, ''money''))');
select pg_temp.swap('public.money_job_panel(uuid)', 'app.manages_branch(v_job.branch_id)',
  '(app.manages_branch(v_job.branch_id) and app.can_see_branch_for(v_job.branch_id, ''money''))');
-- The person in charge of a location: not while Money is off for them there.
select pg_temp.swap(f, 'b.in_charge_staff_id = app.current_staff_id()',
  'b.in_charge_staff_id = app.current_staff_id() and not app.is_area_off_at(b.id, ''money'')')
from unnest(array['app.money_close_branch_ids()', 'app.money_can_receive(uuid)', 'app.money_can_close(uuid)']::regprocedure[]) f;
select pg_temp.swap('public.money_desk_statement(date, uuid)', 'b.in_charge_staff_id = v_me', 'b.in_charge_staff_id = v_me and not app.is_area_off_at(b.id, ''money'')');
select pg_temp.swap('app.money_may_record(public.jobs)', 'app.my_job_ids()', 'app.my_job_ids_for(''money'')');
-- The money part of an order: only where Money is on for the person, or on their own order. The
-- screens leave the payment card out when there is no answer.
select pg_temp.swap(f, 'if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then',
  'if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id)
     or not app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') then')
from unnest(array['public.money_job_panel(uuid)', 'public.money_job_payment(uuid)']::regprocedure[]) f;
-- Tips are payments. The driver's own pay on the same card stays with its own rule.
select pg_temp.swap('public.driver_pay_job(uuid)', '''tips_total'', app.driver_pay_bill_tips(v_job.tenant_id, v_bill)',
  '''tips_total'', case when app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') then app.driver_pay_bill_tips(v_job.tenant_id, v_bill) else 0 end');
select pg_temp.swap('public.driver_pay_job(uuid)', 'where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill',
  'where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                        and app.can_see_job_part(v_job.branch_id, v_job.id, ''money'')');
-- When an order is paid, and whether it is charged as urgent: whoever takes orders may choose it, but
-- not on someone else's order where Money is off for them.
select pg_temp.swap('app.money_may_choose_payment(public.jobs)', 'and app.can_see_branch_for(p_job.branch_id, ''jobs'')',
  'and app.can_see_branch_for(p_job.branch_id, ''jobs'')
                      and app.can_see_job_part(p_job.branch_id, p_job.id, ''money'')');
-- The invoice number of a completed order: an order change that is also a money change.
select pg_temp.swap('app.money_set_invoice_number(jsonb)', 'elsif not (app.jobs_can_edit(v_job) and (',
  'elsif not (app.jobs_can_edit(v_job) and app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') and (');
select pg_temp.swap('public.money_job_panel(uuid)', 'else app.jobs_can_edit(v_job) end)',
  'else app.jobs_can_edit(v_job) and app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') end)');

-- Jobs.
select pg_temp.swap('app.msg_can_message(public.jobs)', 'app.can_see_branch(p_job.branch_id)', 'app.can_see_branch_for(p_job.branch_id, ''jobs'')');
select pg_temp.swap('public.locate_job(uuid)', 'app.can_see_branch(c.branch_id)', 'app.can_see_branch_for(c.branch_id, ''jobs'')');
select pg_temp.swap('public.appointment_free_slots(uuid, uuid, date)', 'app.can_see_branch(p_branch_id)', 'app.can_see_branch_for(p_branch_id, ''jobs'')');
select pg_temp.swap('public.appointments_calendar(uuid, uuid, date, integer)', 'app.can_see_branch(p_branch_id)', 'app.can_see_branch_for(p_branch_id, ''jobs'')');

-- Loyalty.
select pg_temp.swap('app.offers_decide_compensation(jsonb, boolean)', 'app.can_see_branch(v_comp.branch_id)', 'app.can_see_branch_for(v_comp.branch_id, ''loyalty'')');
select pg_temp.swap('public.points_for_job(uuid)', 'app.can_see_branch(v_job.branch_id)', 'app.can_see_branch_for(v_job.branch_id, ''loyalty'')');
select pg_temp.swap('public.memberships_for_job(uuid)', 'app.can_see_branch(v_job.branch_id)', 'app.can_see_branch_for(v_job.branch_id, ''loyalty'')');
select pg_temp.swap(f, 'app.my_job_ids()', 'app.my_job_ids_for(''loyalty'')')
from unnest(array['public.points_for_job(uuid)', 'public.memberships_for_job(uuid)', 'public.vouchers_for_job(uuid)',
                  'app.points_may_redeem(public.jobs)']::regprocedure[]) f;
-- The delivery fee beside the vouchers is money.
select pg_temp.swap('public.vouchers_for_job(uuid)', '''delivery_fee'', coalesce(v_fees.delivery_fee_amount, 0)',
  '''delivery_fee'', case when app.can_see_job_part(v_job.branch_id, v_job.id, ''money'') then coalesce(v_fees.delivery_fee_amount, 0) end');
-- Every save of points, vouchers, visits, referrals and urgent charges on an order.
select pg_temp.swap(f, 'v_job := app.money_load_job(nullif(p_args ->> ''job_id'', '''')::uuid);',
  'v_job := app.money_load_job(nullif(p_args ->> ''job_id'', '''')::uuid);
  perform app.require_job_part(v_job, ''loyalty'');')
from unnest(array['app.voucher_apply(jsonb)', 'app.voucher_remove(jsonb)', 'app.points_redeem_job(jsonb)',
                  'app.points_advance_to_points(jsonb)', 'app.membership_visit(jsonb, text)']::regprocedure[]) f;
select pg_temp.swap('app.points_give_back_action(jsonb)', 'v_job := app.money_load_job(v_pay.job_id);',
  'v_job := app.money_load_job(v_pay.job_id);
  perform app.require_job_part(v_job, ''loyalty'');');
select pg_temp.swap('app.offers_set_urgent_core(jsonb)', 'v_job := app.money_load_job(v_id::uuid);',
  'v_job := app.money_load_job(v_id::uuid);
    perform app.require_job_part(v_job, ''loyalty'');');
select pg_temp.swap('app.referrals_record(jsonb)', 'select * into v_set from public.loyalty_settings s where s.tenant_id = v_caller.tenant_id;',
  'perform app.require_job_part(v_job, ''loyalty'');
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_caller.tenant_id;');
-- The loyalty part of an order: its referral, its urgent charge and its late compensation.
select pg_temp.swap(f, 'not app.can_see_job(v_job.branch_id, v_job.id) then',
  'not app.can_see_job(v_job.branch_id, v_job.id)
     or not app.can_see_job_part(v_job.branch_id, v_job.id, ''loyalty'') then')
from unnest(array['public.offers_job_panel(uuid)', 'public.referral_for_job(uuid)']::regprocedure[]) f;
select pg_temp.swap('app.referrals_cancel(jsonb)', 'if v_row.status <> ''waiting'' then',
  'if app.is_area_off_at(v_row.branch_id, ''loyalty'') then
    perform app.jobs_fail(''not_allowed'', ''You cannot cancel referrals of this location.'', ''42501'');
  end if;
  if v_row.status <> ''waiting'' then');
-- Promoter pay is open to the whole company for whoever runs the loyalty settings. What a staff member
-- earns that way is staff pay too.
select pg_temp.swap('public.promoter_pay_list(text, text, boolean)', 'or l.branch_id = any (v_branches) or v_all end',
  'or l.branch_id = any (v_branches)
                     or (v_all and not l.branch_id = any ((select app.area_off_branch_ids(''loyalty''))::uuid[])
                         and (l.staff_id is null or not l.branch_id = any ((select app.area_off_branch_ids(''earnings''))::uuid[]))) end');

-- Staff pay.
select pg_temp.swap('app.driver_pay_can_assign(uuid, uuid, uuid)', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''earnings'')', 2);
select pg_temp.swap('public.driver_pay_profiles()', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''earnings'')');

-- The person named to approve somebody's incentives: not at a location where Staff pay is off for them.
select pg_temp.swap(f, 'sp.incentive_approver_staff_id = app.current_staff_id()',
  'sp.incentive_approver_staff_id = app.current_staff_id() and not app.is_area_off_at(p_line.branch_id, ''earnings'')')
from unnest(array['app.earnings_may_approve(public.incentive_lines)', 'app.referrals_may_approve(public.promoter_pay_lines)']::regprocedure[]) f;
select pg_temp.swap(f.name::regprocedure, 'l.staff_id = any (v_approvees)',
  '(l.staff_id = any (v_approvees) and not l.branch_id = any ((select app.area_off_branch_ids(''earnings''))::uuid[]))', f.times)
from (values ('public.earnings_lines(text, uuid, text, uuid)', 2), ('public.earnings_job(uuid)', 1)) as f(name, times);

-- Dashboard and reports. A branch manager without the dashboard right sees the dashboard of the
-- branches they manage: through the Insights area, not the Field area.
select pg_temp.swap('app.report_scope(uuid)', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''insights'')', 2);
select pg_temp.swap('app.dashboard_branch_ids()', 'app.field_manager_branch_ids()',
  'array(select unnest(app.my_managed_branch_ids()) intersect select unnest(app.visible_branch_ids_for(''insights'')))');

-- Messages. Someone with "See all branches" who has Messages switched off somewhere picks the
-- branches: "everyone" would reach the location they were kept out of.
select pg_temp.swap('app.ann_send(jsonb)', 'if not app.has_permission(''access.all_branches'')',
  'if not app.sees_every_branch_for(''messages'')');
select pg_temp.swap('app.ann_send(jsonb)', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''messages'')');
select pg_temp.swap('public.announcements_audience()', 'v_all := app.has_permission(''access.all_branches'');',
  'v_all := app.sees_every_branch_for(''messages'');');
select pg_temp.swap('public.announcements_audience()', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''messages'')');
-- What was sent: an announcement that went only to locations where Messages is off for the person is
-- not theirs to follow, unless they sent it.
select pg_temp.swap('public.announcements_sent()', 'and app.ann_may_follow(a.created_by)',
  'and app.ann_may_follow(a.created_by)
        and (a.created_by = app.current_staff_id() or a.branch_ids = ''{}''
             or not a.branch_ids <@ (select app.area_off_branch_ids(''messages''))::uuid[])');
select pg_temp.swap('public.announcements_readers(uuid)', 'or not app.ann_may_follow(v_a.created_by) then',
  'or not app.ann_may_follow(v_a.created_by)
     or (v_a.created_by is distinct from app.current_staff_id() and v_a.branch_ids <> ''{}''
         and v_a.branch_ids <@ app.area_off_branch_ids(''messages'')) then');

select pg_temp.swap('public.messaging_job_panel(uuid)', 'v_rating.id is not null and app.can_view_ratings()',
  'v_rating.id is not null and app.can_view_ratings() and not app.is_area_off_at(v_job.branch_id, ''messages'')');

-- Field work: a branch manager's own branches.
select pg_temp.swap('app.field_manager_branch_ids()', 'where sp.user_id = (select auth.uid()) and sp.status = ''active'')',
  'where sp.user_id = (select auth.uid()) and sp.status = ''active''
       and not (b.id = any ((select app.excluded_branch_ids(''field''))::uuid[])))');

-- Where a field person is right now, for whoever sends orders out.
select pg_temp.swap('app.field_dispatch_open_job_ids()', 'j.branch_id = any (app.field_dispatch_branch_ids())',
  'j.branch_id = any (app.field_dispatch_branch_ids())
    and not j.branch_id = any (app.area_off_branch_ids(''field''))');
select pg_temp.swap('public.field_dispatch_options(uuid)', 'and p.staff_id is not distinct from app.field_tracked_staff(v_job))',
  'and p.staff_id is not distinct from app.field_tracked_staff(v_job)
                   and app.can_see_job_part(v_job.branch_id, v_job.id, ''field''))');

-- Who is told. Someone with an area off at a location hears nothing about it from there.
select pg_temp.swap('app.branch_staff_with(uuid, uuid, text)', 'where sp.tenant_id = p_tenant_id and sp.status = ''active''',
  'where sp.tenant_id = p_tenant_id and sp.status = ''active''
    and not app.staff_area_off_at(p_tenant_id, sp.id, p_branch_id, app.permission_area(p_key))');
select pg_temp.swap('app.job_queue_watchers(uuid, uuid)', 'where sp.tenant_id = p_tenant_id and sp.status = ''active''',
  'where sp.tenant_id = p_tenant_id and sp.status = ''active''
    and not app.staff_area_off_at(p_tenant_id, sp.id, p_branch_id, ''jobs'')');
select pg_temp.swap(x.f::regprocedure, 'app.money_branch_managers(' || x.args || ')',
  'app.money_branch_managers(' || x.args || format(', %L)', x.area), x.times)
from (values ('app.delay_alert_recipients(uuid)', 'j.tenant_id, j.branch_id', 'jobs', 1),
             ('app.complaints_create(jsonb)', 'v_caller.tenant_id, v_branch', 'jobs', 1),
             ('public.complaint_options(uuid)', 'app.current_tenant_id(), p_branch_id', 'jobs', 1),
             ('app.run_complaint_escalation(timestamptz)', 'v_c.tenant_id, v_c.branch_id', 'jobs', 2),
             ('app.money_insert_payment_at(public.jobs, uuid, text, uuid, numeric, text, app.money_collector_t, uuid, text, uuid)', 'p_job.tenant_id, p_branch_id', 'money', 1),
             ('app.run_money_reminders(timestamptz)', 'v_row.tenant_id, sb.branch_id', 'money', 1),
             ('app.run_money_reminders(timestamptz)', 'v_row.tenant_id, v_row.branch_id', 'money', 1)) as x(f, args, area, times);
drop function app.money_branch_managers(uuid, uuid);
select pg_temp.swap('app.delay_alert_recipients(uuid)', 'where r.base_key = ''receptionist''',
  'where r.base_key = ''receptionist'' and not app.staff_area_off_at(j.tenant_id, sp.id, j.branch_id, ''jobs'')');
select pg_temp.swap('app.p4_submit_rating_inner(text, smallint, smallint, smallint, text)',
  'where bm.tenant_id = v_link.tenant_id and bm.is_active and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)',
  'where bm.tenant_id = v_link.tenant_id and bm.is_active and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
        and not app.staff_area_off_at(v_link.tenant_id, bm.staff_id, v_link.branch_id, ''messages'')');
select pg_temp.swap('app.tg_field_vehicle_clash()', 'and (m.branch_id = b.id or m.branch_id = b.parent_branch_id)) bm',
  'and (m.branch_id = b.id or m.branch_id = b.parent_branch_id)
          and not app.staff_area_off_at(new.tenant_id, m.staff_id, new.branch_id, ''jobs'')
          and not app.staff_area_off_at(new.tenant_id, m.staff_id, new.branch_id, ''field'')) bm');

-- Today: "Out now" lists orders (Field and Jobs), sales are Money, ratings are Messages.
select pg_temp.swap('public.today_board(uuid)', 'v_mgr := array(select unnest(app.field_manager_branch_ids()) intersect select unnest(v_visible));',
  'v_mgr := array(select unnest(app.field_manager_branch_ids()) intersect select unnest(v_visible)
                   intersect select unnest(app.visible_branch_ids_for(''jobs'')));');
select pg_temp.swap('public.today_board(uuid)', 'j.branch_id = any (v_mgr) and j.completed_at >= v_start',
  'j.branch_id = any (v_mgr) and j.completed_at >= v_start
            and j.branch_id = any ((select app.visible_branch_ids_for(''money''))::uuid[])');
select pg_temp.swap('public.today_board(uuid)', 'r.branch_id = any (v_visible) and r.created_at >= v_start',
  'r.branch_id = any (v_visible) and r.created_at >= v_start
      and r.branch_id = any ((select app.visible_branch_ids_for(''messages''))::uuid[])');

-- ----------------------------------------------------------------------------------- row rules
-- The rule as its own migration wrote it (without the Support part, which is folded back in below).
create function pg_temp.swap_rule(p_table text, p_rule text, p_from text[], p_to text[])
returns void language plpgsql
set search_path = '' -- so that a rule reads here as it did when its Support part was folded in
as $$
declare
  v_using text;
  v_check text;
begin
  select coalesce(f.source_qual, p.qual), p.with_check into v_using, v_check
  from pg_policies p
  left join app.p4_support_folds f on f.tablename = p.tablename and f.policyname = p.policyname and f.folded_qual = p.qual
  where p.schemaname = 'public' and p.tablename = p_table and p.policyname = p_rule;
  if not found then
    raise exception 'location limits: no rule % on %', p_rule, p_table;
  end if;
  for i in 1 .. cardinality(p_from) loop
    if position(p_from[i] in coalesce(v_using, v_check)) = 0 then
      raise exception 'location limits: rule % does not have "%"', p_rule, p_from[i];
    end if;
    v_using := replace(v_using, p_from[i], p_to[i]);
    v_check := replace(v_check, p_from[i], p_to[i]);
  end loop;
  execute format('alter policy %I on public.%I', p_rule, p_table)
    || case when v_using is not null then format(' using (%s)', v_using) else '' end
    || case when v_check is not null then format(' with check (%s)', v_check) else '' end;
end;
$$;

select pg_temp.swap_rule(r.t, r.p, array['app.visible_branch_ids()'], array[format('app.visible_branch_ids_for(%L)', r.area)])
from (values ('appointment_slots', 'appointment_slots_select', 'jobs'),
             ('recycle_bin', 'recycle_bin_select', 'jobs'),
             ('location_changes', 'location_changes_select', 'jobs'),
             ('ratings', 'ratings_select', 'messages'),
             ('vehicle_branches', 'vehicle_branches_insert', 'field'),
             ('vehicle_branches', 'vehicle_branches_update', 'field'),
             ('external_driver_branches', 'external_driver_branches_insert', 'field'),
             ('external_driver_branches', 'external_driver_branches_update', 'field')) as r(t, p, area);

select pg_temp.swap_rule(r.t, r.p, array['app.visible_branch_ids()'], array['app.fleet_branch_ids()'])
from (values ('vehicle_branches', 'vehicle_branches_select'),
             ('external_driver_branches', 'external_driver_branches_select')) as r(t, p);

-- The "every location" shortcut of the two lists themselves.
select pg_temp.swap_rule(r.t, r.t || '_select',
  array['app.visible_branch_ids()', 'app.has_permission(''access.all_branches''::text)'],
  array['app.fleet_branch_ids()', 'app.sees_every_branch_for(''field'')'])
from (values ('vehicles'), ('external_drivers')) as r(t);
select pg_temp.swap_rule(r.t, r.t || '_update',
  array['app.visible_branch_ids()', 'app.has_permission(''access.all_branches''::text)'],
  array['app.visible_branch_ids_for(''field'')', 'app.sees_every_branch_for(''field'')'])
from (values ('vehicles'), ('external_drivers')) as r(t);

-- Promoter pay and sent announcements, as in the two lists above.
select pg_temp.swap_rule('promoter_pay_lines', 'promoter_pay_lines_select',
  array['( SELECT app.has_permission(''loyalty.manage_settings''::text) AS has_permission)'],
  array['(( SELECT app.has_permission(''loyalty.manage_settings''::text)) AND NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''loyalty''::text))::uuid[]))
          AND (staff_id IS NULL OR NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''earnings''::text))::uuid[]))))']);
select pg_temp.swap_rule('announcements', 'announcements_select',
  array['( SELECT app.has_permission(''messaging.send_announcements''::text) AS has_permission)'],
  array['(( SELECT app.has_permission(''messaging.send_announcements''::text)) AND (branch_ids = ''{}''::uuid[] OR NOT (branch_ids <@ ( SELECT app.area_off_branch_ids(''messages''::text)))))']);

-- An order's late compensation and urgent charge are loyalty rows that whoever sees the order reads.
select pg_temp.swap_rule('compensations', 'compensations_select',
  array['(branch_id = ANY (( SELECT app.branch_ids_with(''jobs.view_queue''::text) AS branch_ids_with)::uuid[]))'],
  array['((branch_id = ANY (( SELECT app.branch_ids_with(''jobs.view_queue''::text))::uuid[])) AND NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''loyalty''::text))::uuid[])))']);
select pg_temp.swap_rule('urgent_surcharges', 'urgent_surcharges_select',
  array['(branch_id = ANY (( SELECT app.queue_branch_ids() AS queue_branch_ids)::uuid[]))'],
  array['((branch_id = ANY (( SELECT app.queue_branch_ids())::uuid[])) AND NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''loyalty''::text))::uuid[])))']);

-- My own orders, for the area each table belongs to.
select pg_temp.swap_rule(r.t, r.t || '_select', array['app.my_job_ids()'], array[format('app.my_job_ids_for(%L)', r.area)])
from (values ('payments', 'money'), ('invoice_rows', 'money'), ('delivery_fees', 'money'), ('job_payment_choices', 'money'),
             ('urgent_surcharges', 'loyalty'), ('tracking_links', 'field')) as r(t, area);

-- A driver's higher cash limit is money, also for whoever sends orders out.
select pg_temp.swap_rule('cash_limit_overrides', 'cash_limit_overrides_select',
  array['(branch_id = ANY (( SELECT app.money_dispatch_branch_ids() AS money_dispatch_branch_ids)::uuid[]))'],
  array['((branch_id = ANY (( SELECT app.money_dispatch_branch_ids())::uuid[])) AND NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''money''::text))::uuid[])))']);

-- The person named to approve somebody's incentives, as above.
select pg_temp.swap_rule(r.t, r.t || '_select',
  array['(staff_id = ANY (( SELECT app.earnings_approvee_ids() AS earnings_approvee_ids)::uuid[]))'],
  array['((staff_id = ANY (( SELECT app.earnings_approvee_ids())::uuid[])) AND NOT (branch_id = ANY (( SELECT app.area_off_branch_ids(''earnings''::text))::uuid[])))'])
from (values ('incentive_lines'), ('incentive_disputes')) as r(t);

select app.p4_mirror_support_reads();

drop function pg_temp.swap(regprocedure, text, text, integer);
drop function pg_temp.swap_rule(text, text, text[], text[]);
