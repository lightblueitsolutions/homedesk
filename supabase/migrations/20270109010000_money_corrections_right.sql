-- Money corrections do what they say (DL-6043, card TC-P22M13-11). Nothing that exists is changed.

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

-- A refund is money going out. "Less" of it is money that did not go out: a line above zero, never more than is
-- left of the refund. "More" of it is one more refund, with every limit a refund has, out of the same hands: the desk or
-- the person that gave the first one back, also when who is on the order has changed since.
select pg_temp.swap(p_function => 'app.money_correct_payment(jsonb)', p_from => $x$
  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';$x$, p_to => $x$
  if v_orig.kind = 'refund' and p_args ->> 'direction' = 'plus' then
    if not app.money_is_office(v_job) then
      perform app.jobs_fail('office_refunds', 'The office records money given back.', '42501');
    end if;
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, v_orig.payment_mode_id);
    if exists (select 1 from public.payment_modes m
               where m.tenant_id = v_orig.tenant_id and m.id = v_mode and m.base_key = 'pay_later') then
      perform app.jobs_fail('pay_later_final_only', 'Pay Later is used only for the final payment.');
    end if;
    v_left := -(select t.balance_due_amount from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t);
    if v_amount > v_left then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
    end if;
    if v_amount > (select g.money from app.money_give_back_split(v_job.tenant_id, app.money_bill_id(v_job), v_left) g)
       and exists (select 1 from app.money_pay_later_not_paid(v_job.tenant_id, app.money_bill_id(v_job)) n where n.unpaid > 0 or n.written_off > 0) then
      perform app.jobs_fail('pay_later_refund_first', 'Part of this bill is still owed on Pay Later. Correct that payment first.');
    end if;
    if v_orig.collected_by_staff_id is not null and not v_orig.is_desk_collection then
      perform app.money_lock_holder(v_orig.collected_by_staff_id);
    end if;
    v_id := app.money_insert_payment(v_job, 'refund', v_mode, v_amount, null,
      row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id, v_orig.is_desk_collection)::app.money_collector_t,
      null, v_reason, v_key);
    return jsonb_build_object('id', v_id);
  elsif v_orig.kind = 'refund' and p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_plus';
    select v_orig.amount - coalesce(sum(c.signed_amount), 0) into v_left
    from public.payments c where c.tenant_id = v_orig.tenant_id and c.corrects_payment_id = v_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := v_orig.payment_mode_id;
    v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                       v_orig.is_desk_collection)::app.money_collector_t;
  elsif p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';$x$);

-- Taking a driver's cash out of the books waits for a handover of the same driver, as it does for staff.
select pg_temp.swap(p_function => 'app.money_insert_payment_at(public.jobs, uuid, text, uuid, numeric, text, app.money_collector_t, uuid, text, uuid)',
  p_from => $x$    elsif v_before < p_amount then
      perform app.jobs_fail('more_than_in_hand', 'This driver does not hold that much cash. Reverse the handover first.');
    end if;$x$, p_to => $x$    else
      perform app.money_lock_holder(p_collector.driver_id);
      v_before := app.money_driver_cash(p_job.tenant_id, p_collector.driver_id);
      if v_before < p_amount then
        perform app.jobs_fail('more_than_in_hand', 'This driver does not hold that much cash. Reverse the handover first.');
      end if;
    end if;$x$);

-- Who is not a driver any more gets no new driver pay, but what they were paid can still be put right.
select pg_temp.swap(p_function => 'app.tg_driver_payouts_guard()', p_from => $x$    if new.staff_id is not null and not exists ($x$,
  p_to => $x$    if new.line_kind = 'payout' and new.staff_id is not null and not exists ($x$);

drop function pg_temp.swap(regprocedure, text, text);
