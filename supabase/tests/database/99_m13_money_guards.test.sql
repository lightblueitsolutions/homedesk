-- Money is only ever added to (M13). First: nobody, not even the owner of the database, removes a money
-- record or changes its amount. Then: what the money doors refuse, and that pressing twice records once.
-- scripts/money-coverage.mjs shows which statements of the money code no test reaches.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(70);

create function pg_temp.w(p_name text) returns uuid language sql stable as $$ select val::uuid from world where tenant = 'd1000000-0000-4000-8000-000000000000' and name = p_name $$;
create function pg_temp.says(p_door text, p_action text, p_args text) returns text language sql as $$
  select split_part(split_part(pg_temp.try_it('d1c00000-0000-4000-8000-000000000001', 'service_role', pg_temp.door_sql(p_door, p_action, p_args, 'd1000000-0000-4000-8000-000000000000')), '|', 1), ' ', 3) $$;
-- One statement by the owner of the database, for nothing: what it was told, or "went through".
create function pg_temp.told(p_sql text) returns text language plpgsql as $$
begin
  begin
    execute pg_temp.fill('d1000000-0000-4000-8000-000000000000', p_sql);
    raise exception 'went through' using errcode = 'P0099';
  exception when others then
    return case when sqlstate = 'P0099' then sqlerrm else sqlstate || ' ' || sqlerrm end;
  end;
end;
$$;

-- ------------------------------------------------------------------------------ only ever added to
create temp table money_tables as
select t from unnest(string_to_array('payments invoice_rows delivery_fees urgent_surcharges short_payments job_payment_choices cash_handovers cash_handover_attempts cash_limit_overrides day_closes incentive_rules incentive_lines incentive_job_shares incentive_disputes driver_payouts promoter_pay_lines wallets wallet_entries point_entries vouchers voucher_codes voucher_uses sms_credit_entries subscription_payments', ' ')) t;
select ok(pg_temp.told(format('delete from public.%I where tenant_id = %L', t, :tenant_a)) like '42501 %never%' or not (xpath('/row/n/text()', query_to_xml(format('select exists (select 1 from public.%I where tenant_id = %L) n', t, :tenant_a), false, true, '')))[1]::text::boolean,
          format('no row of %s can be removed', t)) from money_tables;
select ok(pg_temp.told(format('update public.%I set %I = %I + 1 where tenant_id = %L', c.table_name, c.column_name, c.column_name, :tenant_a)) not in ('went through'),
          format('%s.%s never changes', c.table_name, c.column_name))
from information_schema.columns c join money_tables m on m.t = c.table_name
where c.table_schema = 'public' and (c.table_name, c.column_name) in (('payments', 'amount'), ('invoice_rows', 'amount'), ('delivery_fees', 'amount'), ('cash_handovers', 'amount'),
  ('cash_handover_attempts', 'counted_amount'), ('day_closes', 'counted_desk_cash_amount'), ('incentive_lines', 'amount'), ('driver_payouts', 'calculated_amount'), ('promoter_pay_lines', 'amount'),
  ('wallets', 'pay_later_balance_amount'), ('wallets', 'prepaid_balance_amount'), ('point_entries', 'points'), ('voucher_uses', 'discount_amount'), ('sms_credit_entries', 'credits'));

-- ------------------------------------------------------------------------------ what was decided stays decided
select is(pg_temp.told(q), a, n) from (values
  ('update public.incentive_lines set status = ''approved'' where id = ''@line_settled''', '42501 A settled incentive line never changes.', 'a paid incentive stays paid'),
  ('update public.incentive_lines set status = ''settled'' where id = ''@line_pending''', '42501 An incentive line cannot move from pending_approval to settled.', 'an incentive is approved before it is paid'),
  ('update public.incentive_lines set updated_at = now() where id = ''@line_approved''', '42501 An incentive line changes only by moving its status forward.', 'an incentive changes only by a decision'),
  ('update public.incentive_lines set status = ''approved'', decided_by = ''@owner'', decided_at = now() where id = ''@line_pending''; update public.incentive_lines set status = ''settled'', settled_at = now(), settled_by = ''@owner'', decided_by = ''@owner_hand'' where id = ''@line_pending''', '42501 The approval of an incentive line never changes.', 'paying an incentive keeps who approved it'),
  ('update public.incentive_lines set by_hand_staff_ids = array[''@field''::uuid] where id = ''@line_approved''', '42501 Who decided an amount never changes.', 'who decided an amount stays'),
  ('update public.promoter_pay_lines set status = ''settled'' where id = ''@promoter_pending''', '42501 A promoter pay line cannot move from pending_approval to settled.', 'promoter pay is approved before it is paid'),
  ('update public.promoter_pay_lines set status = ''settled'', decided_by = ''@owner_hand'', decided_at = now() - interval ''9 days'' where id = ''@promoter_approved''', '42501 The approval of a promoter pay line never changes.', 'paying a promoter keeps who approved it'),
  ('update public.cash_handover_attempts set counted_amount = 1 where status = ''waiting'' and tenant_id = ''d1000000-0000-4000-8000-000000000000''', '42501 A finished handover attempt cannot change.', 'the cash counted for a handover stays'),
  ('truncate public.cash_handover_attempts cascade', '42501 Rows in cash_handover_attempts can never be changed or deleted.', 'handover records cannot be emptied'),
  ('update public.wallets set customer_id = ''@job_new_person'' where customer_id = ''@customer''', '42501 A wallet belongs to one customer for good.', 'a wallet stays with its customer'),
  ('update public.voucher_codes set code = ''OTHER1''', '42501 A coupon code cannot change.', 'a coupon code stays'),
  ('update public.payment_modes set is_cash_like = true where base_key = ''prepaid_balance''', '42501 The name and cash-like setting of a built-in payment mode are fixed.', 'prepaid money is never cash')
) x(q, a, n);

-- ------------------------------------------------------------------------------ what the doors refuse
select is(pg_temp.says(d, a, q), k, format('%s %s: %s', d, a, n)) from (values
  ('money_action', 'add_invoice_row', '{"job_id":"@job_gone","amount":"100","invoice_number":"G-1","request_key":"@new"}', 'job_ended', 'no bill on a cancelled order'),
  ('money_action', 'add_invoice_row', '{"job_id":"@job_done","amount":"100","invoice_number":"G-2","request_key":"@new"}', 'reason_required', 'a bill after Completed needs a reason'),
  ('money_action', 'mark_no_invoice', '{"job_id":"@job_gone","reason":"Guard","request_key":"@new"}', 'job_ended', 'nor "No invoice"'),
  ('money_action', 'mark_no_invoice', '{"job_id":"@job_plain","reason":" ","request_key":"@new"}', 'reason_required', '"No invoice" needs a reason'),
  ('money_action', 'correct_invoice_row', '{"row_id":"@bill","amount":"10","direction":"sideways","reason":"Guard","request_key":"@new"}', 'value_invalid', 'more or less, nothing else'),
  ('money_action', 'correct_invoice_row', '{"row_id":"@bill","amount":"99999999","direction":"minus","reason":"Guard","request_key":"@new"}', 'correction_too_large', 'a bill never goes below zero'),
  ('money_action', 'correct_payment', '{"payment_id":"@payment","amount":"5","direction":"minus","reason":"","request_key":"@new"}', 'reason_required', 'a correction needs a reason'),
  ('money_action', 'correct_payment', '{"payment_id":"@payment","amount":"5","direction":"sideways","reason":"Guard","request_key":"@new"}', 'value_invalid', 'more or less, nothing else'),
  ('money_action', 'correct_payment', '{"payment_id":"@payment","amount":"99999999","direction":"minus","reason":"Guard","request_key":"@new"}', 'correction_too_large', 'never takes back more than was paid'),
  ('money_action', 'set_delivery_fee', '{"job_id":"@job_gone","is_customer_paying":true,"amount":"20","request_key":"@new"}', 'job_ended', 'no fee on a cancelled order'),
  ('money_action', 'set_delivery_fee', '{"job_id":"@job_done","is_customer_paying":true,"amount":"2001","request_key":"@new"}', 'reason_required', 'a fee after Completed needs a reason'),
  ('money_action', 'close_day', '{"branch_id":"@branch","business_date":"yesterday","counted_amount":"0","request_key":"@new"}', 'date_invalid', 'only a real day can be closed'),
  ('pay_later_action', 'record_settlement', '{"customer_id":"@customer","branch_id":"@branch","amount":"99999999","payment_mode_id":"@mode_cash","request_key":"@new"}', 'more_than_owed', 'nobody pays more than is owed'),
  ('pay_later_action', 'record_settlement', replace('{"customer_id":"@nobody","branch_id":"@branch","amount":"1","payment_mode_id":"@mode_cash","request_key":"@new"}', '@nobody', (select c.id::text from public.customers c where c.tenant_id = :tenant_a and not exists (select 1 from public.wallets x where x.customer_id = c.id) order by c.id limit 1)), 'nothing_owed', 'nor for somebody who owes nothing')
) x(d, a, q, k, n);

-- ------------------------------------------------------------------------------ a second press records nothing
create function pg_temp.twice(p_door text, p_action text, p_args text, p_table text) returns text language plpgsql as $$
declare
  v_sql text := pg_temp.door_sql(p_door, p_action, replace(p_args, '@new', gen_random_uuid()::text), 'd1000000-0000-4000-8000-000000000000');
  a jsonb; b jsonb; n0 bigint; n1 bigint; n2 bigint;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_sql := replace(v_sql, '$session', quote_literal(current_setting('request.jwt.claims')::jsonb ->> 'session_id'));
  execute format('select count(*) from public.%I', p_table) into n0;
  begin
    perform set_config('role', 'service_role', true);
    execute v_sql into a;
    perform set_config('role', 'none', true);
    execute format('select count(*) from public.%I', p_table) into n1;
    perform set_config('role', 'service_role', true);
    execute v_sql into b;
    perform set_config('role', 'none', true);
    execute format('select count(*) from public.%I', p_table) into n2;
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then
    return case when n1 = n0 then 'nothing recorded' when n2 <> n1 then 'recorded twice' when a ->> 'id' is distinct from b ->> 'id' then 'another answer' else 'once' end;
  when others then
    return sqlstate || ' ' || sqlerrm;
  end;
end;
$$;
select is(pg_temp.twice(d, a, q, t), 'once', format('%s %s pressed twice records once', d, a)) from (values
  ('money_action', 'add_invoice_row', '{"job_id":"@job_plain","amount":"100","invoice_number":"TWICE-1","request_key":"@new"}', 'invoice_rows'),
  ('money_action', 'correct_invoice_row', '{"row_id":"@bill","amount":"1","direction":"plus","reason":"Guard","request_key":"@new"}', 'invoice_rows'),
  ('money_action', 'mark_no_invoice', '{"job_id":"@job_plain","reason":"Guard","request_key":"@new"}', 'invoice_rows'),
  ('money_action', 'set_delivery_fee', '{"job_id":"@job","is_customer_paying":true,"amount":"21","reason":"Guard","request_key":"@new"}', 'delivery_fees'),
  ('money_action', 'correct_payment', '{"payment_id":"@payment","amount":"1","direction":"minus","reason":"Guard","request_key":"@new"}', 'payments'),
  ('pay_later_action', 'record_settlement', '{"customer_id":"@customer","branch_id":"@branch","amount":"1","payment_mode_id":"@mode_cash","request_key":"@new"}', 'payments')
) x(d, a, q, t);

select * from finish();
rollback;
