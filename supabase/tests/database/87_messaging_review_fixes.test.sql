-- Messaging: fixes after the independent review of PR 20 (B1, S1 to S4).
begin;
\ir _fixtures.psql

select plan(25);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_out jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  v_out := public.messaging_action(v_session, '198.51.100.41'::inet, p_action, p_args);
  return coalesce(v_out -> 'data', '{}'::jsonb);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('request.jwt.claims', '', true);
  return jsonb_build_object('key', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;

create function pg_temp.panel(p_user uuid, p_job uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.messaging_job_panel(p_job);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create function pg_temp.new_job(p_ws uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v_entry jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  perform set_config('role', 'service_role', true);
  v_entry := public.create_first_entry(jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
    'mobile', p_mobile, 'customer_name', 'Review Fix', 'order_source', 'phone', 'needs_text', 'Review fix test',
    'requested_on', to_char(now() at time zone 'Asia/Kolkata', 'YYYY-MM-DD'),
    'new_address', jsonb_build_object('address_text', '7 Review Road', 'pin_code', '682020')));
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return (v_entry -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

create function pg_temp.to_stage(p_job uuid, p_tag text) returns void
language sql as $$
  update public.jobs j set is_pending_lead = false,
    stage_id = (select s.id from public.workspace_stages s where s.tenant_id = j.tenant_id
                and s.workspace_id = j.workspace_id and s.tag = p_tag),
    completed_at = case when p_tag = 'completed' then now() end
  where j.id = p_job
$$;

create function pg_temp.unread(p_job uuid) returns integer
language sql as $$
  select count(*)::int from public.notifications n where n.record_type = 'jobs' and n.record_id = p_job
    and n.read_at is null and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')
$$;

create temp table t (name text primary key, id uuid);
insert into t values ('lead1', pg_temp.new_job(:ws_pd, '9811100871'));
insert into t values ('lead2', pg_temp.new_job(:ws_pd, '9811100872'));
insert into t values ('visit', pg_temp.new_job(:ws_iv, '9811100873'));

-- ----------------------------------------------------------------- B1: low rating alert, no stars
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
update public.rating_viewers set is_enabled = false where tenant_id = :tenant_a;
select pg_temp.to_stage((select id from t where name = 'visit'), 'completed');
create temp table l1 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'visit'))) as v;
select is(public.submit_rating((select v ->> 'rating_token' from l1), null, null, 1::smallint, null) ->> 'state',
  'thanks', 'a 1-star rating is accepted');
select is((select count(*)::int from public.notifications where event_key = 'messaging.low_rating'
           and record_id = (select id from t where name = 'visit') and recipient_staff_id = :a_manager), 1,
  'the branch manager is still told about the bad job');
select is((select count(*)::int from public.notifications where event_key = 'messaging.low_rating'
           and record_id = (select id from t where name = 'visit') and params ? 'stars'), 0,
  'with "Named people" on, the alert carries no stars to people not named');
select is((select params from public.notifications where event_key = 'messaging.low_rating'
           and record_id = (select id from t where name = 'visit') and recipient_staff_id = :a_manager),
  jsonb_build_object('job_number', (select job_number from public.jobs where id = (select id from t where name = 'visit'))),
  'the alert names only the job');

-- ----------------------------------------------------------------- S1: replaced links say so
create temp table l2 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'lead2'))) as v;
select is((select v ->> 'key' from l2), 'rating_not_ready', 'sanity: no rating link before Completed');
select pg_temp.to_stage((select id from t where name = 'lead2'), 'completed');
create temp table l3 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'lead2'))) as v;
create temp table l4 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'lead2'))) as v;
select is(public.rating_page((select v ->> 'rating_token' from l3)) ->> 'state', 'replaced',
  'the older link''s page says a newer link was sent');
select is(public.submit_rating((select v ->> 'rating_token' from l3), 5::smallint, 5::smallint, null, null) ->> 'state',
  'replaced', 'and it cannot be submitted');
select is(public.rating_page((select v ->> 'rating_token' from l4)) ->> 'state', 'open', 'the newest link works');
select is(pg_temp.panel(:a_reception, (select id from t where name = 'lead2')) -> 'rating_link' ->> 'state', 'open',
  'the panel knows a link is open, so the screen can ask before replacing it');

-- ----------------------------------------------------------------- S2: notices end with the lead
select ok(pg_temp.unread((select id from t where name = 'lead1')) > 0, 'a new pending lead has unread notices');
select pg_temp.to_stage((select id from t where name = 'lead1'), 'new');
select is(pg_temp.unread((select id from t where name = 'lead1')), 0,
  'once the lead is confirmed, nobody''s alert or push points at it any more');
select is(pg_temp.unread((select id from t where name = 'lead2')), 0, 'the same for a lead that moved on');
insert into t values ('lead3', pg_temp.new_job(:ws_pd, '9811100874'));
select ok(pg_temp.unread((select id from t where name = 'lead3')) > 0, 'sanity: the third lead has unread notices');
select ok(app.run_pending_lead_auto_cancel(now() + interval '2 days') >= 1, 'the nightly auto-cancel runs');
select is(pg_temp.unread((select id from t where name = 'lead3')), 0, 'an auto-cancelled lead''s notices are cleared too');
select is((select count(*)::int from public.notifications n join public.jobs j on j.id = n.record_id
           where n.read_at is null and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')
             and (not j.is_pending_lead or j.cancelled_at is not null)), 0,
  'no unread pending-lead notice anywhere points at a lead that stopped waiting');

-- ----------------------------------------------------------------- S3: {amount due}
select is(app.message_amount_due((select j from public.jobs j where j.job_number = 'LS-000001' and j.tenant_id = :tenant_a)),
  '₹750.00', '{amount due} is the bill''s balance: 1,000 + 50 fee - 300 paid');
select is(app.message_amount_due((select j from public.jobs j where j.job_number = 'PD-000001' and j.tenant_id = :tenant_a)),
  '₹750.00', 'a job in a trip shows the trip''s bill');
select is(app.message_amount_due((select j from public.jobs j where j.id = (select id from t where name = 'lead1'))),
  null, 'blank while the bill has no amount, so the screen lists it');

-- ----------------------------------------------------------------- S3: {tracking link}
update public.message_templates set message_text = 'On the way: {tracking link}', is_active = true
where tenant_id = :tenant_a and workspace_id = :ws_pd and when_used = 'dispatched_tracking';
create temp table tr0 as select pg_temp.door(:a_manager, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'lead1'),
  'template_id', (select id from public.message_templates where tenant_id = :tenant_a and workspace_id = :ws_pd
                  and when_used = 'dispatched_tracking'))) as v;
select is((select v ->> 'key' from tr0), 'link_not_ready', 'no tracking link before the order goes out');
update public.jobs set driver_staff_id = :a_field1 where id = (select id from t where name = 'lead1');
select pg_temp.with_bill((select id from t where name = 'lead1'));
select pg_temp.to_stage((select id from t where name = 'lead1'), 'dispatched');
select is((select count(*)::int from public.notifications where event_key = 'jobs.job_dispatched'
           and record_id = (select id from t where name = 'lead1') and recipient_staff_id = :a_field1), 1,
  'the staff driver is told the order was dispatched');
create temp table tr1 as select pg_temp.door(:a_manager, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'lead1'),
  'template_id', (select id from public.message_templates where tenant_id = :tenant_a and workspace_id = :ws_pd
                  and when_used = 'dispatched_tracking'))) as v;
select is((select count(*)::int from public.tracking_links
           where token_hash = extensions.digest((select v ->> 'tracking_token' from tr1), 'sha256')
             and revoked_at is null), 1,
  'the tracking message gets a fresh field tracking link (only its hash kept)');
select is(pg_temp.panel(:a_manager, (select id from t where name = 'lead1')) ->> 'tracking_link_live', 'true',
  'the panel knows a tracking link is live, so the screen can ask before replacing it');

-- ----------------------------------------------------------------- S4: "Job dispatched to you"
select pg_temp.to_stage(pg_temp_id, 'dispatched') from (select id as pg_temp_id from public.jobs
  where job_number = 'LS-000001' and tenant_id = :tenant_a) x;
select is((select count(*)::int from public.notifications n
           where n.event_key = 'jobs.job_dispatched'
             and n.record_id = (select id from public.jobs where job_number = 'LS-000001' and tenant_id = :tenant_a)
             and n.recipient_staff_id in (select a.staff_id from public.job_assignments a
                                          where a.job_id = n.record_id and a.removed_at is null)),
  (select count(*)::int from public.job_assignments a
   where a.job_id = (select id from public.jobs where job_number = 'LS-000001' and tenant_id = :tenant_a)
     and a.removed_at is null),
  'everyone on the job is told it was dispatched');
select is((select count(*)::int from public.notifications n
           where n.event_key = 'jobs.job_dispatched' and n.tenant_id <> :tenant_a
             and n.record_id = (select id from public.jobs where job_number = 'LS-000001' and tenant_id = :tenant_a)), 0,
  'and nobody of another company');

select * from finish();
rollback;
