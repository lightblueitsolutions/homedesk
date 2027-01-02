-- Cash that somebody still held when they left (DL-6049, card TC-P22M13-17).
begin;
\ir _fixtures.psql

select plan(37);

-- The field person of the fixtures holds 50 that was taken for the first location, and a code is waiting for them.
\set field '''d1c00000-0000-4000-8000-000000000007'''
create function pg_temp.take(p_user uuid, p_args jsonb default '{}', p_action text default 'receive_left_staff') returns text language plpgsql as $$
declare v_hint text; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v := pg_temp.money(p_action, jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from_staff_id', 'd1c00000-0000-4000-8000-000000000007',
                       'counted_amount', '30', 'reason', 'Left suddenly', 'request_key', gen_random_uuid()) || p_args);
  perform set_config('request.jwt.claims', '', true);
  return coalesce(v ->> 'left_in_hand', v ->> 'repeated', 'ok');
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(nullif(v_hint, ''), sqlstate || ' ' || sqlerrm);
end;
$$;
create function pg_temp.held() returns numeric language sql as $$
  select cash_in_hand_amount from app.money_staff_cash('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000007') $$;
create function pg_temp.list(p_user uuid) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v := public.money_receive_list('d1b00000-0000-4000-8000-000000000001');
  perform set_config('request.jwt.claims', '', true);
  return jsonb_build_object('may', v -> 'can_receive_left', 'left', (select x -> 'has_left' from jsonb_array_elements(v -> 'staff') x where x ->> 'staff_id' = 'd1c00000-0000-4000-8000-000000000007'));
end;
$$;
select is(pg_temp.held(), 50::numeric, 'before: the person holds 50');

-- Somebody who still has an account confirms with the code.
select is(pg_temp.take(:a_owner), 'code_needed', 'not for a person who works here: they have the code');
select is(pg_temp.list(:a_owner), '{"may": true, "left": false}', 'the page asks for the code');
update public.staff_profiles set status = 'suspended', suspended_at = now() where id = :field;
select is(pg_temp.take(:a_owner), 'code_needed', 'nor for somebody who is only suspended');
update public.staff_profiles set status = 'disabled', suspended_at = null, disabled_at = now() where id = :field;
select is(pg_temp.take(:a_owner, '{}', 'start_handover'), 'staff_invalid', 'after they left no code can be made for them');

-- Who may.
select is(pg_temp.list(:a_owner), '{"may": true, "left": true}', 'the Super Admin sees that they left and may take it in');
select is(pg_temp.list(:a_manager), '{"may": true, "left": true}', 'so does the manager of the location');
select is(pg_temp.take(:a_reception), 'not_allowed', 'the front desk may not');
select is(pg_temp.take(:a_cashier), 'not_allowed', 'nor the cashier, who may receive cash but is no manager');
select is(pg_temp.list(:a_cashier), '{"may": false, "left": true}', 'the page tells the cashier so');
select is(pg_temp.take(:b_owner), 'not_allowed', 'nor another company');
update public.role_permissions p set is_granted = false from public.staff_profiles s where s.id = :a_manager and p.role_id = s.role_id and p.permission_key = 'money.receive_handover';
update public.branches set in_charge_staff_id = null where id = :a_branch_parent;
select is(pg_temp.take(:a_manager), 'not_allowed', 'nor a manager without the right to receive cash');
update public.role_permissions p set is_granted = true from public.staff_profiles s where s.id = :a_manager and p.role_id = s.role_id and p.permission_key = 'money.receive_handover';

-- What must be given.
select is(pg_temp.take(:a_manager, '{"reason": "  "}'), 'reason_required', 'a reason is needed');
select is(pg_temp.take(:a_manager, '{"counted_amount": "50.01"}'), 'more_than_in_hand', 'never more than they hold');
select is(pg_temp.take(:a_manager, '{"counted_amount": "0"}'), 'amount_invalid', 'nor nothing');
select is(pg_temp.take(:a_owner, jsonb_build_object('branch_id', (select id from public.branches b where b.tenant_id = :tenant_a and b.is_active and b.id <> :a_branch_parent
    and not exists (select 1 from public.staff_branches sb where sb.staff_id = :field and sb.branch_id = b.id and sb.is_active)
    and not exists (select 1 from public.payments p where p.branch_id = b.id and p.collected_by_staff_id = :field) limit 1))), 'staff_invalid', 'nor at a location they have nothing to do with');
select is(pg_temp.held(), 50::numeric, 'nothing was taken in by all these tries');

-- Taken in, with a difference.
select is(pg_temp.take(:a_manager, '{"request_key": "a7000000-0000-4000-8000-000000000001"}'), '20.00', '30 of the 50 is taken in: 20 stays open');
select is(pg_temp.take(:a_manager, '{"request_key": "a7000000-0000-4000-8000-000000000001"}'), 'true', 'the same save twice counts once');
select is(pg_temp.held(), 20::numeric, 'the books say 20');
select is((select concat_ws(' ', kind, amount, expected_amount, is_without_code, reason, attempt_id is null, received_by_staff_id = :a_manager) from public.cash_handovers where request_key = 'a7000000-0000-4000-8000-000000000001'),
  'staff 30.00 50.00 t Left suddenly t t', 'the record holds both amounts, the reason, the receiver, and that there was no code');
select is((select l.new_values - 'from_staff_id' from public.activity_log l join public.cash_handovers h on h.id = l.record_id where h.request_key = 'a7000000-0000-4000-8000-000000000001' and l.action = 'money.handover.without_code'),
  '{"amount": 30.00, "difference": 20.00, "expected_amount": 50.00, "is_without_code": true}', 'the activity log says that no code was used, and the difference');
select is((select l.created_by from public.activity_log l join public.cash_handovers h on h.id = l.record_id where h.request_key = 'a7000000-0000-4000-8000-000000000001' and l.action = 'money.handover.without_code'), :a_manager::uuid, 'and who did it');
select is((select count(*) from public.cash_handover_attempts where from_staff_id = :field and status = 'waiting'), 0::bigint, 'the code that was waiting is ended');
select pg_temp.login_as(:a_owner);
select is((select jsonb_build_object('w', x -> 'is_without_code', 'e', x -> 'expected_amount') from jsonb_array_elements(public.money_cash_overview() -> 'handovers') x where (x ->> 'is_without_code')::boolean), '{"w": true, "e": 50.00}', 'the Cash overview marks it');
select pg_temp.login_as(:a_manager);
select is((select count(*) from generate_series(-1, 1) d, jsonb_array_elements(public.money_desk_statement(app.tenant_today(:tenant_a) + d) -> 'received') x where (x ->> 'is_without_code')::boolean), 1::bigint, 'and so does the statement of the person who took it in');
select set_config('request.jwt.claims', '', true);
select is(pg_temp.take(:a_owner, '{"counted_amount": "20"}'), '0.00', 'the rest can follow later');
select is(pg_temp.take(:a_owner, '{"counted_amount": "1"}'), 'nothing_in_hand', 'and then there is nothing left');

-- Somebody who is switched on again sees it in their own list.
update public.staff_profiles set status = 'active', disabled_at = null where id = :field;
select pg_temp.login_as(:field);
select is((select jsonb_agg(jsonb_build_array(x -> 'is_without_code', x -> 'amount', x -> 'expected_amount') order by x -> 'amount') from jsonb_array_elements(public.money_my_cash() -> 'recent') x where (x ->> 'is_without_code')::boolean),
  '[[true, 20.00, 20.00], [true, 30.00, 50.00]]', 'switched on again, the person sees what was taken in without their code');
select set_config('request.jwt.claims', '', true);

-- Every location they had to do with is closed: the Super Admin receives it at any other.
set local session_replication_role = replica;
delete from public.cash_handovers where from_staff_id = :field;
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :field;
select b.id as other_place from public.branches b where b.tenant_id = :tenant_a and b.is_active and b.id <> :a_branch_parent
    and not exists (select 1 from public.staff_branches sb where sb.staff_id = :field and sb.branch_id = b.id and sb.is_active)
    and not exists (select 1 from public.payments p where p.branch_id = b.id and p.collected_by_staff_id = :field) order by b.id limit 1 \gset
create function pg_temp.listed(p_user uuid, p_branch uuid) returns boolean language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v := public.money_receive_list(p_branch);
  perform set_config('request.jwt.claims', '', true);
  return exists (select 1 from jsonb_array_elements(v -> 'staff') x where x ->> 'staff_id' = 'd1c00000-0000-4000-8000-000000000007');
end;
$$;
select is(pg_temp.listed(:a_owner, :'other_place'), false, 'not listed at a strange location while one of theirs is open');
update public.branches b set is_active = false where b.tenant_id = :tenant_a and b.id <> :'other_place'
  and (exists (select 1 from public.staff_branches sb where sb.staff_id = :field and sb.branch_id = b.id) or exists (select 1 from public.payments p where p.branch_id = b.id and p.collected_by_staff_id = :field));
set local session_replication_role = origin;
select is(pg_temp.listed(:a_owner, :'other_place'), true, 'listed for the Super Admin once all of theirs are closed');
insert into public.staff_branches (tenant_id, staff_id, branch_id, is_active) select :tenant_a, :a_manager, :'other_place', true on conflict do nothing;
update public.branches set in_charge_staff_id = :a_manager where id = :'other_place';
select is(pg_temp.take(:a_manager, jsonb_build_object('branch_id', :'other_place')), 'staff_invalid', 'a manager of another location may not take it in');
select is(pg_temp.take(:a_owner, jsonb_build_object('branch_id', :'other_place', 'counted_amount', pg_temp.held())), '0.00', 'the Super Admin may');
select is((select branch_id from public.cash_handovers where from_staff_id = :field and is_without_code), :'other_place'::uuid, 'and it is booked where it was received');

-- The record itself.
select throws_ok($$ insert into public.cash_handovers (tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount, expected_amount, business_date, request_key, created_by)
  select tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, 1, 1, business_date, gen_random_uuid(), created_by from public.cash_handovers where is_without_code limit 1 $$, '23514', null, 'a staff handover without a code that does not say so is refused');
select throws_ok($$ update public.cash_handovers set is_without_code = false where is_without_code $$, '42501', null, 'and the mark can never be taken off');
select ok(not has_function_privilege('authenticated', 'app.money_receive_left_staff(jsonb)', 'execute'), 'the only way in is the money door');

select * from finish();
rollback;
