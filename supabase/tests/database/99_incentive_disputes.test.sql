-- Milestone 8: disputes on incentive lines, one rule for the amount to pay, paying with disputed lines and
-- amounts to take back, corrections of paid lines, who did a finished order, and who can be an approver
-- (DL-6200 to DL-6209).
begin;
\ir _fixtures.psql

select no_plan();

\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

-- One action through the server door: 'ok', or the name of the refusal.
create function pg_temp.etry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.earnings_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state || ' ' || sqlerrm end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.err(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate;
end;
$$;

-- A finished order of the Injection workspace, done by these people; the rule below gives 300 for it.
create sequence pg_temp.nr;
create function pg_temp.job(variadic p_team uuid[]) returns uuid language plpgsql as $$
declare v_id uuid; v_t uuid := 'd1000000-0000-4000-8000-000000000000'; v_ws uuid := 'd1a00000-0000-4000-8000-000000000003';
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                           stage_id, stage_changed_at, first_entry_by, created_by)
  select v_t, 'd1b00000-0000-4000-8000-000000000001', v_ws, 'IV-8' || lpad(nextval('pg_temp.nr')::text, 5, '0'),
         (select c.id from public.customers c where c.tenant_id = v_t order by c.created_at limit 1), 'phone', current_date,
         'Dispute test order', (select id from public.workspace_stages where workspace_id = v_ws and tag = 'new'), now(),
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
  returning id into v_id;
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
  select v_t, v_id, s, case when n = 1 then 'assigned' else 'accompanying' end, 'd1c00000-0000-4000-8000-000000000002'
  from unnest(p_team) with ordinality x(s, n);
  update public.jobs j set stage_id = (select id from public.workspace_stages where workspace_id = v_ws and tag = 'completed'),
                           stage_changed_at = now(), completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where j.id = v_id;
  return v_id;
end;
$$;
create temp table j (name text primary key, id uuid);
create function pg_temp.j(p_name text) returns uuid language sql as $$ select id from j where name = p_name $$;
create function pg_temp.line(p_name text, p_staff uuid, p_status text default null) returns uuid language sql as $$
  select l.id from public.incentive_lines l where l.job_id = pg_temp.j(p_name) and l.staff_id = p_staff
    and (p_status is null and l.status <> 'rejected' or l.status = p_status) order by l.created_at desc, l.id limit 1
$$;
-- The lines of an order that count: kind of making, amount to pay, status.
create function pg_temp.lines(p_name text) returns text language sql as $$
  select coalesce(string_agg(split_part(s.full_name, ' ', 2) || ' ' || l.origin || ' ' || app.incentive_to_pay(l) || ' ' || l.status, '; '
                             order by s.full_name, l.status desc, l.origin, app.incentive_to_pay(l)), '')
  from public.incentive_lines l join public.staff_profiles s on s.id = l.staff_id
  where l.job_id = pg_temp.j(p_name) and l.status <> 'rejected'
$$;
create function pg_temp.dispute_of(p_line uuid) returns uuid language sql as $$ select id from public.incentive_disputes where line_id = p_line $$;
create function pg_temp.decide(p_user uuid, p_line uuid, p_decision text, p_note text, p_new text default null) returns text language sql as $$
  select pg_temp.etry(p_user, 'decide_dispute', jsonb_build_object('dispute_id', pg_temp.dispute_of(p_line), 'decision', p_decision,
                                                                   'note', p_note, 'new_amount', p_new))
$$;
create function pg_temp.raise_it(p_user uuid, p_line uuid) returns text language sql as $$
  select pg_temp.etry(p_user, 'dispute_line', jsonb_build_object('line_id', p_line, 'reason', 'I think this is not right'))
$$;
create function pg_temp.pay(p_user uuid, variadic p_lines uuid[]) returns text language sql as $$
  select pg_temp.etry(p_user, 'settle_lines', jsonb_build_object('line_ids', to_jsonb(p_lines)))
$$;
create function pg_temp.told(p_event text) returns text language sql as $$
  select coalesce(string_agg(split_part(s.full_name, ' ', 2) || ' ' || n.link_path, ', ' order by s.full_name), '')
  from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id where n.event_key = p_event
$$;

-- Only this file's rule, and no approval needed unless a test says so.
update public.incentive_rules set is_active = false where tenant_id = :tenant_a and workspace_ids @> array[:ws_iv::uuid];
insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from)
values (:tenant_a, 'Dispute test rule', array[:ws_iv]::uuid[], 'flat_per_job', 300, current_date - 40);
update public.staff_profiles set is_incentive_approval_needed = false where tenant_id = :tenant_a;

-- ================================================================================ 1. raising a dispute
insert into j select x, pg_temp.job(:a_field1) from unnest(array['a', 'b', 'c', 'd']) x;
select is(pg_temp.lines('a'), 'Field calculated 300.00 approved', 'the rule gives 300 for an order');
select is(pg_temp.raise_it(:a_field2, pg_temp.line('a', :a_field1)), 'not_found', 'somebody else''s line cannot be disputed, and is not even named');
select is(pg_temp.raise_it(:a_owner, pg_temp.line('a', :a_field1)), 'not_found', 'the Owner does not dispute for a person either');
select is(pg_temp.etry(:a_field1, 'dispute_line', jsonb_build_object('line_id', pg_temp.line('a', :a_field1), 'reason', '  ')),
          'reason_required', 'a dispute needs a reason');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('a', :a_field1)), 'ok', 'a person disputes their own line');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('a', :a_field1)), 'already_disputed', 'and only once');
select is(pg_temp.told('earnings.dispute_raised'), 'Manager /earnings/lines?status=disputed, Owner /earnings/lines?status=disputed',
          'everybody who may decide is told, and nobody else');
select is((select d.new_amount::text || d.decision_note from public.incentive_disputes d where d.line_id = pg_temp.line('a', :a_field1)), null,
          'nothing is decided yet');
select is(pg_temp.lines('a'), 'Field calculated 300.00 approved', 'and the amount stands as it was');
select is((select string_agg((x ->> 'can_dispute') || ' ' || (x -> 'dispute' ->> 'status') || ' ' || (x ->> 'nobody_can_decide'), ',')
           from jsonb_array_elements(pg_temp.read_as(:a_field1, 'select public.earnings_mine()') -> 'lines') x
           where x ->> 'id' = pg_temp.line('a', :a_field1)::text), 'false open false', 'their own page shows the open dispute and offers no second one');

-- ================================================================================ 2. while it is open
select is(pg_temp.pay(:a_cashier, pg_temp.line('a', :a_field1)), 'line_disputed', 'a disputed line alone cannot be marked paid');
select is((select (x ->> 'can_settle') || ' ' || (x ->> 'held_by_dispute') from jsonb_array_elements(pg_temp.read_as(:a_cashier, 'select public.earnings_lines()') -> 'lines') x
           where x ->> 'id' = pg_temp.line('a', :a_field1)::text), 'false true', 'the list says that the dispute holds it');
select is(pg_temp.pay(:a_cashier, pg_temp.line('a', :a_field1), pg_temp.line('b', :a_field1)), 'ok', 'among others it is left out and the rest is paid');
select is(pg_temp.lines('a') || ' / ' || pg_temp.lines('b'), 'Field calculated 300.00 approved / Field calculated 300.00 settled', 'only the other one is paid');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('b', :a_field1)), 'line_paid', 'a paid line cannot be disputed');
select is(pg_temp.err(format($$update public.incentive_lines set status = 'settled', settled_at = now() where id = %L$$, pg_temp.line('a', :a_field1))),
          '23514', 'nor does the table let a disputed line move');
select is(pg_temp.err(format($$update public.incentive_lines set override_amount = 900 where id = %L$$, pg_temp.line('c', :a_field1))),
          '23514', 'and no amount changes without a decided dispute');

-- ================================================================================ 3. deciding
select is(pg_temp.decide(:a_field1, pg_temp.line('a', :a_field1), 'change', 'more', '900'), 'own_dispute', 'nobody decides their own dispute');
select is(pg_temp.decide(:a_cashier, pg_temp.line('a', :a_field1), 'keep', 'fine'), 'not_allowed', 'nor somebody without the approve right');
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), x, null, '350'), 'note_required', x || ' needs a note') from unnest(array['keep', 'change', 'reject']) x;
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'later', 'hm'), 'value_invalid', 'there are three decisions');
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'change', 'same', '300'), 'new_amount_invalid', 'a changed amount is another amount');
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'change', 'minus', '-5'), 'new_amount_invalid', 'and not below zero');
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'change', 'odd', x), 'amount_invalid', x || ' is no amount') from unnest(array['0', '1.234', 'abc', '1e9', 'NaN']) x;
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'change', 'Far drive, agreed', '350'), 'ok', 'the manager changes it to 350');
select is(pg_temp.decide(:a_manager, pg_temp.line('a', :a_field1), 'keep', 'again'), 'dispute_decided', 'a decided dispute is not decided again');
select is((select amount || ' ' || app.incentive_to_pay(l) || ' ' || status from public.incentive_lines l where id = pg_temp.line('a', :a_field1)),
          '300.00 350.00 approved', 'the first amount stays, the new one is paid');
select is(pg_temp.told('earnings.dispute_decided'), 'Field /field/earnings', 'the person is told, with the way to their own page');
select is((select (x ->> 'amount') || ' ' || (x ->> 'first_amount') || ' ' || (x -> 'dispute' ->> 'decision_note') || ' ' || (x -> 'dispute' ->> 'decided_by')
           from jsonb_array_elements(pg_temp.read_as(:a_field1, 'select public.earnings_mine()') -> 'lines') x
           where x ->> 'id' = pg_temp.line('a', :a_field1)::text), '350.00 300.00 Far drive, agreed Demo Manager', 'and sees both amounts, the note and who decided');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('a', :a_field1)), 'already_disputed', 'a decided line is not disputed again');
select is(pg_temp.err(format($$update public.incentive_lines set override_amount = 999 where id = %L$$, pg_temp.line('a', :a_field1))), '42501', 'the decided amount never changes');

-- ================================================================================ 4. who raised an amount does not pay it
select is(pg_temp.pay(:a_manager, pg_temp.line('a', :a_field1)), 'paid_by_other', 'who raised the amount cannot mark it paid');
select is((select (x ->> 'can_settle') || ' ' || (x ->> 'settle_by_other')
           from jsonb_array_elements(pg_temp.read_as(:a_manager, 'select public.earnings_lines()') -> 'lines') x
           where x ->> 'id' = pg_temp.line('a', :a_field1)::text), 'false true', 'and the page says so');
select is(pg_temp.pay(:a_manager, pg_temp.line('a', :a_field1), pg_temp.line('c', :a_field1)), 'ok', 'together with others only the others are paid');
select is(pg_temp.lines('a'), 'Field calculated 350.00 approved', 'the raised one still waits');
-- The way round it: the order is touched, so the line is replaced by a new one with the same total.
insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from)
values (:tenant_a, 'Dispute test extra', array[:ws_iv]::uuid[], 'flat_per_job', 7, current_date - 40);
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, pg_temp.j('a'), :a_field2, 'accompanying', :a_manager);
select is((select string_agg(app.incentive_to_pay(l) || ' ' || cardinality(l.by_hand_staff_ids), '; ' order by l.amount desc)
           from public.incentive_lines l where job_id = pg_temp.j('a') and staff_id = :a_field1 and status = 'approved'), '200.00 1; 3.50 0',
          'worked out again for two people: 150 from the rule and the 50 the manager gave, still marked as raised by them');
select is(pg_temp.pay(:a_manager, (select id from public.incentive_lines where job_id = pg_temp.j('a') and staff_id = :a_field1 and status = 'approved' and amount = 200)),
          'paid_by_other', 'the new line cannot be paid by them either');
update public.job_assignments set removed_at = now(), removed_by = :a_manager where job_id = pg_temp.j('a') and staff_id = :a_field2;
select is((select string_agg(app.incentive_to_pay(l)::text, '; ' order by l.amount desc) from public.incentive_lines l
           where job_id = pg_temp.j('a') and staff_id = :a_field1 and status = 'approved'), '350.00; 7.00', 'and back again it is 350: nothing is added twice');
update public.incentive_rules set is_active = false where tenant_id = :tenant_a and rule_name = 'Dispute test extra';
select is(pg_temp.pay(:a_owner, (select id from public.incentive_lines where job_id = pg_temp.j('a') and staff_id = :a_field1 and status = 'approved' and amount = 350)),
          'ok', 'the Owner, or anybody else who pays, can');

-- Lowered, kept, rejected.
insert into j select x, pg_temp.job(:a_field1) from unnest(array['low', 'keep', 'reject']) x;
select is(pg_temp.raise_it(:a_field1, pg_temp.line(x, :a_field1)), 'ok', 'disputed: ' || x) from unnest(array['low', 'keep', 'reject']) x;
select is(pg_temp.decide(:a_manager, pg_temp.line('low', :a_field1), 'change', 'Half day', '120.50'), 'ok', 'an amount can be lowered');
select is(pg_temp.decide(:a_manager, pg_temp.line('keep', :a_field1), 'keep', 'Rule is right'), 'ok', 'or kept');
select is(pg_temp.pay(:a_manager, pg_temp.line('low', :a_field1), pg_temp.line('keep', :a_field1)), 'ok', 'who lowered or kept it may pay it');
select is(pg_temp.lines('low') || ' / ' || pg_temp.lines('keep'), 'Field calculated 120.50 settled / Field calculated 300.00 settled', 'each at the amount to pay');
create temp table rej as select pg_temp.line('reject', :a_field1) as id;
select is(pg_temp.decide(:a_manager, (select id from rej), 'reject', 'Order was a test'), 'ok', 'or rejected');
select app.incentive_recalc_job(pg_temp.j('reject'), 'Looked at again');
select is((select status || ' ' || reject_reason from public.incentive_lines where id = (select id from rej)) || pg_temp.lines('reject'),
          'rejected Order was a test', 'a rejected line stays rejected when the order is worked out again');

-- A line still waiting for approval.
update public.staff_profiles set is_incentive_approval_needed = true where id = :a_field1;
insert into j select x, pg_temp.job(:a_field1) from unnest(array['wait1', 'wait2']) x;
update public.staff_profiles set is_incentive_approval_needed = false where id = :a_field1;
select pg_temp.raise_it(:a_field1, pg_temp.line('wait1', :a_field1));
select is(pg_temp.etry(:a_manager, x, jsonb_build_object('line_ids', jsonb_build_array(pg_temp.line('wait1', :a_field1)), 'reason', 'no')), 'line_disputed',
          x || ' waits for the dispute') from unnest(array['approve_lines', 'reject_lines']) x;
select is(pg_temp.pay(:a_cashier, pg_temp.line('wait2', :a_field1)), 'line_status_changed', 'an unapproved line is still not paid');
select is(pg_temp.decide(:a_manager, pg_temp.line('wait1', :a_field1), 'keep', 'Rule is right'), 'ok', 'keeping the amount');
select is(pg_temp.lines('wait1'), 'Field calculated 300.00 approved', 'approves the line in the same step');

-- ================================================================================ 5. the Owner's own dispute
insert into j values ('own', pg_temp.job(:a_owner));
select is(pg_temp.raise_it(:a_owner, pg_temp.line('own', :a_owner)), 'ok', 'the Owner disputes their own line');
select is(pg_temp.decide(:a_owner, pg_temp.line('own', :a_owner), 'change', 'more', '900'), 'own_dispute', 'and cannot decide it');
select is(pg_temp.decide(:a_manager, pg_temp.line('own', :a_owner), 'change', 'more', '900'), 'not_allowed', 'nor can a manager');
select is((select (x ->> 'can_decide_dispute') || ' ' || (x ->> 'nobody_can_decide')
           from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_lines(''disputed'')') -> 'lines') x
           where x ->> 'id' = pg_temp.line('own', :a_owner)::text), 'false true', 'it stays open and says that nobody can decide');
update public.staff_profiles set role_id = (select role_id from public.staff_profiles where id = :a_owner) where id = :a_verifier;
select is((select x ->> 'nobody_can_decide' from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_lines(''disputed'')') -> 'lines') x
           where x ->> 'id' = pg_temp.line('own', :a_owner)::text), 'false', 'with a second Owner somebody can');
select is(pg_temp.decide(:a_verifier, pg_temp.line('own', :a_owner), 'keep', 'Rule is right'), 'ok', 'and that person decides it');

-- ================================================================================ 6. corrections of a paid line, and taking back
insert into j select x, pg_temp.job(:a_field2) from unnest(array['p', 'q', 'r', 's']) x;
select is(pg_temp.etry(:a_manager, 'correct_line', jsonb_build_object('line_id', pg_temp.line('p', :a_field2), 'amount', '10', 'reason', 'x')),
          'line_not_paid', 'an unpaid line is not corrected this way');
select is(pg_temp.pay(:a_cashier, pg_temp.line('p', :a_field2)), 'ok', 'order p is paid');
create temp table paid as select pg_temp.line('p', :a_field2) as id;
create function pg_temp.fix(p_user uuid, p_amount text, p_reason text) returns text language sql as $$
  select pg_temp.etry(p_user, 'correct_line', jsonb_build_object('line_id', (select id from paid), 'amount', p_amount, 'reason', p_reason)) $$;
select is(pg_temp.fix(:a_field2, '50', 'x'), 'own_line', 'nobody corrects their own');
select is(pg_temp.fix(:a_cashier, '50', 'x'), 'not_allowed', 'nor somebody without the approve right');
select is(pg_temp.fix(:a_manager, '50', ' '), 'reason_required', 'a correction needs a reason');
select is(pg_temp.fix(:a_manager, '-300.01', 'x'), 'more_than_paid', 'not more is taken back than was paid');
select is(pg_temp.fix(:a_manager, '-280', 'Order was shared'), 'ok', 'the manager takes back 280');
select is((select l.status || ' ' || l.amount || ' ' || l.corrects_line_id || ' ' || l.correct_reason from public.incentive_lines l
           where l.job_id = pg_temp.j('p') and l.origin = 'by_hand'), 'approved -280.00 ' || (select id from paid) || ' Order was shared',
          'as a line of its own, linked to the paid one, with the reason');
select is(pg_temp.told('earnings.line_corrected'), 'Driver ' || case when app.auth_landing(:a_field2) = 'field' then '/field/earnings' else '/earnings/mine' end, 'the person is told');
select is((select string_agg((x ->> 'amount') || ' ' || (x ->> 'correct_reason') || ' ' || (x ->> 'can_dispute'), ',')
           from jsonb_array_elements(pg_temp.read_as(:a_field2, 'select public.earnings_mine()') -> 'to_take_back') x), '-280.00 Order was shared true',
          'and sees before payday what will be taken off, why, and can dispute it');
select is(pg_temp.fix(:a_manager, '-21', 'x'), 'more_than_paid', 'two corrections together stay within what was paid');
-- The minus alone pays nothing.
select is(pg_temp.pay(:a_cashier, pg_temp.line('p', :a_field2, 'approved')), 'nothing_to_pay', 'a minus is never paid out on its own');
-- The first payment takes it off, chosen or not.
select is((select (p ->> 'added') || ' ' || (p ->> 'taken_off') || ' ' || (p ->> 'pays') || ' ' || (p ->> 'waits') from jsonb_array_elements(
             pg_temp.read_as(:a_cashier, format('select public.earnings_settle_preview(array[%L]::uuid[])', pg_temp.line('q', :a_field2))) -> 'people') p),
          '300.00 -280.00 20.00 0', 'the payer sees it before paying');
select is(pg_temp.etry(:a_cashier, 'settle_lines', jsonb_build_object('line_ids', jsonb_build_array(pg_temp.line('q', :a_field2)), 'total', '300.00')),
          'payment_changed', 'a payer who saw another figure is told that it changed');
select is(pg_temp.etry(:a_cashier, 'settle_lines', jsonb_build_object('line_ids', jsonb_build_array(pg_temp.line('q', :a_field2)), 'total', '20.00')), 'ok', '20 is paid');
select is(pg_temp.lines('p') || ' / ' || pg_temp.lines('q'), 'Driver by_hand -280.00 settled; Driver calculated 300.00 settled / Driver calculated 300.00 settled',
          'both lines are closed by that payment');

-- A minus larger than the payment.
insert into j values ('small', pg_temp.job(:a_field2, :a_field1, :a_reception));
select is(pg_temp.fix(:a_manager, '-20', 'The rest too'), 'ok', '20 more taken back from order p');
create temp table before as select sum(app.incentive_to_pay(l)) as total from public.incentive_lines l where staff_id = :a_field2 and status in ('approved', 'settled');
delete from paid; insert into paid values (pg_temp.line('q', :a_field2, 'settled'));
select is(pg_temp.fix(:a_manager, '-300', 'Never went'), 'ok', 'and the whole of order q');
select is((select (p ->> 'pays') || ' ' || (p ->> 'waits') || ' ' || (select sum((l ->> 'used')::numeric) from jsonb_array_elements(p -> 'lines') l where l ->> 'what' in ('take', 'split'))
           from jsonb_array_elements(pg_temp.read_as(:a_cashier, format('select public.earnings_settle_preview(array[%L]::uuid[])', pg_temp.line('small', :a_field2))) -> 'people') p),
          '0.00 -220.00 -100.00', 'a payment of 100 against 320: nothing is paid and 220 waits');
select is(pg_temp.pay(:a_cashier, pg_temp.line('small', :a_field2)), 'ok', 'the payment is recorded at zero, never below');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l where staff_id = :a_field2 and status = 'approved' and amount < 0), -220.00,
          'the rest waits for the next payment');
select is((select count(*) || ' ' || sum(amount) from public.incentive_lines where staff_id = :a_field2 and origin = 'carried'), '2 0.00',
          'written as two equal lines, one given back and one still to be taken');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l where staff_id = :a_field2 and status in ('approved', 'settled')),
          (select total - 300 from before), 'and to the rupee nothing is won or lost');
select is(pg_temp.pay(:a_cashier, pg_temp.line('r', :a_field2)), 'ok', 'the next payment');
select is((select count(*) from public.incentive_lines where staff_id = :a_field2 and status = 'approved' and amount < 0), 0::bigint, 'takes the rest, so 80 is paid');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l where staff_id = :a_field2 and job_id = pg_temp.j('q')), 0.00, 'order q comes to nothing');
select app.incentive_recalc_job(pg_temp.j('q'), 'Looked at again');
select app.incentive_recalc_job(pg_temp.j('p'), 'Looked at again');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l where staff_id = :a_field2 and job_id in (pg_temp.j('p'), pg_temp.j('q')) and status <> 'rejected'), 0.00,
          'working the orders out again gives nothing back that was taken by hand');
-- A disputed minus waits, a changed one is taken at its new amount.
delete from paid; insert into paid values (pg_temp.line('r', :a_field2));
select is(pg_temp.fix(:a_manager, '-100', 'Late'), 'ok', '100 taken back from order r');
select is(pg_temp.raise_it(:a_field2, pg_temp.line('r', :a_field2, 'approved')), 'ok', 'the person disputes it');
insert into j values ('t', pg_temp.job(:a_field2));
select is((select string_agg((l ->> 'what'), ', ') from jsonb_array_elements(pg_temp.read_as(:a_cashier, format('select public.earnings_settle_preview(array[%L]::uuid[])',
             pg_temp.line('s', :a_field2))) -> 'people' -> 0 -> 'lines') l), 'pay, disputed', 'a disputed minus is not taken off');
select is(pg_temp.decide(:a_manager, pg_temp.line('r', :a_field2, 'approved'), 'change', 'Half is fair', '-50'), 'ok', 'the manager makes it 50');
select is(pg_temp.pay(:a_manager, pg_temp.line('s', :a_field2)), 'paid_by_other', 'who lowered a minus raised the payment, so somebody else pays the person');
select is(pg_temp.pay(:a_cashier, pg_temp.line('s', :a_field2)), 'ok', 'the cashier does');
select is(pg_temp.lines('r'), 'Driver by_hand -50.00 settled; Driver calculated 300.00 settled', '50 is taken off');
select is(pg_temp.fix(:a_manager, '40', 'Bonus for the night'), 'ok', 'a plus by hand');
select is(pg_temp.pay(:a_manager, pg_temp.line('r', :a_field2, 'approved')), 'paid_by_other', 'is not paid by who gave it');
select is(pg_temp.pay(:a_cashier, pg_temp.line('r', :a_field2, 'approved')), 'ok', 'but by somebody else');

-- ================================================================================ 7. the order changes under a dispute
insert into j values ('u', pg_temp.job(:a_field1));
select pg_temp.raise_it(:a_field1, pg_temp.line('u', :a_field1));
create temp table u as select pg_temp.line('u', :a_field1) as id;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, pg_temp.j('u'), :a_field2, 'accompanying', :a_manager);
select is((select status || coalesce(decided_by::text, ' by nobody') from public.incentive_disputes where line_id = (select id from u)), 'closed by nobody', 'the line is replaced, so its dispute closes');
select is(pg_temp.told('earnings.dispute_closed'), 'Field /field/earnings', 'the person is told');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('u', :a_field1)), 'ok', 'and can dispute the new line');

-- ================================================================================ 8. every place shows one amount
create function pg_temp.agree(p_staff uuid) returns text language plpgsql as $$
declare v_own jsonb; v_page jsonb; v_pay jsonb; v_rule text;
begin
  v_own := pg_temp.read_as(p_staff, 'select public.earnings_mine()');
  v_page := pg_temp.read_as('d1c00000-0000-4000-8000-000000000001', format('select public.earnings_lines(null, %L, %L)', p_staff, v_own ->> 'month'));
  select string_agg(s || '=' || (select coalesce(sum(app.incentive_to_pay(l)), 0)::numeric(14, 2) from public.incentive_lines l
                                 where l.staff_id = p_staff and l.status = s
                                   and to_char(l.earned_on, 'YYYY-MM') = v_own ->> 'month'), ' ' order by s) into v_rule
  from unnest(array['pending_approval', 'approved', 'settled', 'rejected']) s;
  if v_rule is distinct from (select string_agg(k || '=' || (v_own -> 'totals' ->> k)::numeric(14, 2), ' ' order by k) from jsonb_object_keys(v_own -> 'totals') k) then
    return 'own page: ' || (v_own -> 'totals')::text || ' rule: ' || v_rule;
  end if;
  if v_rule is distinct from (select string_agg(k || '=' || (v_page -> 'totals' ->> k)::numeric(14, 2), ' ' order by k)
                              from jsonb_object_keys(v_page -> 'totals') k where k not like '%count') then
    return 'approval page: ' || (v_page -> 'totals')::text || ' rule: ' || v_rule;
  end if;
  if (select sum((x ->> 'amount')::numeric) from jsonb_array_elements(v_own -> 'lines') x)
     is distinct from (select sum(v::numeric) from jsonb_each_text(v_own -> 'totals') e(k, v)) then
    return 'the lines do not add up to the totals';
  end if;
  return 'agree';
end;
$$;
select is(pg_temp.agree(s), 'agree', 'own page, approval page and the rule agree to the rupee') from unnest(array[:a_field1, :a_field2, :a_owner]::uuid[]) s;
-- What the preview says is what is paid.
insert into j select x, pg_temp.job(:a_field1) from unnest(array['v', 'w']) x;
create temp table prev as select pg_temp.read_as(:a_cashier, format('select public.earnings_settle_preview(array[%L, %L]::uuid[])', pg_temp.line('v', :a_field1), pg_temp.line('w', :a_field1))) as p;
create temp table was as select coalesce(sum(app.incentive_to_pay(l)), 0) as s from public.incentive_lines l where status = 'settled' and staff_id = :a_field1;
select is(pg_temp.pay(:a_cashier, pg_temp.line('v', :a_field1), pg_temp.line('w', :a_field1)), 'ok', 'two orders are paid');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l where status = 'settled' and staff_id = :a_field1) - (select s from was),
          (select (p ->> 'total')::numeric from prev), 'exactly what the preview said');

-- ================================================================================ 9. who did a finished order
create function pg_temp.team(p_user uuid, p_job text, p_assigned uuid, p_with uuid[], p_reason text, p_lead uuid default null) returns text language sql as $$
  select pg_temp.etry(p_user, 'correct_team', jsonb_build_object('job_id', pg_temp.j(p_job), 'assigned_staff_id', p_assigned,
    'accompanying_staff_ids', to_jsonb(p_with), 'lead_worker_id', p_lead, 'reason', p_reason)) $$;
insert into j values ('t1', pg_temp.job(:a_field1)), ('t2', pg_temp.job(:a_field1)), ('t3', pg_temp.job(:a_manager, :a_field1));
select is(pg_temp.team(:a_manager, 't1', :a_field2, '{}', ' '), 'team_reason_required', 'a correction of the team needs a reason');
select is(pg_temp.team(:a_reception, 't1', :a_field2, '{}', 'Swapped'), 'not_allowed', 'and the right to edit a finished order');
select is(pg_temp.team(:a_manager, 't1', null, '{}', 'Swapped'), 'staff_required', 'somebody did it');
select is(pg_temp.team(:a_manager, 't1', :b_field, '{}', 'Swapped'), 'staff_invalid', 'nobody of another company');
select is(pg_temp.team(:a_manager, 't1', :a_field1, '{}', 'Swapped'), 'team_unchanged', 'the same people are no correction');
select is(pg_temp.team(:a_manager, 't1', :a_manager, '{}', 'Swapped'), 'staff_invalid', 'a manager cannot put themselves on it');
select is(pg_temp.team(:a_manager, 't3', :a_field1, '{}', 'Swapped'), 'not_allowed', 'nor correct an order they were on');
select is(pg_temp.team(:a_manager, 't1', :a_field2, '{}', 'Swapped shifts'), 'ok', 'the manager says who really did it');
select is(pg_temp.lines('t1'), 'Driver calculated 300.00 approved', 'an unpaid incentive follows');
select is((select string_agg(event || ' ' || reason_text, ',') from public.job_stage_history where job_id = pg_temp.j('t1') and event = 'team_corrected'), 'team_corrected Swapped shifts', 'the order''s history says so');
select is(pg_temp.pay(:a_cashier, pg_temp.line('t2', :a_field1)), 'ok', 'order t2 is paid');
select is(pg_temp.team(:a_manager, 't2', :a_field2, array[:a_field1]::uuid[], 'Both went'), 'ok', 'then corrected to two people');
select is(pg_temp.lines('t2'), 'Driver calculated 150.00 approved; Field calculated 300.00 settled; Field calculated -150.00 approved', 'a paid incentive gets a minus, the other person their share');
select is((select count(*)::int from public.incentive_lines where job_id = pg_temp.j('t2')), 3, 'worked out once, not once per person');
select is(pg_temp.team(:a_owner, 't2', :a_owner, '{}', 'I went'), 'ok', 'only the Owner can add themselves');
update public.jobs set completed_at = now() - interval '60 days' where id = pg_temp.j('t1');
select is(pg_temp.team(:a_manager, 't1', :a_field1, '{}', 'Late'), 'not_allowed', 'past the day limit a manager cannot');
select is(pg_temp.team(:a_owner, 't1', :a_field1, '{}', 'Late'), 'ok', 'the Owner can');
select is(pg_temp.read_as(:a_reception, format('select public.earnings_job(%L)', pg_temp.j('t1'))) -> 'team_fix', 'null'::jsonb, 'who may not correct it is not offered it');
select is((select string_agg(x ->> 'name', ', ' order by x ->> 'name') from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.earnings_job(%L)', pg_temp.j('w'))) -> 'team_fix' -> 'people') x)
          ~ 'Demo Manager', false, 'the choices leave out the person asking');

-- The lead worker counts as it did when the order was finished (DL-5921).
insert into j values ('t4', pg_temp.job(:a_field1, :a_field2)), ('t5', pg_temp.job(:a_field1, :a_field2));
update public.jobs set completed_at = now() - interval '1 hour' where id = pg_temp.j('t4');
select w.is_lead_worker_used as lead_was, w.lead_worker_share_percent as share_was from public.workspaces w where id = :ws_iv \gset
update public.workspaces set is_lead_worker_used = true, lead_worker_share_percent = 70 where id = :ws_iv;
update public.jobs set completed_at = clock_timestamp() where id = pg_temp.j('t5');
select is(pg_temp.team(:a_manager, 't4', :a_field1, array[:a_field2]::uuid[], 'Second led', :a_field2), 'lead_invalid', 'an order finished before there was a lead worker gets none');
select is((pg_temp.read_as(:a_manager, format('select public.earnings_job(%L)', pg_temp.j('t4'))) #>> '{team_fix,is_lead_worker_used}'), 'false', 'and its page does not offer one');
select is(pg_temp.team(:a_manager, 't5', :a_field1, array[:a_field2]::uuid[], 'Second led', :a_field2), 'ok', 'one finished after it does');
select is(pg_temp.lines('t5'), 'Driver calculated 210.00 approved; Field calculated 90.00 approved', 'and the lead worker has the larger share');
update public.workspaces set is_lead_worker_used = :'lead_was', lead_worker_share_percent = :'share_was' where id = :ws_iv;

-- ================================================================================ 10. who can be an approver
create function pg_temp.approver(p_staff uuid, p_approver uuid) returns text language sql as $$
  select case when app.earnings_can_be_approver('d1000000-0000-4000-8000-000000000000', p_approver) then 'yes' else 'no' end $$;
select is(pg_temp.approver(:a_field1, x), y, 'approver? ' || z) from (values (:a_manager::uuid, 'yes', 'manager'), (:a_owner, 'yes', 'Owner'), (:a_cashier, 'no', 'cashier'), (:b_owner, 'no', 'another company')) v(x, y, z);
select is((select string_agg(x ->> 'name', ', ') from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.earnings_approver_choices(%L)', :a_field1)) -> 'people') x),
          'Demo Manager, Demo Owner, Demo Verifier', 'the Owner chooses among those who may approve');
select is(pg_temp.read_as(:a_manager, format('select public.earnings_approver_choices(%L)', :a_field1)) - 'current',
          jsonb_build_object('can_change', false, 'people', jsonb_build_array(jsonb_build_object('id', :a_manager, 'name', 'Demo Manager', 'can_approve', true))),
          'a manager sees who it is and cannot change it');
select is(pg_temp.read_as(:a_reception, 'select public.earnings_approver_choices()'), null, 'others are shown nothing');

-- ================================================================================ 11. ways round the rules (second reading)
create function pg_temp.correct(p_user uuid, p_job text, p_staff uuid, p_amount text) returns text language sql as $$
  select pg_temp.etry(p_user, 'correct_line', jsonb_build_object('line_id', pg_temp.line(p_job, p_staff, 'settled'), 'amount', p_amount, 'reason', 'Typed wrong')) $$;
-- What a person has and will get for one order.
create function pg_temp.net(p_job text, p_staff uuid) returns numeric language sql as $$
  select coalesce(sum(app.incentive_to_pay(l)), 0) from public.incentive_lines l
  where job_id = pg_temp.j(p_job) and staff_id = p_staff and status <> 'rejected' $$;

-- (a) Letting go of an amount to take back raises what the person gets: the same person does not pay it.
insert into j select x, pg_temp.job(:a_field1) from unnest(array['r1', 'r2', 'r3', 'r4', 'r5']) x;
select is(pg_temp.pay(:a_cashier, pg_temp.line('r1', :a_field1)), 'ok', 'r1 is paid');
select is(pg_temp.team(:a_manager, 'r1', :a_field2, '{}', 'Swapped'), 'ok', 'then another person did it');
select is(pg_temp.pay(:a_manager, pg_temp.line('r1', :a_field2)), 'paid_by_other', 'who gives an amount by correcting the team does not pay it');
select is(pg_temp.raise_it(:a_field1, pg_temp.line('r1', :a_field1, 'approved')), 'ok', 'the first person disputes the amount to take back');
select is(pg_temp.decide(:a_manager, pg_temp.line('r1', :a_field1, 'approved'), 'reject', 'Let it go'), 'ok', 'the manager rejects it');
select is(pg_temp.pay(:a_manager, pg_temp.line('r2', :a_field1)), 'paid_by_other', 'and cannot pay this person now');
select is(pg_temp.pay(:a_cashier, pg_temp.line('r2', :a_field1)), 'ok', 'somebody else can');
alter table public.incentive_lines disable trigger user;
update public.incentive_lines set decided_at = now() - interval '1 minute'
where job_id = pg_temp.j('r1') and status = 'rejected' and amount < 0 and decided_by = :a_manager;
alter table public.incentive_lines enable trigger user;
select is(pg_temp.pay(:a_manager, pg_temp.line('r3', :a_field1)), 'ok', 'once others paid as much as it would have taken off, the manager can again');
-- The same through the ordinary Reject.
update public.staff_profiles set is_incentive_approval_needed = true where id = :a_field1;
select is(pg_temp.team(:a_manager, 'r2', :a_field2, '{}', 'Swapped'), 'ok', 'r2, paid, was done by another person too');
select is(pg_temp.etry(:a_manager, 'reject_lines', jsonb_build_object('line_ids', jsonb_build_array(pg_temp.line('r2', :a_field1, 'pending_approval')), 'reason', 'Let it go')),
          'ok', 'the manager rejects the amount to take back from the list');
update public.staff_profiles set is_incentive_approval_needed = false where id = :a_field1;
select is(pg_temp.pay(:a_manager, pg_temp.line('r5', :a_field1)), 'paid_by_other', 'and cannot pay this person either');
select is(pg_temp.pay(:a_owner, pg_temp.line('r5', :a_field1)), 'ok', 'the Owner can');

-- (b) An eased amount to take back is not paid out on top when the order is put right.
insert into j values ('s1', pg_temp.job(:a_reception));
select is(pg_temp.pay(:a_cashier, pg_temp.line('s1', :a_reception)), 'ok', 's1 is paid 300');
select is(pg_temp.team(:a_manager, 's1', :a_reception, array[:a_field2]::uuid[], 'Both went'), 'ok', 'two people did it');
select is(pg_temp.raise_it(:a_reception, pg_temp.line('s1', :a_reception, 'approved')), 'ok', 'the 150 to take back is disputed');
select is(pg_temp.decide(:a_manager, pg_temp.line('s1', :a_reception, 'approved'), 'change', 'Only fifty', '-50'), 'ok', 'and eased to 50');
select is(app.incentive_recalc_job(pg_temp.j('s1'), 'Nothing changed'), 0, 'working it out again changes nothing');
select is(pg_temp.team(:a_manager, 's1', :a_reception, '{}', 'Went alone after all'), 'ok', 'it was one person after all');
select is(pg_temp.lines('s1'), 'Receptionist calculated 300.00 settled', '300 for the order, not 400');
select is(pg_temp.team(:a_manager, 's1', :a_reception, array[:a_field2]::uuid[], 'No, both'), 'ok', 'and two again');
select is(pg_temp.net('s1', :a_reception), 250.00, 'what was let go stays let go');

-- (c) An amount somebody lowered: the cut shrinks with the incentive.
insert into j values ('s2', pg_temp.job(:a_reception));
select is(pg_temp.raise_it(:a_reception, pg_temp.line('s2', :a_reception)), 'ok', 's2 is disputed');
select is(pg_temp.decide(:a_manager, pg_temp.line('s2', :a_reception), 'change', 'Half the way', '140'), 'ok', 'and lowered to 140');
select is(pg_temp.team(:a_manager, 's2', :a_reception, array[:a_field2]::uuid[], 'Both went'), 'ok', 'then two people did it');
select is(pg_temp.lines('s2'), 'Driver calculated 150.00 approved; Receptionist calculated 70.00 approved', 'half of 140, not nothing');
select is(pg_temp.team(:a_manager, 's2', :a_reception, '{}', 'Alone'), 'ok', 'and one again');
select is(pg_temp.lines('s2'), 'Receptionist calculated 140.00 approved', 'is 140 again');

-- (d) Not more is taken back than was paid, whatever is still waiting.
insert into j values ('s3', pg_temp.job(:a_reception, :a_field2));
select is(pg_temp.pay(:a_cashier, pg_temp.line('s3', :a_reception)), 'ok', 's3 is paid');
select is(pg_temp.net('s3', :a_reception), 150.00, '150');
select is(pg_temp.team(:a_manager, 's3', :a_reception, '{}', 'Alone'), 'ok', 'another 150 waits');
select is(pg_temp.correct(:a_manager, 's3', :a_reception, '-300'), 'more_than_paid', 'an amount that waits is not paid yet');
select is(pg_temp.correct(:a_manager, 's3', :a_reception, '-150'), 'ok', 'what was paid can be taken back');
select is(pg_temp.correct(:a_manager, 's3', :a_reception, '-1'), 'more_than_paid', 'and nothing more');
-- A plus by hand is dropped after the order gave less: the rest does not go below zero.
insert into j values ('s4', pg_temp.job(:a_field1));
select is(pg_temp.pay(:a_owner, pg_temp.line('s4', :a_field1)), 'ok', 's4 is paid 300');
select is(pg_temp.correct(:a_manager, 's4', :a_field1, '-300'), 'ok', '300 taken back by hand');
select is(pg_temp.correct(:a_manager, 's4', :a_field1, '200'), 'ok', 'then 200 given by hand');
select is(pg_temp.team(:a_manager, 's4', :a_field1, array[:a_field2]::uuid[], 'Both went'), 'ok', 'two people did it');
select is(pg_temp.net('s4', :a_field1), 50.00, 'a 150 share, less 300, plus 200');
select id as plus from public.incentive_lines where job_id = pg_temp.j('s4') and staff_id = :a_field1 and origin = 'by_hand' and amount = 200 \gset
select is(pg_temp.raise_it(:a_field1, :'plus'), 'ok', 'the 200 is disputed');
select is(pg_temp.decide(:a_manager, :'plus', 'reject', 'No'), 'ok', 'and rejected');
select is(pg_temp.net('s4', :a_field1), 0.00, 'nothing is left, and nothing below zero');

-- (e) The rejected rest of a correction by hand takes away only that rest.
insert into j values ('s5', pg_temp.job(:a_reception)), ('s6', pg_temp.job(:a_reception, :a_field1, :a_field2));
select is(pg_temp.pay(:a_cashier, pg_temp.line('s5', :a_reception)), 'ok', 's5 is paid 300');
select is(pg_temp.correct(:a_manager, 's5', :a_reception, '-150'), 'ok', '150 to take back');
select is(pg_temp.pay(:a_cashier, pg_temp.line('s6', :a_reception)), 'ok', 'a payment of 100 leaves 50 waiting');
select is(pg_temp.raise_it(:a_reception, pg_temp.line('s5', :a_reception, 'approved')), 'ok', 'the 50 is disputed');
select is(pg_temp.decide(:a_manager, pg_temp.line('s5', :a_reception, 'approved'), 'reject', 'Fine'), 'ok', 'and let go');
select is(app.incentive_recalc_job(pg_temp.j('s5'), 'Nothing changed'), 0, 'it does not come back');
update public.jobs set completed_at = null, completed_by = null, stage_id = (select id from public.workspace_stages where workspace_id = :ws_iv and tag = 'new') where id = pg_temp.j('s5');
select is(pg_temp.net('s5', :a_reception), 0.00, 'an order that is opened again takes back all that was paid');

-- (f) An amount to take back that nobody approved yet is named before paying.
insert into j values ('s7', pg_temp.job(:a_cashier)), ('s8', pg_temp.job(:a_cashier));
select is(pg_temp.pay(:a_owner, pg_temp.line('s7', :a_cashier)), 'ok', 's7 is paid');
update public.staff_profiles set is_incentive_approval_needed = true where id = :a_cashier;
select is(pg_temp.team(:a_owner, 's7', :a_field2, '{}', 'Swapped'), 'ok', 'and taken back, once somebody approves it');
select id as s8 from public.incentive_lines where id = pg_temp.line('s8', :a_cashier) \gset
create temp table seen as select pg_temp.read_as(:a_owner, format('select public.earnings_settle_preview(array[%L]::uuid[])', :'s8')) as p;
select is((select string_agg((x ->> 'what') || ' ' || (x ->> 'used'), ', ' order by x ->> 'what') || ' = ' || max(p ->> 'total')
           from seen, jsonb_array_elements(p -> 'people' -> 0 -> 'lines') x), 'not_approved 0, pay 300.00 = 300.00', 'the view before paying names it');
select is(pg_temp.pay(:a_owner, :'s8'), 'ok', 'and the payment goes through without it');
select is(pg_temp.read_as(:a_owner, format('select public.earnings_settle_preview(array[%L]::uuid[])', :'s8')) ->> 'total', '0', 'a line paid meanwhile is no longer counted');

-- (g) A workspace that takes no team any more: who went along may stay, nobody is added.
update public.workspaces set is_team_allowed = false where id = :ws_iv;
select is(pg_temp.team(:a_owner, 's6', :a_field2, array[:a_field1]::uuid[], 'Swapped'), 'ok', 'the assigned person is corrected');
select is(pg_temp.team(:a_owner, 's6', :a_field2, array[:a_field1, :a_reception]::uuid[], 'Swapped'), 'team_not_allowed', 'another companion is not');

select * from finish();
rollback;
