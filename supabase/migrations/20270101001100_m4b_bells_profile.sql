-- M4B, card TC-P22M4-08 (DL-5933) and the two small bells of Phase 1 section 7.10 (DL-5931, DL-5932).
-- 1. A bell when a call-back is due today: for the person who took the entry and the front desk.
-- 2. A phone alert for every new order, for each person who chooses it. Off until then.
-- 3. A person corrects their own name and phone in My profile.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

-- ---------------------------------------------------------------- a call-back is due today
-- A new event in the list of staff alerts (standard 11.3): the bell, and push or email when the company
-- switches them on.
select pg_temp.change_function('app.notification_catalogue()',
  $f$  select * from (values
$f$,
  $f$  select * from (values
    ('jobs.callback_due', false, array['job_number']),
$f$);
-- Orders kept for later are few: this keeps the look every quarter of an hour cheap.
create index jobs_call_back_idx on public.jobs (call_back_on, tenant_id) where is_deferred and completed_at is null and cancelled_at is null;

create function app.run_callback_reminders(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job    record;
  v_person uuid;
  v_n      integer := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended('homedesk.callback_reminders', 0));
  for v_job in
    select j.tenant_id, j.id, j.branch_id, j.job_number, j.first_entry_by, j.call_back_on
    from public.jobs j
    join public.tenant_settings ts on ts.tenant_id = j.tenant_id
    join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'new'
    where j.is_deferred and j.completed_at is null and j.cancelled_at is null
      and j.call_back_on between (p_now at time zone 'UTC')::date - 1 and (p_now at time zone 'UTC')::date + 1
      and j.call_back_on = (p_now at time zone ts.time_zone)::date
      -- From 8 in the morning of the company, so that nobody is told in the night.
      and (p_now at time zone ts.time_zone)::time >= time '08:00'
      and not app.tenant_paused(j.tenant_id)
      and not exists (select 1 from public.notifications n
                      where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id
                        and n.event_key = 'jobs.callback_due' and n.params ->> 'on' = j.call_back_on::text)
  loop
    for v_person in
      select sp.id from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = v_job.first_entry_by and sp.status = 'active'
      union
      select w from app.job_queue_watchers(v_job.tenant_id, v_job.branch_id) w -- the people a new order is told to
    loop
      perform app.notify(v_job.tenant_id, v_person, 'jobs.callback_due',
                         jsonb_build_object('job_number', v_job.job_number, 'on', v_job.call_back_on), 'jobs', v_job.id, '/jobs/' || v_job.id);
    end loop;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function app.run_callback_reminders(timestamptz) from public, anon, authenticated;
comment on function app.run_callback_reminders(timestamptz) is
  'Rings the bell once on the day a call-back is due, from 8 in the morning of the company (DL-5931). Safe to repeat.';
insert into app.job_expectations (job, max_gap) values ('homedesk-callback-reminders', '45 minutes');
select cron.schedule('homedesk-callback-reminders', '*/15 * * * *', $$select app.run_callback_reminders()$$);

-- ---------------------------------------------------------------- a phone alert for every new order
alter table public.staff_profiles add column new_order_alert_since timestamptz;
comment on column public.staff_profiles.new_order_alert_since is
  'Since when this person gets a phone alert for every new order; empty: the bell only (DL-5932). Each person chooses it.';
select pg_temp.change_function('app.tg_staff_profiles_own_choices()',
  $f$          or new.rail_tone is distinct from old.rail_tone) then$f$,
  $f$          or new.new_order_alert_since is distinct from old.new_order_alert_since
          or new.rail_tone is distinct from old.rail_tone) then$f$);
-- Push is off for new orders unless the company switches it on for everybody (standard 11.3). This adds one
-- person's own choice; the company's switch for all push alerts still comes first.
create function app.new_order_alert_on(p_tenant uuid, p_staff uuid, p_event text, p_at timestamptz) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_event = 'jobs.new_job'
     and exists (select 1 from public.staff_profiles sp
                 where sp.tenant_id = p_tenant and sp.id = p_staff and sp.new_order_alert_since < p_at)
     and coalesce((select ts.is_push_notifications_on from public.tenant_settings ts where ts.tenant_id = p_tenant), true);
$$;
revoke all on function app.new_order_alert_on(uuid, uuid, text, timestamptz) from public, anon, authenticated;
comment on function app.new_order_alert_on(uuid, uuid, text, timestamptz) is
  'True when this person chose a phone alert for every new order before the moment given (DL-5932).';
select pg_temp.change_function('app.notify(uuid, uuid, text, jsonb, text, uuid, text)',
  $f$    v_push_on := app.notification_channel_on(p_tenant_id, p_event_key, 'push');$f$,
  $f$    v_push_on := app.notification_channel_on(p_tenant_id, p_event_key, 'push')
                 or app.new_order_alert_on(p_tenant_id, p_recipient_staff_id, p_event_key, now());$f$);
select pg_temp.change_function('public.push_take_due(uuid, integer)',
  $f$      and app.notification_channel_on(n.tenant_id, n.event_key, 'push')$f$,
  $f$      and (app.notification_channel_on(n.tenant_id, n.event_key, 'push')
           or app.new_order_alert_on(n.tenant_id, n.recipient_staff_id, n.event_key, n.created_at))$f$);

create function app.save_my_new_order_alert(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me uuid := app.current_staff_id();
begin
  if v_me is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if jsonb_typeof(p -> 'on') is distinct from 'boolean' then
    perform app.admin_fail('value_invalid', 'Choose on or off.', '22023');
  end if;
  -- Orders from before the choice stay on the bell; choosing it twice changes nothing.
  update public.staff_profiles set new_order_alert_since = case when (p ->> 'on')::boolean then now() end
  where tenant_id = app.current_tenant_id() and id = v_me and (new_order_alert_since is not null) <> (p ->> 'on')::boolean;
  return jsonb_build_object('on', (p ->> 'on')::boolean);
end;
$$;
revoke all on function app.save_my_new_order_alert(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------- a person's own name and phone
-- A number that signs somebody in at another company is refused by the staff table itself
-- (staff_profiles_mobile_sign_in, TC-P22M4-14); this door adds the rule inside one company.
create function app.save_my_details(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me      uuid := app.current_staff_id();
  v_tenant  uuid := app.current_tenant_id();
  v_name    text := btrim(regexp_replace(coalesce(p ->> 'full_name', ''), '\s+', ' ', 'g'));
  v_code    text := app.tenant_phone_country_code(v_tenant);
  v_mobile  text := app.normalise_phone(btrim(coalesce(p ->> 'mobile', '')), v_code);
  v_old     public.staff_profiles;
begin
  if v_me is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  select * into v_old from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_me for update;
  if char_length(v_name) not between 2 and 120 then
    perform app.admin_fail('name_invalid', 'Give a full name of 2 to 120 characters.');
  end if;
  if v_mobile is null or not app.phone_is_valid(v_mobile, v_code) then
    perform app.admin_fail('mobile_invalid', 'Give a valid mobile number.');
  end if;
  -- A mobile can be a sign-in name (standard 6.1 section 5.3), and one that two people have signs in neither.
  if v_mobile is distinct from v_old.mobile then
    perform pg_advisory_xact_lock(hashtextextended('homedesk.staff_mobile:' || v_mobile, 0));
    if exists (select 1 from public.staff_profiles s
               where s.tenant_id = v_tenant and s.mobile = v_mobile and s.id <> v_me and s.status <> 'disabled') then
      perform app.admin_fail('mobile_taken', 'Another person of the company has this mobile number.');
    end if;
  end if;
  update public.staff_profiles set full_name = v_name, mobile = v_mobile
  where tenant_id = v_tenant and id = v_me and (full_name, mobile) is distinct from (v_name, v_mobile);
  return jsonb_build_object('staff_id', v_me, 'full_name', v_name, 'mobile', v_mobile);
end;
$$;
revoke all on function app.save_my_details(jsonb) from public, anon, authenticated;
select pg_temp.change_function('public.admin_action(uuid, inet, text, jsonb)',
  $f$    when 'copy_role' then$f$,
  $f$    when 'save_my_details' then v_out := app.save_my_details(v);
    when 'save_my_new_order_alert' then v_out := app.save_my_new_order_alert(v);
    when 'copy_role' then$f$);
-- The bell about changed contact details opened a page that does not exist.
select pg_temp.change_function('app.tg_staff_contact_changed()', $f$'/profile'$f$, $f$'/me'$f$);

-- All files may run in one session: the helpers of this file end with it.
drop function pg_temp.change_function(regprocedure, text, text, integer);
