-- Offline mode (Phase 3 step 15; cards TC-P3M15-01 to 05; DL-1570 to DL-1589): the company switch
-- (Owner only, off by default), what the phone keeps (own open jobs only, nothing while off), the
-- server-only door replaying offline changes as the person's live session (every rule again), a
-- resend recognised by its id, the latest-wins rule both ways with the overwritten change kept, a
-- payment never doubled and never lost from view, the conflict review, append-only receipts, and
-- two-company separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

-- One action through the offline door as the server calls it: 'ok' plus the result, or the rule
-- key (HINT), else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare
  v_session uuid := gen_random_uuid();
  v_out jsonb; v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v_out := public.offline_action(v_session, '198.18.0.15', p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok ' || (v_out -> 'data')::text;
end;
$$;

-- The outcome of one offline change ('applied', 'overwritten', 'refused' plus key), or the refusal.
create function pg_temp.sync(p_user uuid, p_change jsonb) returns text
language plpgsql as $$
declare v text := pg_temp.door(p_user, 'sync', p_change); v_j jsonb;
begin
  if v not like 'ok %' then return v; end if;
  v_j := substr(v, 4)::jsonb;
  return (v_j ->> 'outcome') || coalesce(' ' || (v_j ->> 'key'), '') || case when (v_j ->> 'repeated')::boolean then ' repeated' else '' end
         || case when (v_j ->> 'conflict')::boolean then ' conflict' else '' end;
end;
$$;

create function pg_temp.read_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A change from a phone. p_owner is who the phone says made it.
create function pg_temp.change(p_kind text, p_job uuid, p_owner uuid, p_at timestamptz, p_extra jsonb default '{}')
returns jsonb
language sql as $$
  select jsonb_build_object('client_change_id', gen_random_uuid(), 'owner_staff_id', p_owner, 'kind', p_kind,
                            'job_id', p_job, 'changed_offline_at', p_at) || p_extra
$$;

create function pg_temp.tag_of(p_job uuid) returns text
language sql as $$ select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = p_job $$;

-- A fresh open job of tenant A assigned to field staff 2, with an invoice of 1,000.
create function pg_temp.offline_job(p_number text) returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                           needs_text, stage_id, stage_changed_at, first_entry_by, created_by)
  select w.tenant_id, 'd1b00000-0000-4000-8000-000000000001', w.id, p_number,
         (select c.id from public.customers c where c.tenant_id = w.tenant_id order by c.created_at limit 1),
         'phone', current_date - 1, 'Offline test job',
         (select s.id from public.workspace_stages s where s.workspace_id = w.id and s.tag = 'new'), now() - interval '3 hours',
         'd1c00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000001'
  from public.workspaces w where w.id = 'd1a00000-0000-4000-8000-000000000002'
  returning id into v_id;
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
  select j.tenant_id, j.id, 'd1c00000-0000-4000-8000-000000000007', 'assigned', false, j.created_by from public.jobs j where j.id = v_id;
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                   request_key, created_by)
  select j.tenant_id, j.branch_id, j.id, j.id, 'invoice', 'OF-' || p_number, 1000, current_date, gen_random_uuid(), j.created_by
  from public.jobs j where j.id = v_id;
  return v_id;
end;
$$;

create temp table t (k text primary key, v uuid);
insert into t values ('j1', pg_temp.offline_job('OF-000001')), ('j2', pg_temp.offline_job('OF-000002')),
                     ('j3', pg_temp.offline_job('OF-000003')), ('j4', pg_temp.offline_job('OF-000004'));
insert into t values ('cash', (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'cash'));
insert into t values ('pay_later', (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'));
create function pg_temp.v(p text) returns uuid language sql as $$ select v from t where k = p $$;

-- ---------------------------------------------------------------------------------------------
-- 1. Rights: only the server reaches the door; the reads need a sign-in.
-- ---------------------------------------------------------------------------------------------
select ok(not has_function_privilege('authenticated', 'public.offline_action(uuid, inet, text, jsonb)', 'execute'),
          'nobody signed in can call the offline door directly');
select ok(not has_function_privilege('anon', 'public.field_offline_pack()', 'execute'),
          'a visitor who is not signed in cannot read the offline jobs');
select ok(not has_function_privilege('authenticated', 'app.offline_apply(jsonb)', 'execute'),
          'nobody signed in can call the replay itself');
select is(pg_temp.read_as(:a_field2, $$insert into public.offline_changes (tenant_id, branch_id, job_id, client_change_id, change_kind,
            payload, changed_offline_at, outcome, created_by) values ('d1000000-0000-4000-8000-000000000000',
            'd1b00000-0000-4000-8000-000000000001', (select v from t where k = 'j1'), gen_random_uuid(), 'start', '{}', now(),
            'applied', 'd1c00000-0000-4000-8000-000000000007') returning 'x'$$), 'error 42501',
          'nobody signed in can write a receipt');
select is(pg_temp.read_as(:a_field2, $$update public.offline_conflicts set reviewed_at = now() returning 'x'$$), 'error 42501',
          'nobody signed in can change a conflict directly');

-- ---------------------------------------------------------------------------------------------
-- 2. The company switch: off by default, Owner only.
-- ---------------------------------------------------------------------------------------------
select is((select is_offline_mode_on from public.tenant_settings where tenant_id = :tenant_a), false,
          'offline mode is off by default');
select is(pg_temp.read_as(:a_field2, 'select public.field_offline_pack() ->> ''enabled'''), 'false',
          'while off, the phone keeps nothing');
select is(pg_temp.read_as(:a_field2, 'select public.field_offline_pack() -> ''jobs'''), null,
          'while off, no job is given to the phone');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j1'), :a_field2, now())), 'offline_off',
          'while off, an offline change is refused (and stays on the phone)');
select is(pg_temp.door(:a_manager, 'save_settings', '{"is_on": true}'), 'not_allowed',
          'the branch manager cannot switch offline mode');
select is(pg_temp.door(:a_field2, 'save_settings', '{"is_on": true}'), 'not_allowed',
          'field staff cannot switch offline mode');
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_on": "yes"}'), 'value_invalid', 'the switch takes on or off only');
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_on": true}'), 'ok {"is_on": true}', 'the Owner switches it on');
select is((select is_offline_mode_on from public.tenant_settings where tenant_id = :tenant_b), false,
          'the other company is not changed');

-- ---------------------------------------------------------------------------------------------
-- 3. What the phone keeps: the person's own open jobs only.
-- ---------------------------------------------------------------------------------------------
select ok(pg_temp.read_as(:a_field2, 'select public.field_offline_pack()::text') like '%OF-000001%',
          'field staff 2 keeps their own job');
select ok(pg_temp.read_as(:a_field1, 'select public.field_offline_pack()::text') not like '%OF-000001%',
          'field staff 1 does not get a job they are not on');
select is(pg_temp.read_as(:b_field, 'select public.field_offline_pack() ->> ''enabled'''), 'false',
          'the other company (switch off) keeps nothing');
select ok(pg_temp.read_as(:a_field2, 'select public.field_offline_pack()::text') not like '%TD-000001%',
          'no job of another company is ever given');
select ok(pg_temp.read_as(:a_field2, $$select (public.field_offline_pack() -> 'modes')::text$$) not like '%Pay Later%',
          'Pay Later is not offered offline');

-- ---------------------------------------------------------------------------------------------
-- 4. Replay as the live session, every rule again; a resend is recognised.
-- ---------------------------------------------------------------------------------------------
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j1'), :a_field1, now())), 'not_yours',
          'a change the phone says someone else made is refused');
select is(pg_temp.sync(:a_field1, pg_temp.change('start', pg_temp.v('j1'), :a_field1, now())), 'not_found',
          'a job the person is not on is refused');
select is(pg_temp.sync(:b_field, pg_temp.change('start', pg_temp.v('j1'), :b_field, now())), 'offline_off',
          'the other company has offline mode off: its staff cannot send anything');
update public.tenant_settings set is_offline_mode_on = true where tenant_id = :tenant_b;
select is(pg_temp.sync(:b_field, pg_temp.change('start', pg_temp.v('j1'), :b_field, now())), 'not_found',
          'with it on there, a job of another company is still refused');
update public.tenant_settings set is_offline_mode_on = false where tenant_id = :tenant_b;
select is((select count(*) from public.offline_changes where job_id = pg_temp.v('j1')), 0::bigint,
          'refusals before the job is known leave no receipt');
select is(pg_temp.sync(:a_field2, pg_temp.change('cash_handover', pg_temp.v('j1'), :a_field2, now())), 'value_invalid',
          'a cash handover is never taken offline');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j1'), :a_field2, null)), 'value_invalid',
          'a change without its time is refused');

insert into t values ('k1', gen_random_uuid());
create function pg_temp.start1() returns jsonb language sql as $$
  select jsonb_build_object('client_change_id', (select v from t where k = 'k1'),
    'owner_staff_id', 'd1c00000-0000-4000-8000-000000000007', 'kind', 'start', 'job_id', (select v from t where k = 'j1'),
    'changed_offline_at', now() - interval '20 minutes',
    'base_stage_changed_at', (select stage_changed_at from public.jobs where id = (select v from t where k = 'j1')))
$$;
select is(pg_temp.sync(:a_field2, pg_temp.start1()), 'applied', 'a start made offline is applied');
select is(pg_temp.tag_of(pg_temp.v('j1')), 'in_progress', 'the job is In progress');
select is(pg_temp.sync(:a_field2, pg_temp.start1()), 'applied repeated', 'the same change sent again is recognised');
select is((select count(*) from public.job_stage_history h where h.job_id = pg_temp.v('j1')
             and h.to_stage_id = (select stage_id from public.jobs where id = pg_temp.v('j1'))), 1::bigint,
          'and changes nothing the second time');
select is(pg_temp.sync(:a_field1, pg_temp.start1() || jsonb_build_object('owner_staff_id', :a_field1)), 'request_key_used',
          'another person cannot use the same change id');
select is((select outcome || ' ' || change_kind || ' ' || (created_by = :a_field2)::text from public.offline_changes
           where client_change_id = pg_temp.v('k1')), 'applied start true', 'one receipt, kept with who sent it');
select ok((select changed_offline_at < synced_at from public.offline_changes where client_change_id = pg_temp.v('k1')),
          'the receipt keeps when it was made and when it arrived');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j1'), :a_field2, now() - interval '10 minutes')),
          'applied already_done', 'a second start of a started job needs nothing');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j2'), :a_field2, now() + interval '3 days',
                                                 jsonb_build_object('base_stage_changed_at',
                                                   (select stage_changed_at from public.jobs where id = pg_temp.v('j2'))))),
          'applied', 'a phone clock ahead of the server is accepted');
select ok((select changed_offline_at <= now() and payload ? 'phone_time' from public.offline_changes
           where job_id = pg_temp.v('j2') order by synced_at desc limit 1),
          'but counted as made when it arrived (the phone''s own time is kept)');

-- ---------------------------------------------------------------------------------------------
-- 5. Latest wins, both ways; the change that lost is kept for review.
-- ---------------------------------------------------------------------------------------------
-- (a) The desk moved j3 after the phone's change was made: the desk's change is later and stays.
-- (The desk's change is stood in for by its time: the job's stage changed 5 minutes ago.)
update public.jobs set stage_changed_at = now() - interval '5 minutes'
where id = pg_temp.v('j3');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j3'), :a_field2, now() - interval '30 minutes',
                                                 jsonb_build_object('base_stage_changed_at', now() - interval '3 hours'))),
          'overwritten conflict', 'a stage change made before a later desk change loses');
select is(pg_temp.tag_of(pg_temp.v('j3')), 'new', 'the later stage stays');
select is((select change_kind || ' ' || (overwritten_value ->> 'stage_tag') || ' > ' || (winning_value ->> 'stage_tag')
           from public.offline_conflicts where job_id = pg_temp.v('j3')), 'stage in_progress > new',
          'the lost change is kept in the conflict log');
-- (b) The desk moved j4 BEFORE the phone's change: the phone's change is later and wins.
update public.jobs set stage_changed_at = now() - interval '50 minutes'
where id = pg_temp.v('j4');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j4'), :a_field2, now() - interval '10 minutes',
                                                 jsonb_build_object('base_stage_changed_at', now() - interval '3 hours'))),
          'applied conflict', 'a stage change made after the desk change wins');
select is(pg_temp.tag_of(pg_temp.v('j4')), 'in_progress', 'the phone''s stage is saved');
select is((select (overwritten_value ->> 'stage_tag') || ' > ' || (winning_value ->> 'stage_tag')
           from public.offline_conflicts where job_id = pg_temp.v('j4')), 'new > in_progress',
          'and the desk''s replaced stage is kept for review');

-- Notes: the same rule.
select is(pg_temp.sync(:a_field2, pg_temp.change('note', pg_temp.v('j1'), :a_field2, now() - interval '9 minutes',
                                                 jsonb_build_object('note', 'Left with neighbour', 'base_note', null))),
          'applied', 'a proof note made offline is saved');
select is((select proof_note from public.jobs where id = pg_temp.v('j1')), 'Left with neighbour', 'the note is on the job');
select is(pg_temp.sync(:a_field2, pg_temp.change('note', pg_temp.v('j1'), :a_field2, now() - interval '8 hours',
                                                 jsonb_build_object('note', 'Old note', 'base_note', null))),
          'overwritten conflict', 'an older offline note does not replace a newer one');
select is((select proof_note from public.jobs where id = pg_temp.v('j1')), 'Left with neighbour', 'the newer note stays');
select is(pg_temp.sync(:a_field2, pg_temp.change('note', pg_temp.v('j1'), :a_field2, now(),
                                                 jsonb_build_object('note', repeat('x', 1001)))),
          'note_too_long', 'a note over 1000 characters is refused');

-- ---------------------------------------------------------------------------------------------
-- 6. Payments: added, never doubled, never lost from view.
-- ---------------------------------------------------------------------------------------------
insert into t values ('p1', gen_random_uuid());
create function pg_temp.pay1() returns jsonb language sql as $$
  select jsonb_build_object('client_change_id', (select v from t where k = 'p1'),
    'owner_staff_id', 'd1c00000-0000-4000-8000-000000000007', 'kind', 'payment', 'job_id', (select v from t where k = 'j1'),
    'changed_offline_at', now() - interval '7 minutes', 'payment_kind', 'final', 'amount', '400',
    'payment_mode_id', (select v from t where k = 'cash'))
$$;
select is(pg_temp.sync(:a_field2, pg_temp.pay1()), 'applied', 'a payment made offline is recorded');
select is((select count(*) || ' ' || sum(amount) || ' ' || bool_and(not is_desk_collection) || ' ' || bool_and(collected_by_staff_id = :a_field2)
           from public.payments where job_id = pg_temp.v('j1')), '1 400.00 true true',
          'as a field collection by the person, in their cash in hand');
select is((select count(*) from public.payments where request_key = pg_temp.v('p1')), 1::bigint,
          'the change id is the payment''s one-time key');
select is(pg_temp.sync(:a_field2, pg_temp.pay1()), 'applied repeated', 'the same payment sent again is recognised');
select is(pg_temp.sync(:a_field2, pg_temp.pay1() || '{"amount": "999"}'), 'applied repeated',
          'even when the resend was tampered with');
select is((select count(*) || ' ' || sum(amount) from public.payments where job_id = pg_temp.v('j1')), '1 400.00',
          'one payment of 400, never two');
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now() - interval '6 minutes',
                                                 jsonb_build_object('payment_kind', 'final', 'amount', '700',
                                                                    'payment_mode_id', pg_temp.v('cash')))),
          'refused more_than_due conflict', 'a payment above what is due is refused');
select is((select count(*) || ' ' || sum(amount) from public.payments where job_id = pg_temp.v('j1')), '1 400.00',
          'and nothing is recorded');
select is((select change_kind || ' ' || (overwritten_value ->> 'amount') || ' ' || (winning_value ->> 'refused')
           from public.offline_conflicts where job_id = pg_temp.v('j1') and change_kind = 'payment'),
          'payment 700 more_than_due', 'but the money taken is kept in the conflict log for the manager');
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now(),
                                                 jsonb_build_object('payment_kind', 'final', 'amount', '10',
                                                                    'payment_mode_id', pg_temp.v('pay_later')))),
          'refused online_only_mode conflict', 'Pay Later is never taken offline');
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now(),
                                                 jsonb_build_object('payment_kind', 'refund', 'amount', '10',
                                                                    'payment_mode_id', pg_temp.v('cash')))),
          'value_invalid', 'a refund is never taken offline');
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now(),
                                                 jsonb_build_object('payment_kind', 'final', 'amount', '-5',
                                                                    'payment_mode_id', pg_temp.v('cash')))),
          'value_invalid', 'a negative amount is refused');

-- Complete with the rest of the money.
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now() - interval '2 minutes',
                                                 jsonb_build_object('payment_kind', 'final', 'amount', '600',
                                                                    'payment_mode_id', pg_temp.v('cash')))),
          'applied', 'the rest of the bill is recorded');
select is(pg_temp.sync(:a_field2, pg_temp.change('complete', pg_temp.v('j1'), :a_field2, now() - interval '1 minute',
                                                 jsonb_build_object('base_stage_changed_at',
                                                   (select stage_changed_at from public.jobs where id = pg_temp.v('j1'))))),
          'applied', 'Completed made offline is applied, with the completion rules');
select is(pg_temp.tag_of(pg_temp.v('j1')), 'completed', 'the job is completed');
select is(pg_temp.sync(:a_field2, pg_temp.change('payment', pg_temp.v('j1'), :a_field2, now(),
                                                 jsonb_build_object('payment_kind', 'advance', 'amount', '50',
                                                                    'payment_mode_id', pg_temp.v('cash')))),
          'refused job_ended conflict', 'money for a completed job is refused and kept for review');

-- A payment taken on a job that was taken off the person while the phone was offline (review B2):
-- nothing is recorded, but the receipt and the manager's review row keep the money in view.
insert into t values ('j5', pg_temp.offline_job('OF-000005'));
select ok(pg_temp.read_as(:a_field2, 'select public.field_offline_pack()::text') like '%OF-000005%',
          'the job was on the phone when it went offline');
update public.job_assignments set removed_at = now(), removed_by = 'd1c00000-0000-4000-8000-000000000001'
where job_id = pg_temp.v('j5') and staff_id = :a_field2;
insert into t values ('p5', gen_random_uuid());
create function pg_temp.pay5() returns jsonb language sql as $$
  select jsonb_build_object('client_change_id', (select v from t where k = 'p5'),
    'owner_staff_id', 'd1c00000-0000-4000-8000-000000000007', 'kind', 'payment', 'job_id', (select v from t where k = 'j5'),
    'changed_offline_at', now() - interval '20 minutes', 'payment_kind', 'final', 'amount', '450',
    'payment_mode_id', (select v from t where k = 'cash'), 'reference', 'UPI-55')
$$;
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j5'), :a_field2, now())), 'not_found',
          'a start on a job taken off the person is refused, with no record');
select is(pg_temp.sync(:a_field2, pg_temp.pay5()), 'refused not_on_job conflict',
          'a payment on a job taken off the person is refused but kept');
select is((select count(*) from public.payments where job_id = pg_temp.v('j5')), 0::bigint, 'no payment is recorded');
select is((select outcome || ' ' || outcome_key || ' ' || (payload ->> 'amount') || ' ' || (conflict_id is not null)::text
           from public.offline_changes where client_change_id = pg_temp.v('p5')), 'refused not_on_job 450 true',
          'one receipt, pointing at the review row');
select is((select count(*) || ' ' || max(overwritten_value ->> 'amount') || ' ' || max(overwritten_value ->> 'reference')
                  || ' ' || max(winning_value ->> 'refused')
           from public.offline_conflicts where job_id = pg_temp.v('j5') and change_kind = 'payment'),
          '1 450 UPI-55 not_on_job', 'one review row with the amount, the reference and the reason');
select is(pg_temp.sync(:a_field2, pg_temp.pay5()), 'refused not_on_job repeated conflict',
          'sent again, it is answered from the receipt');
select is((select count(*) from public.offline_conflicts where job_id = pg_temp.v('j5')), 1::bigint,
          'and nothing is written twice');
select ok(pg_temp.read_as(:a_manager, 'select public.offline_conflict_list()::text') like '%OF-000005%',
          'the branch manager sees the money to follow up');
select ok(pg_temp.read_as(:b_owner, 'select public.offline_conflict_list(true)::text') not like '%OF-000005%',
          'another company does not');
update public.tenant_settings set is_offline_mode_on = true where tenant_id = :tenant_b;
select is(pg_temp.sync(:b_field, pg_temp.change('payment', pg_temp.v('j5'), :b_field, now(),
                                                jsonb_build_object('payment_kind', 'final', 'amount', '10',
                                                                   'payment_mode_id', pg_temp.v('cash')))), 'not_found',
          'a payment on another company''s job is refused with no record there');
update public.tenant_settings set is_offline_mode_on = false where tenant_id = :tenant_b;
select is((select count(*) from public.offline_changes where job_id = pg_temp.v('j5')), 1::bigint,
          'still one receipt on that job');

-- ---------------------------------------------------------------------------------------------
-- 7. The conflict log: who sees it, who reviews it.
-- ---------------------------------------------------------------------------------------------
select ok(pg_temp.read_as(:a_manager, 'select public.offline_conflict_list()::text') like '%OF-000003%',
          'the branch manager sees the conflicts');
select ok(pg_temp.read_as(:a_reception, 'select public.offline_conflict_list()::text') like '%OF-000003%',
          'desk staff of the branch see them');
select is(pg_temp.read_as(:a_field1, 'select jsonb_array_length(public.offline_conflict_list())::text'), '0',
          'other field staff see none');
select ok(pg_temp.read_as(:b_owner, 'select public.offline_conflict_list(true)::text') not like '%OF-0000%',
          'another company sees none of these conflicts');
select is(pg_temp.read_as(:b_owner, $$select count(*)::text from public.offline_changes
                                      where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$), '0',
          'another company reads no receipt');
select ok(pg_temp.read_as(:a_field2, 'select count(*)::text from public.offline_changes')::int > 0,
          'the person reads their own receipts');
select is(pg_temp.read_as(:a_field1, 'select count(*)::text from public.offline_changes'), '0',
          'other field staff read none');

insert into t values ('c3', (select id from public.offline_conflicts where job_id = pg_temp.v('j3')));
select is(pg_temp.door(:a_field2, 'review_conflict', jsonb_build_object('conflict_id', pg_temp.v('c3'))), 'not_allowed',
          'field staff cannot mark a conflict reviewed');
select is(pg_temp.door(:a_reception, 'review_conflict', jsonb_build_object('conflict_id', pg_temp.v('c3'))), 'not_allowed',
          'reception cannot mark a conflict reviewed');
select is(pg_temp.door(:b_owner, 'review_conflict', jsonb_build_object('conflict_id', pg_temp.v('c3'))), 'not_found',
          'another company''s Owner cannot reach it');
select ok(pg_temp.door(:a_manager, 'review_conflict', jsonb_build_object('conflict_id', pg_temp.v('c3'))) like 'ok %',
          'the branch manager marks it reviewed');
select is((select (reviewed_by = :a_manager)::text from public.offline_conflicts where id = pg_temp.v('c3')), 'true',
          'with who reviewed it');
select ok(pg_temp.door(:a_owner, 'review_conflict', jsonb_build_object('conflict_id', pg_temp.v('c3'))) like '%repeated%',
          'a second review changes nothing');
select is((select count(*) from public.activity_log where record_id = pg_temp.v('c3')), 1::bigint,
          'the review is in the activity log');
select ok(pg_temp.read_as(:a_manager, 'select public.offline_conflict_list()::text') not like '%OF-000003%',
          'a reviewed conflict leaves the list');
select ok(pg_temp.read_as(:a_manager, 'select public.offline_conflict_list(true)::text') like '%OF-000003%',
          'and shows with the reviewed ones');

-- ---------------------------------------------------------------------------------------------
-- 8. Receipts never change; the switch off again stops new changes.
-- ---------------------------------------------------------------------------------------------
select throws_ok($$update public.offline_changes set outcome = 'refused', outcome_key = 'x'$$, '42501', null,
                 'a receipt can never be changed');
select throws_ok($$delete from public.offline_changes$$, '42501', null, 'a receipt can never be deleted');
select is(pg_temp.door(:a_owner, 'save_settings', '{"is_on": false}'), 'ok {"is_on": false}', 'the Owner switches it off');
select is(pg_temp.sync(:a_field2, pg_temp.start1()), 'applied repeated',
          'a change already received is still answered from its receipt');
select is(pg_temp.sync(:a_field2, pg_temp.change('start', pg_temp.v('j2'), :a_field2, now())), 'offline_off',
          'a new change is refused while off');

select * from finish();
rollback;
