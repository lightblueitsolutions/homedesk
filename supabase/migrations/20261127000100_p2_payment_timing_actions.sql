-- P2 delivery payment modes 2/2: the actions and the read (DL-850 to DL-862). Tier C (money).
-- Cards TC-P2M6-01 to TC-P2M6-05 in docs/tier-c/p2-m6-payment-timing.md.
--
-- Same design as every money action: security definer functions in the app schema, reachable only
-- through the server-only money_action door with the person's live session and verified visitor
-- address. Each checks who may do it; refusals carry a short key in HINT.
--
--   set_payment_choice   Advance or Pay on delivery for one open order, or for several orders
--                        (job_ids) in one transaction (DL-852, review S1).
--   complete_and_collect The last step in ONE save (DL-854 to DL-857): the invoice when it is not
--                        there yet, the balance in one or more payment modes, then Completed. If any
--                        part is refused, nothing is saved. Every part runs the existing reviewed
--                        function (add_invoice_row, record_payment, move_job_stage / field_complete)
--                        with all its rules; nothing here bypasses them.
--   money_job_payment    The read for the job sheet, first entry and the phone (DL-858).

-- ---------------------------------------------------------------------------
-- How is this order paid? The latest choice, else the workspace default, else Pay on delivery.
-- ---------------------------------------------------------------------------

create or replace function app.money_job_is_advance(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (select c.is_advance from public.job_payment_choices c
     where c.tenant_id = p_job.tenant_id and c.job_id = p_job.id
     order by c.created_at desc, c.id desc limit 1),
    (select w.is_advance_payment_default from public.workspaces w
     where w.tenant_id = p_job.tenant_id and w.id = p_job.workspace_id),
    false)
$$;

comment on function app.money_job_is_advance(public.jobs) is
  'True when the order is paid in advance: its latest choice, else its workspace default (DL-851).';

-- Who may choose: whoever records money on the job, or whoever records first entries in its branch
-- (reception sets it while taking the order, DL-852).
create or replace function app.money_may_choose_payment(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(app.money_may_record(p_job)
                  or (app.has_permission('jobs.create_first_entry') and app.can_see_branch(p_job.branch_id)), false)
$$;

create or replace function app.money_set_payment_choice(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_job     public.jobs;
  v_advance boolean;
  v_id      text;
  v_n       integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if jsonb_typeof(p_args -> 'is_advance') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Choose advance or pay on delivery.', '22023');
  end if;
  -- Several orders saved together at first entry (review S1): all of them in this one
  -- transaction, so the choice is saved on every order or on none.
  if p_args ? 'job_ids' then
    if jsonb_typeof(p_args -> 'job_ids') is distinct from 'array'
       or jsonb_array_length(p_args -> 'job_ids') not between 1 and 10 then
      perform app.jobs_fail('value_invalid', 'Give between one and ten orders.', '22023');
    end if;
    for v_id in select jsonb_array_elements_text(p_args -> 'job_ids') loop
      perform app.money_set_payment_choice(
        jsonb_build_object('job_id', v_id, 'is_advance', p_args -> 'is_advance'));
      v_n := v_n + 1;
    end loop;
    return jsonb_build_object('is_advance', (p_args ->> 'is_advance')::boolean, 'orders', v_n);
  end if;
  v_advance := (p_args ->> 'is_advance')::boolean;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_choose_payment(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot change how this order is paid.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  -- Nothing to record when the order is already paid this way.
  if app.money_job_is_advance(v_job) = v_advance then
    return jsonb_build_object('is_advance', v_advance, 'changed', false);
  end if;
  insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_advance, clock_timestamp(), v_caller.staff_id);
  return jsonb_build_object('is_advance', v_advance, 'changed', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- The last step: invoice, payments, Completed, in one save.
-- ---------------------------------------------------------------------------

-- A one-time key for part n of a save, made from the save's own key (a repeat of the same save
-- finds the same parts and gets the earlier results, as every money action does).
create or replace function app.money_part_key(p_key uuid, p_part text) returns uuid
language sql immutable
set search_path = ''
as $$ select md5(p_key::text || ':' || p_part)::uuid $$;

create or replace function app.money_complete_and_collect(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_job      public.jobs;
  v_pays     jsonb := p_args -> 'payments';
  v_pay      jsonb;
  v_i        integer := 0;
  v_ids      jsonb := '[]'::jsonb;
  v_number   text := nullif(btrim(p_args ->> 'invoice_number'), '');
  v_amount   text := nullif(btrim(p_args ->> 'invoice_amount'), '');
  v_note     text := nullif(btrim(p_args ->> 'proof_note'), '');
  v_who      jsonb := '{}'::jsonb;
  v_out      jsonb;
  v_expected numeric;
  v_live     numeric;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);

  -- A repeat of this same save (same key: its parts are already there, or it had no parts) by the
  -- person who completed the job returns the same answer and writes nothing.
  if v_job.completed_at is not null then
    if v_job.completed_by = v_caller.staff_id
       and (exists (select 1 from public.payments p
                    where p.tenant_id = v_job.tenant_id and p.request_key = app.money_part_key(v_key, 'pay1'))
            or exists (select 1 from public.invoice_rows r
                       where r.tenant_id = v_job.tenant_id and r.request_key = app.money_part_key(v_key, 'invoice'))
            or (coalesce(jsonb_array_length(case when jsonb_typeof(v_pays) = 'array' then v_pays end), 0) = 0
                and v_number is null and v_amount is null)) then
      return jsonb_build_object('completed', true, 'repeated', true);
    end if;
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.is_pending_lead then
    perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
  end if;

  if v_pays is null or jsonb_typeof(v_pays) = 'null' then
    v_pays := '[]'::jsonb;
  end if;
  if jsonb_typeof(v_pays) <> 'array' or jsonb_array_length(v_pays) > 6 then
    perform app.jobs_fail('value_invalid', 'Give at most six payment lines.', '22023');
  end if;

  -- A window opened earlier must not save over what others did since (review B1): the balance it
  -- showed must still be the balance now, and it may add the invoice only while there is none.
  begin
    v_expected := (p_args ->> 'expected_balance')::numeric;
  exception when others then
    v_expected := null;
  end;
  if v_expected is null then
    perform app.jobs_fail('value_invalid', 'Open the window again.', '22023');
  end if;
  select t.balance_due_amount into v_live from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
  if v_live is distinct from v_expected then
    perform app.jobs_fail('due_changed', 'The amount to collect has changed. Open the window again.');
  end if;
  if (v_number is not null or v_amount is not null)
     and not ('invoice_missing' = any (app.job_money_blockers(v_job.id))) then
    perform app.jobs_fail('invoice_exists', 'The invoice is already entered. Open the window again.');
  end if;

  -- Who has the money: the same choice for every line (the person themself by default).
  if p_args ? 'collected_by_staff_id' then
    v_who := v_who || jsonb_build_object('collected_by_staff_id', p_args -> 'collected_by_staff_id');
  end if;
  if p_args ? 'collected_by_external_driver_id' then
    v_who := v_who || jsonb_build_object('collected_by_external_driver_id', p_args -> 'collected_by_external_driver_id');
  end if;

  -- 1. The invoice (DL-855): asked for here when the bill has none and the job is not marked "No invoice".
  if v_number is not null or v_amount is not null then
    v_out := app.money_add_invoice_row(jsonb_build_object(
      'job_id', v_job.id, 'invoice_number', v_number, 'amount', v_amount,
      'request_key', app.money_part_key(v_key, 'invoice')));
  end if;

  -- 2. The balance, in one or more of the company's payment modes (DL-856). Each line is a final
  -- payment with every rule of record_payment (active mode, not more than the balance, Pay Later
  -- limit and override, "only the assigned person" switch).
  for v_pay in select value from jsonb_array_elements(v_pays)
  loop
    v_i := v_i + 1;
    if jsonb_typeof(v_pay) <> 'object' then
      perform app.jobs_fail('value_invalid', 'A payment line is not valid.', '22023');
    end if;
    v_out := app.money_record_payment(v_who || jsonb_build_object(
      'job_id', v_job.id, 'kind', 'final',
      'payment_mode_id', v_pay -> 'payment_mode_id',
      'amount', v_pay ->> 'amount',
      'reference', v_pay ->> 'reference',
      'pay_later_override_reason', v_pay ->> 'pay_later_override_reason',
      'request_key', app.money_part_key(v_key, 'pay' || v_i)));
    v_ids := v_ids || jsonb_build_array(v_out -> 'id');
  end loop;

  -- 3. Completed, through the same rules as the Completed button (a person on the job also leaves
  -- the delivery note). Unpaid balance or a missing invoice refuses it, and the whole save with it.
  if app.field_on_team(v_job) then
    perform app.field_complete(v_job.id, v_note);
  else
    perform public.move_job_stage(v_job.id, app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'completed'), null);
  end if;
  return jsonb_build_object('completed', true, 'payment_ids', v_ids);
end;
$$;

-- ---------------------------------------------------------------------------
-- The door, with the three new actions. Every earlier action is unchanged.
-- ---------------------------------------------------------------------------

create or replace function public.money_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'add_invoice_row' then v_out := app.money_add_invoice_row(v);
    when 'correct_invoice_row' then v_out := app.money_correct_invoice_row(v);
    when 'set_invoice_number' then v_out := app.money_set_invoice_number(v);
    when 'mark_no_invoice' then v_out := app.money_mark_no_invoice(v);
    when 'set_delivery_fee' then v_out := app.money_set_delivery_fee(v);
    when 'record_payment' then v_out := app.money_record_payment(v);
    when 'correct_payment' then v_out := app.money_correct_payment(v);
    when 'start_handover' then v_out := app.money_start_handover(v);
    when 'confirm_handover' then v_out := app.money_confirm_handover(v);
    when 'cancel_handover' then v_out := app.money_cancel_handover(v);
    when 'record_driver_handover' then v_out := app.money_record_driver_handover(v);
    when 'reverse_handover' then v_out := app.money_reverse_handover(v);
    when 'close_day' then v_out := app.money_close_day(v);
    when 'override_driver_limit' then v_out := app.money_override_driver_limit(v);
    when 'set_payment_choice' then v_out := app.money_set_payment_choice(v);
    when 'complete_and_collect' then v_out := app.money_complete_and_collect(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown money action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id or number from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.money_action(uuid, inet, text, jsonb) is
  'Server only: runs one money action as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- The read: how this order is paid, and what the last step needs (DL-858).
-- ---------------------------------------------------------------------------

create or replace function public.money_job_payment(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_default boolean;
  v_type    text;
  v_totals  record;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select w.is_advance_payment_default, w.workspace_type into v_default, v_type
  from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));
  return jsonb_build_object(
    'job_id', v_job.id,
    'workspace_type', v_type,
    'is_advance', app.money_job_is_advance(v_job),
    'is_advance_default', coalesce(v_default, false),
    'can_choose', app.money_may_choose_payment(v_job)
                  and v_job.completed_at is null and v_job.cancelled_at is null,
    -- With "only the assigned person" on and someone on the job, only that person collects (review N2).
    'can_collect', app.money_may_record(v_job)
                   and not (coalesce((select ts.is_completion_assigned_only from public.tenant_settings ts
                                      where ts.tenant_id = v_job.tenant_id), false)
                            and app.money_job_has_field_person(v_job)
                            and not app.is_assigned_to_job(v_job.id)),
    'needs_invoice', 'invoice_missing' = any (app.job_money_blockers(v_job.id)),
    'balance_due', v_totals.balance_due_amount,
    'paid', v_totals.paid_amount);
end;
$$;

comment on function public.money_job_payment(uuid) is
  'How an order is paid (advance or on delivery), who may change it, and what its last step still needs (DL-858).';

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function app.money_job_is_advance(public.jobs), app.money_may_choose_payment(public.jobs),
  app.money_set_payment_choice(jsonb), app.money_part_key(uuid, text), app.money_complete_and_collect(jsonb)
from public, anon, authenticated;
grant execute on function app.money_job_is_advance(public.jobs), app.money_may_choose_payment(public.jobs),
  app.money_set_payment_choice(jsonb), app.money_part_key(uuid, text), app.money_complete_and_collect(jsonb)
to service_role;

revoke execute on function public.money_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.money_action(uuid, inet, text, jsonb) to service_role;

revoke execute on function public.money_job_payment(uuid) from public, anon;
grant execute on function public.money_job_payment(uuid) to authenticated, service_role;
