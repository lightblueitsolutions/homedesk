-- Cash that somebody still held when they left (DL-6049, card TC-P22M13-17; Ibrahim's choice of 27 Dec 2026).
-- A handover needs the code that the person types on their own phone, so the cash of somebody whose account is
-- deactivated could never be taken in. A Branch Manager or the Super Admin with the right to receive cash can now record it
-- without a code, with a reason. What they counted and what was expected both stand in the record.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void
language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception 'The text to replace in % is not there exactly once.', p_function;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- A staff handover has its code, or it says that there was none and why.
alter table public.cash_handovers add column is_without_code boolean not null default false;
alter table public.cash_handovers drop constraint cash_handovers_check1;
alter table public.cash_handovers add constraint cash_handovers_check1
  check (kind <> 'staff' or (from_staff_id is not null and reverses_handover_id is null and (attempt_id is not null) <> is_without_code));
alter table public.cash_handovers add constraint cash_handovers_without_code
  check (not is_without_code or (kind = 'staff' and reason is not null and expected_amount is not null));

-- May the caller take in cash here without a code?
create function app.money_can_receive_left(p_branch_id uuid) returns boolean
language sql stable set search_path to '' as $$
  select app.money_can_receive(p_branch_id) and ((select app.is_owner()) or app.manages_branch(p_branch_id))
$$;
revoke all on function app.money_can_receive_left(uuid) from public, anon, authenticated;

-- Somebody who left, when every location they worked at or took cash at is closed: the Super Admin receives it anywhere.
create function app.money_left_without_place(p_tenant uuid, p_staff uuid) returns boolean
language sql stable set search_path to '' as $$
  select exists (select 1 from public.staff_profiles s where s.tenant_id = p_tenant and s.id = p_staff and s.status = 'disabled')
    and not exists (
      select 1 from public.branches b where b.tenant_id = p_tenant and b.is_active and (
        exists (select 1 from public.staff_branches sb where sb.tenant_id = p_tenant and sb.staff_id = p_staff and sb.branch_id = b.id and sb.is_active)
        or exists (select 1 from public.payments p where p.tenant_id = p_tenant and p.branch_id = b.id and p.collected_by_staff_id = p_staff
                     and p.is_cash_like and not p.is_desk_collection)))
$$;
revoke all on function app.money_left_without_place(uuid, uuid) from public, anon, authenticated;

create function app.money_receive_left_staff(p_args jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_branch  uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_from    uuid := nullif(p_args ->> 'from_staff_id', '')::uuid;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_counted numeric;
  v_cash    record;
  v_prev    jsonb;
  v_id      uuid;
  v_status  text;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('cash_handovers', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active)
     or not app.money_can_receive_left(v_branch) then
    perform app.jobs_fail('not_allowed', 'Only a Branch Manager or Super Admin who may receive cash here can do this.', '42501');
  end if;
  -- Held for the rest of this save, so that the account is not switched on again in the same moment.
  select s.status into v_status from public.staff_profiles s where s.tenant_id = v_caller.tenant_id and s.id = v_from for share;
  -- The same people as the page lists: who worked here, or holds cash that was taken for this location.
  if v_status is null
     or (not exists (select 1 from public.staff_branches sb where sb.tenant_id = v_caller.tenant_id and sb.staff_id = v_from and sb.branch_id = v_branch and sb.is_active)
         and not exists (select 1 from public.payments p where p.tenant_id = v_caller.tenant_id and p.branch_id = v_branch and p.collected_by_staff_id = v_from
                           and p.is_cash_like and not p.is_desk_collection)
         and not ((select app.is_owner()) and app.money_left_without_place(v_caller.tenant_id, v_from))) then
    perform app.jobs_fail('staff_invalid', 'Choose the staff member handing over cash.');
  end if;
  if v_status <> 'disabled' then
    perform app.jobs_fail('code_needed', 'This person still has an account. They confirm with the code.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_counted := app.money_amount(p_args ->> 'counted_amount');

  perform app.money_lock_holder(v_from);
  select * into v_cash from app.money_staff_cash(v_caller.tenant_id, v_from);
  if v_cash.cash_in_hand_amount <= 0 then
    perform app.jobs_fail('nothing_in_hand', 'This person has no cash to hand over.');
  end if;
  if v_counted > v_cash.cash_in_hand_amount then
    perform app.jobs_fail('more_than_in_hand', 'The amount counted is more than this person''s cash in hand.');
  end if;
  -- A code that was still waiting for them is of no use any more.
  update public.cash_handover_attempts set status = 'cancelled', ended_at = now()
  where tenant_id = v_caller.tenant_id and from_staff_id = v_from and status = 'waiting';

  perform app.money_lock_branch(v_branch);
  insert into public.cash_handovers (tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount, expected_amount, is_without_code, reason,
                                     business_date, request_key, created_by)
  values (v_caller.tenant_id, v_branch, 'staff', v_from, v_caller.staff_id, v_counted, v_cash.cash_in_hand_amount, true, v_reason,
          app.money_open_date(v_caller.tenant_id, v_branch), v_key, v_caller.staff_id)
  returning id into v_id;
  perform app.log_activity(v_caller.tenant_id, 'money.handover.without_code', 'cash_handovers', v_id, v_branch, null,
    jsonb_build_object('from_staff_id', v_from, 'amount', v_counted, 'expected_amount', v_cash.cash_in_hand_amount,
                       'difference', v_cash.cash_in_hand_amount - v_counted, 'is_without_code', true));
  return jsonb_build_object('id', v_id, 'left_in_hand', v_cash.cash_in_hand_amount - v_counted, 'received_at', now(),
                            'to_name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_caller.tenant_id and s.id = v_caller.staff_id));
end;
$$;
revoke all on function app.money_receive_left_staff(jsonb) from public, anon, authenticated;

select pg_temp.swap(p_function => 'public.money_action(uuid, inet, text, jsonb)',
  p_from => $x$    when 'reverse_handover' then$x$,
  p_to => $x$    when 'receive_left_staff' then v_out := app.money_receive_left_staff(v);
    when 'reverse_handover' then$x$);

-- The pages: who has left, whether this person may receive it, and which handover had no code.
select pg_temp.swap(p_function => 'public.money_receive_list(uuid)',
  p_from => $x$'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at)$x$,
  p_to => $x$'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at, 'has_left', sp.status = 'disabled')$x$);
select pg_temp.swap(p_function => 'public.money_receive_list(uuid)',
  p_from => $x$    'server_time', now()$x$,
  p_to => $x$    'can_receive_left', app.money_can_receive_left(p_branch_id),
    'server_time', now()$x$);
select pg_temp.swap(p_function => 'public.money_receive_list(uuid)',
  p_from => $x$            where sb.tenant_id = v_tenant and sb.branch_id = p_branch_id and sb.is_active) x$x$,
  p_to => $x$            where sb.tenant_id = v_tenant and sb.branch_id = p_branch_id and sb.is_active
            union
            select s.id from public.staff_profiles s
            where (select app.is_owner()) and s.tenant_id = v_tenant and s.status = 'disabled' and app.money_left_without_place(v_tenant, s.id)) x$x$);
-- Who is switched on again sees in their own list that no code of theirs was used.
select pg_temp.swap(p_function => 'public.money_my_cash()',
  p_from => $x$                                                    'to_name', s.full_name) as x$x$,
  p_to => $x$                                                    'to_name', s.full_name, 'is_without_code', h.is_without_code,
                                                    'expected_amount', h.expected_amount) as x$x$);
select pg_temp.swap(p_function => 'public.money_cash_overview(uuid)',
  p_from => $x$                                                       'reason', h.reason) as x$x$,
  p_to => $x$                                                       'reason', h.reason, 'is_without_code', h.is_without_code,
                                                       'expected_amount', h.expected_amount) as x$x$);
select pg_temp.swap(p_function => 'public.money_desk_statement(date, uuid)',
  p_from => $x$'branch_name', b.name, 'reason', h.reason, 'at', h.created_at)$x$,
  p_to => $x$'branch_name', b.name, 'reason', h.reason, 'at', h.created_at,
                                                              'is_without_code', h.is_without_code, 'expected_amount', h.expected_amount)$x$);

drop function pg_temp.swap(regprocedure, text, text);
