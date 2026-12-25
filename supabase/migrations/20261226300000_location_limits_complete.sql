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

-- Jobs.
select pg_temp.swap('app.msg_can_message(public.jobs)', 'app.can_see_branch(p_job.branch_id)', 'app.can_see_branch_for(p_job.branch_id, ''jobs'')');
select pg_temp.swap('public.locate_job(uuid)', 'app.can_see_branch(c.branch_id)', 'app.can_see_branch_for(c.branch_id, ''jobs'')');
select pg_temp.swap('public.appointment_free_slots(uuid, uuid, date)', 'app.can_see_branch(p_branch_id)', 'app.can_see_branch_for(p_branch_id, ''jobs'')');
select pg_temp.swap('public.appointments_calendar(uuid, uuid, date, integer)', 'app.can_see_branch(p_branch_id)', 'app.can_see_branch_for(p_branch_id, ''jobs'')');

-- Loyalty.
select pg_temp.swap('app.offers_decide_compensation(jsonb, boolean)', 'app.can_see_branch(v_comp.branch_id)', 'app.can_see_branch_for(v_comp.branch_id, ''loyalty'')');
select pg_temp.swap('public.points_for_job(uuid)', 'app.can_see_branch(v_job.branch_id)', 'app.can_see_branch_for(v_job.branch_id, ''loyalty'')');
select pg_temp.swap('public.memberships_for_job(uuid)', 'app.can_see_branch(v_job.branch_id)', 'app.can_see_branch_for(v_job.branch_id, ''loyalty'')');

-- Staff pay.
select pg_temp.swap('app.driver_pay_can_assign(uuid, uuid, uuid)', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''earnings'')', 2);
select pg_temp.swap('public.driver_pay_profiles()', 'app.visible_branch_ids()', 'app.visible_branch_ids_for(''earnings'')');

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

select pg_temp.swap('public.messaging_job_panel(uuid)', 'v_rating.id is not null and app.can_view_ratings()',
  'v_rating.id is not null and app.can_view_ratings() and not app.is_area_off_at(v_job.branch_id, ''messages'')');

-- Field work: a branch manager's own branches.
select pg_temp.swap('app.field_manager_branch_ids()', 'where sp.user_id = (select auth.uid()) and sp.status = ''active'')',
  'where sp.user_id = (select auth.uid()) and sp.status = ''active''
       and not (b.id = any ((select app.excluded_branch_ids(''field''))::uuid[])))');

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
returns void language plpgsql as $$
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

select app.p4_mirror_support_reads();

drop function pg_temp.swap(regprocedure, text, text, integer);
drop function pg_temp.swap_rule(text, text, text[], text[]);
