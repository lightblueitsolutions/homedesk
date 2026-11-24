-- Phase 3 step 14: SMS options (section 14 of "03 Phase 3"). Tier C (Phase 3 Tier C list item 10:
-- customer code for cancel and mobile change; also SMS credits). Decisions DL-1550 to DL-1569.
--
--   1. Cancellation control gets a third choice, "Needs customer code" (default stays as it is).
--      Without a code a cancellation waits for a manager, as with "Needs approval"; with the customer's
--      code it goes ahead at once (DL-1551).
--   2. Changing a customer's mobile needs a code sent to the NEW number while the company's switch is
--      on (default on) and SMS can be sent; otherwise it works as before (DL-1552).
--   3. Rating link and tracking link by SMS: two switches (default off). The link goes into a
--      registered text's {#url#} place (DLT's link value type); the stored copy hides it (DL-1553).
--   4. One server-only door, public.sms_options_action, and one read for staff, public.sms_options().
--
-- Codes reuse PR 57's pattern (DL-973): the SERVER checks the typed code in its own call
-- (public.sms_otp_verify, the try is saved for good), then this door uses it once
-- (app.sms_otp_consume). Every SMS goes through app.sms_queue / app.sms_otp_start: credits are taken
-- from the ledger in the same transaction and never go below zero.

-- ---------------------------------------------------------------------------
-- 1. Settings and columns
-- ---------------------------------------------------------------------------

alter table public.tenant_settings drop constraint tenant_settings_cancellation_control_check;
alter table public.tenant_settings add constraint tenant_settings_cancellation_control_check
  check (cancellation_control in ('any_staff_with_reason', 'needs_approval', 'needs_customer_code'));

-- What was sent by SMS is listed with what was opened in WhatsApp, marked by its channel.
alter table public.message_log add column channel text not null default 'whatsapp'
  check (channel in ('whatsapp', 'sms'));
comment on column public.message_log.channel is 'whatsapp: opened in WhatsApp by staff; sms: sent by HomeDesk as an SMS.';

-- A registered text may carry a link in DLT's link value type, {#url#} (DL-1553).
alter table public.sms_templates drop constraint sms_templates_body_check;
alter table public.sms_templates add constraint sms_templates_body_check
  check (char_length(body) between 10 and 640 and body ~ '\{#(var|url)#\}');

-- ---------------------------------------------------------------------------
-- 2. Filling a registered text: {#var#} (up to 30 characters, DLT's limit) and {#url#} (a https
--    link, up to 200 characters). Values are given in the order of the places in the text.
-- ---------------------------------------------------------------------------

create or replace function app.sms_fill(p_body text, p_values text[], p_hide integer default null,
  out body_real text, out body_shown text)
language plpgsql immutable
set search_path = ''
as $$
declare
  v_parts text[] := regexp_split_to_array(p_body, '\{#(var|url)#\}');
  v_kinds text[] := array(select m[1] from regexp_matches(p_body, '\{#(var|url)#\}', 'g') m);
  v_i     integer;
  v_val   text;
begin
  if cardinality(v_kinds) <> coalesce(cardinality(p_values), 0) then
    raise exception 'The SMS text needs % values.', cardinality(v_kinds) using errcode = '22023', hint = 'sms_values_invalid';
  end if;
  body_real := v_parts[1];
  body_shown := v_parts[1];
  for v_i in 1 .. coalesce(cardinality(p_values), 0) loop
    v_val := p_values[v_i];
    if v_val is null or v_val ~ '[\r\n]'
       or (v_kinds[v_i] = 'var' and char_length(v_val) > 30)
       or (v_kinds[v_i] = 'url' and (char_length(v_val) > 200 or v_val !~ '^https://[^\s]+$')) then
      raise exception 'An SMS value is not valid.' using errcode = '22023', hint = 'sms_values_invalid';
    end if;
    body_real := body_real || v_val || v_parts[v_i + 1];
    body_shown := body_shown || case when v_i = p_hide then repeat('•', least(char_length(v_val), 30)) else v_val end
                  || v_parts[v_i + 1];
  end loop;
end;
$$;

comment on function app.sms_fill(text, text[], integer) is
  'Fills a registered text''s {#var#} (30 characters) and {#url#} (https link) places in order; p_hide is shown as dots.';

-- The values for a link text: the branch trade name for a {#var#} (cut to DLT's 30 characters) and
-- the link for the {#url#}. Returns the values and which one to hide in the stored copy.
create or replace function app.smsopt_link_values(p_body text, p_trade_name text, p_link text,
  out vals text[], out hide integer)
language plpgsql immutable
set search_path = ''
as $$
declare
  v_kind text;
  v_i    integer := 0;
begin
  vals := '{}';
  for v_kind in select m[1] from regexp_matches(p_body, '\{#(var|url)#\}', 'g') m loop
    v_i := v_i + 1;
    if v_kind = 'url' then
      vals := vals || p_link;
      hide := v_i;
    else
      vals := vals || left(regexp_replace(btrim(coalesce(p_trade_name, '')), '\s+', ' ', 'g'), 30);
    end if;
  end loop;
end;
$$;

-- The super admin adds a registered text. Code texts: exactly one {#var#} (the code) and no link.
-- Link texts: exactly one {#url#} and at most one {#var#} (the branch trade name) (DL-1553).
create or replace function app.platform_sms_add_template(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_event text := p ->> 'event_key';
  v_lang  text := coalesce(p ->> 'language', 'en');
  v_dlt   text := app.admin_text(p, 'dlt_template_id');
  v_body  text := btrim(p ->> 'body');
  v_vars  integer;
  v_urls  integer;
  v_id    uuid;
begin
  if v_event is null or v_event not in ('otp_points_redeem', 'otp_booking', 'otp_cancel', 'otp_mobile_change',
                                        'rating_link', 'tracking_link') or v_lang not in ('en', 'ml') then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_dlt is null or v_dlt !~ '^[0-9]{6,30}$' then
    perform app.admin_fail('dlt_id_invalid', 'Give the DLT template id (digits only).');
  end if;
  if v_body is null or char_length(v_body) not between 10 and 640 or v_body !~ '\{#(var|url)#\}' then
    perform app.admin_fail('body_invalid', 'Paste the registered text with {#var#} where each value goes.');
  end if;
  v_vars := cardinality(string_to_array(v_body, '{#var#}')) - 1;
  v_urls := cardinality(string_to_array(v_body, '{#url#}')) - 1;
  -- One-time code texts carry exactly one value: the code.
  if v_event like 'otp_%' and (v_vars <> 1 or v_urls <> 0) then
    perform app.admin_fail('body_one_value', 'A code text has exactly one {#var#}: the code.');
  end if;
  -- Link texts carry the link in one {#url#}, and at most one {#var#}: the branch trade name.
  if v_event in ('rating_link', 'tracking_link') and (v_urls <> 1 or v_vars > 1) then
    perform app.admin_fail('body_link_value', 'A link text has exactly one {#url#} (the link) and at most one {#var#}.');
  end if;
  update public.sms_templates set is_active = false where event_key = v_event and language = v_lang and is_active;
  insert into public.sms_templates (event_key, language, dlt_template_id, body, created_by_user_id)
  values (v_event, v_lang, v_dlt, v_body, auth.uid())
  returning id into v_id;
  return jsonb_build_object('template_id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The cancellation control's third choice (company settings, Owner) and cancelling with a code
-- ---------------------------------------------------------------------------

-- The Owner's company settings accept the third choice (Phase 1 function, otherwise unchanged).
create or replace function app.admin_save_company_settings(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_display text := app.admin_text(p, 'display_name');
  v_sing text := app.admin_text(p, 'customer_label_singular');
  v_plur text := app.admin_text(p, 'customer_label_plural');
  v_desk text := app.admin_text(p, 'front_desk_label');
  v_idle integer := (p ->> 'idle_sign_out_minutes')::integer;
  v_overdue integer := (p ->> 'cash_overdue_after_hours')::integer;
  v_limit numeric := (p ->> 'external_driver_cash_limit_amount')::numeric;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if v_display is null or char_length(v_display) not between 2 and 120 then
    perform app.admin_fail('display_name_invalid', 'Give the company display name.');
  end if;
  if v_sing is null or v_plur is null or char_length(v_sing) > 40 or char_length(v_plur) > 40 then
    perform app.admin_fail('label_invalid', 'Give the customer word, one and many, up to 40 characters.');
  end if;
  if v_desk is null or char_length(v_desk) > 40 then
    perform app.admin_fail('desk_label_invalid', 'Give the front-desk label, up to 40 characters.');
  end if;
  if coalesce(p ->> 'sign_in_method', '') not in ('password', 'password_email_otp', 'email_otp') then
    perform app.admin_fail('value_invalid', 'Choose a sign-in method.', '22023');
  end if;
  if v_idle is null or v_idle not between 5 and 480 then
    perform app.admin_fail('idle_invalid', 'Idle sign-out is 5 to 480 minutes.');
  end if;
  if v_overdue is null or v_overdue not between 1 and 72 then
    perform app.admin_fail('overdue_invalid', 'Cash is overdue after 1 to 72 hours.');
  end if;
  if v_limit is null or v_limit < 0 or v_limit > 9999999 or v_limit <> round(v_limit, 2) then
    perform app.admin_fail('limit_invalid', 'Give a cash limit of 0 or more, with at most two decimals.');
  end if;
  if coalesce(p ->> 'cancellation_control', '') not in ('any_staff_with_reason', 'needs_approval', 'needs_customer_code') then
    perform app.admin_fail('value_invalid', 'Choose a cancellation control.', '22023');
  end if;

  update public.tenants set display_name = v_display where id = v_tenant and display_name is distinct from v_display;
  update public.tenant_settings
  set customer_label_singular = v_sing,
      customer_label_plural = v_plur,
      front_desk_label = v_desk,
      sign_in_method = p ->> 'sign_in_method',
      is_own_password_change_allowed = coalesce((p ->> 'is_own_password_change_allowed')::boolean, false),
      idle_sign_out_minutes = v_idle,
      is_front_desk_hub_tenant_wide = coalesce((p ->> 'is_front_desk_hub_tenant_wide')::boolean, false),
      is_contact_sharing_on = coalesce((p ->> 'is_contact_sharing_on')::boolean, true),
      cash_overdue_after_hours = v_overdue,
      external_driver_cash_limit_amount = v_limit,
      cancellation_control = p ->> 'cancellation_control'
  where tenant_id = v_tenant;
  return jsonb_build_object('ok', true);
end;
$$;

-- The cancel rules (DL-322 version, otherwise unchanged), now with the customer's code (DL-1551).
create or replace function app.jobs_cancel_core(p_job_id uuid, p_reason text, p_reason_text text, p_category_id uuid,
  p_code_ok boolean) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_scope    text := coalesce(app.permission_scope('jobs.cancel'), 'none');
  v_control  text;
  v_category public.job_cancel_categories;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot cancel this job.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  -- A customer's code may complete a cancellation that is already waiting for approval.
  if v_job.cancel_requested_at is not null and not p_code_ok then
    perform app.jobs_fail('cancel_pending', 'A cancellation is already waiting for approval.');
  end if;
  if p_reason = 'category' then
    select * into v_category from public.job_cancel_categories c
    where c.tenant_id = v_caller.tenant_id and c.id = p_category_id and c.is_active;
    if v_category.id is null then
      perform app.jobs_fail('reason_required', 'Choose a reason.');
    end if;
    if v_category.is_text_required and nullif(btrim(p_reason_text), '') is null then
      perform app.jobs_fail('reason_text_required', 'Write the explanation.');
    end if;
  elsif p_reason is null or p_reason not in ('customer_cancelled', 'not_reachable', 'verification_rejected', 'duplicate',
                                             'out_of_service_area', 'other') then
    perform app.jobs_fail('reason_required', 'Choose a reason.');
  elsif p_reason = 'other' and nullif(btrim(p_reason_text), '') is null then
    perform app.jobs_fail('reason_required', 'Write the reason.');
  end if;

  select ts.cancellation_control into v_control from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  -- Needs approval, or needs the customer's code (section 14, DL-1551): without a code it waits for a
  -- manager, exactly like "needs approval". With the customer's code (checked and used by the caller,
  -- app.smsopt_cancel_with_code) it goes ahead at once.
  if v_control in ('needs_approval', 'needs_customer_code') and not p_code_ok and not v_job.is_pending_lead
     and not app.has_permission('jobs.approve_cancellation') then
    update public.jobs set cancel_requested_at = now(), cancel_requested_by = v_caller.staff_id,
                           cancel_reason = p_reason, cancel_reason_text = nullif(btrim(p_reason_text), ''),
                           cancel_category_id = v_category.id
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_requested', v_job.stage_id, v_job.stage_id, p_reason,
                             app.jobs_cancel_history_text(v_job.tenant_id, p_reason, v_category.id, p_reason_text));
    perform app.notify(v_job.tenant_id, w, 'jobs.cancel_requested', jsonb_build_object('job_number', v_job.job_number),
                       'jobs', v_job.id, '/jobs/' || v_job.id)
    from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, 'jobs.approve_cancellation') w
    where w <> v_caller.staff_id;
    return 'requested';
  end if;
  perform app.jobs_do_cancel(v_job, p_reason, p_reason_text, 'cancelled', v_category.id);
  return 'cancelled';
end;
$$;

-- The plain cancel (any caller) is the core without a customer's code.
create or replace function app.jobs_cancel(p_job_id uuid, p_reason text, p_reason_text text, p_category_id uuid) returns text
language sql
set search_path = ''
as $$ select app.jobs_cancel_core(p_job_id, p_reason, p_reason_text, p_category_id, false) $$;

-- Everything a code for a job's cancellation needs: the job (the caller may cancel it), open, not a
-- pending lead, the company asks for the customer's code, and the customer has a mobile.
create or replace function app.smsopt_cancel_job(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_scope text := coalesce(app.permission_scope('jobs.cancel'), 'none');
begin
  perform app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot cancel this job.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.is_pending_lead then
    perform app.jobs_fail('cancel_code_not_needed', 'A pending lead is cancelled without a code.');
  end if;
  if (select ts.cancellation_control from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id)
     is distinct from 'needs_customer_code' then
    perform app.jobs_fail('cancel_code_not_needed', 'This company does not ask for the customer''s code.');
  end if;
  if v_job.customer_id is null
     or not exists (select 1 from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id
                    and c.mobile is not null) then
    perform app.jobs_fail('no_mobile', 'This job has no customer mobile yet.');
  end if;
  return v_job;
end;
$$;

-- Sends the customer a code to cancel this job: { job_id, request_key }.
create or replace function app.smsopt_cancel_send_code(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs := app.smsopt_cancel_job(app.smsopt_uuid(p, 'job_id'));
begin
  return app.sms_otp_start(v_job.tenant_id, 'cancel',
                           (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id),
                           app.smsopt_uuid(p, 'request_key'), v_job.branch_id, v_job.id, v_job.customer_id);
end;
$$;

-- Cancels with the customer's code: { job_id, otp_id, category_id, reason_text } or
-- { job_id, otp_id, reason, reason_text }. The server checked the code first in its own call.
create or replace function app.smsopt_cancel_with_code(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_otp     jsonb;
  v_cat     uuid := app.smsopt_uuid(p, 'category_id', false);
  v_outcome text;
begin
  v_job := app.jobs_load(app.smsopt_uuid(p, 'job_id'));
  -- Lock the job first: two cancels with the same code wait for each other; the second finds the
  -- code used.
  perform 1 from public.jobs j where j.id = v_job.id for update;
  v_job := app.smsopt_cancel_job(v_job.id);
  v_otp := app.sms_otp_consume(v_job.tenant_id, app.smsopt_uuid(p, 'otp_id'), 'cancel', v_job.customer_id, v_job.id);
  v_outcome := app.jobs_cancel_core(v_job.id, case when v_cat is null then p ->> 'reason' else 'category' end,
                                    p ->> 'reason_text', v_cat, true);
  perform app.log_activity(v_job.tenant_id, 'jobs.job.cancel_customer_code', 'jobs', v_job.id, v_job.branch_id, null,
                           jsonb_build_object('otp_id', v_otp ->> 'otp_id'));
  return jsonb_build_object('outcome', v_outcome);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Change of a customer's mobile: a code to the NEW number while the switch is on and SMS can be
--    sent (section 14: "automatic when SMS credits exist", default on).
-- ---------------------------------------------------------------------------

create or replace function app.smsopt_mobile_code_needed(p_tenant_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select s.is_mobile_change_otp from public.sms_settings s where s.tenant_id = p_tenant_id), false)
     and app.sms_can_send(p_tenant_id, 'otp_mobile_change')
$$;

-- The change itself (Phase 1 rules, unchanged): permission, reason, a valid new number that no other
-- customer has (the refusal names that customer, so the screen can offer Merge), logged with masked
-- numbers.
create or replace function app.customers_do_change_mobile(p_customer_id uuid, p_new_mobile text, p_reason text)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, coalesce(p_reason, ''));
  v_old    public.customers;
  v_new    text;
  v_other  uuid;
begin
  select * into v_old from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id for update;
  if v_old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  v_new := app.normalise_phone(p_new_mobile, app.tenant_phone_country_code(v_tenant));
  if v_new is null or v_new !~ '^[0-9]{6,15}$' then
    raise exception 'Enter a valid mobile number.' using errcode = '23514';
  end if;
  if v_new = v_old.mobile then
    raise exception 'This is already the customer''s mobile.' using errcode = '23514';
  end if;
  select c.id into v_other from public.customers c where c.tenant_id = v_tenant and c.mobile = v_new;
  if v_other is not null then
    raise exception 'This mobile belongs to another customer.'
      using errcode = '23505', hint = app.resolve_merged_customer(v_tenant, v_other)::text;
  end if;

  update public.customers set mobile = v_new where tenant_id = v_tenant and id = p_customer_id;

  perform app.log_activity(v_tenant, 'customers.customer.mobile_changed', 'customers', p_customer_id, null,
    jsonb_build_object('mobile', app.mask_phone(v_old.mobile)),
    jsonb_build_object('mobile', app.mask_phone(v_new), 'reason', btrim(p_reason)));
end;
$$;

-- The signed-in person's own call (the customers screen): refused while a code is needed, so the
-- code can never be skipped by calling this directly (DL-1552).
create or replace function public.change_customer_mobile(p_customer_id uuid, p_new_mobile text, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, coalesce(p_reason, ''));
begin
  if app.smsopt_mobile_code_needed(v_tenant) then
    raise exception 'A code sent to the new number is needed.' using errcode = 'P0001', hint = 'mobile_code_required';
  end if;
  perform app.customers_do_change_mobile(p_customer_id, p_new_mobile, p_reason);
end;
$$;

comment on function public.change_customer_mobile(uuid, text, text) is
  'Changes a customer''s mobile ("Change customer mobile" permission, reason, logged with masked numbers). '
  'Refused (mobile_code_required) while the company needs a code to the new number: use sms_options_action.';

-- The new number, checked before a code is sent to it (same checks as the change, so no code is
-- wasted on a number that would be refused).
create or replace function app.smsopt_new_mobile(p_customer_id uuid, p_new_mobile text) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, null);
  v_old    public.customers;
  v_new    text;
  v_other  uuid;
begin
  select * into v_old from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id;
  if v_old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  v_new := app.normalise_phone(p_new_mobile, app.tenant_phone_country_code(v_tenant));
  if v_new is null or v_new !~ '^[0-9]{6,15}$' then
    raise exception 'Enter a valid mobile number.' using errcode = '23514';
  end if;
  if v_new = v_old.mobile then
    raise exception 'This is already the customer''s mobile.' using errcode = '23514';
  end if;
  select c.id into v_other from public.customers c where c.tenant_id = v_tenant and c.mobile = v_new;
  if v_other is not null then
    raise exception 'This mobile belongs to another customer.'
      using errcode = '23505', hint = app.resolve_merged_customer(v_tenant, v_other)::text;
  end if;
  return v_new;
end;
$$;

-- Sends a code to the new number: { customer_id, new_mobile, request_key }.
create or replace function app.smsopt_mobile_send_code(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_customer uuid := app.smsopt_uuid(p, 'customer_id');
  v_new      text := app.smsopt_new_mobile(v_customer, p ->> 'new_mobile');
  v_tenant   uuid := app.current_tenant_id();
begin
  if not app.smsopt_mobile_code_needed(v_tenant) then
    perform app.jobs_fail('mobile_code_not_needed', 'No code is needed to change this mobile.');
  end if;
  return app.sms_otp_start(v_tenant, 'mobile_change', v_new, app.smsopt_uuid(p, 'request_key'), null, null, v_customer);
end;
$$;

-- Can this number get an SMS at all (a mobile of the company's served country)? Today every valid
-- customer mobile of a served (Indian) company can, so this is a safeguard for a future country whose
-- phone rule is wider than its SMS rule (DL-1560).
create or replace function app.smsopt_can_text(p_tenant_id uuid, p_mobile text) returns boolean
language plpgsql stable
set search_path = ''
as $$
declare
  v_hint text;
begin
  perform app.sms_to_mobile(p_tenant_id, p_mobile);
  return true;
exception when check_violation then
  get stacked diagnostics v_hint = pg_exception_hint;
  if v_hint in ('sms_mobile_invalid', 'sms_country_unsupported') then
    return false;
  end if;
  raise;
end;
$$;

-- Changes the mobile: { customer_id, new_mobile, reason, otp_id? , no_sms? }. With a code (checked by
-- the server first) the code must be for this customer AND this new number. Without a code the change
-- goes ahead as before only when no code can reach the new number, and that is logged (DL-1560):
-- no_sms (the server knows the SMS gateway itself is not set up, DL-1561) or a new number that cannot
-- get an SMS (a foreign number). Otherwise it is refused while a code is needed.
create or replace function app.smsopt_change_mobile(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_customer uuid := app.smsopt_uuid(p, 'customer_id');
  v_tenant   uuid := app.require_customer_action('customers.change_mobile', v_customer, coalesce(p ->> 'reason', ''));
  v_otp_id   uuid := app.smsopt_uuid(p, 'otp_id', false);
  v_otp      jsonb;
  v_used     boolean := false;
  v_why      text;
begin
  -- One change of this customer at a time: the second waits, then finds the code used.
  perform 1 from public.customers c where c.tenant_id = v_tenant and c.id = v_customer for update;
  if v_otp_id is not null then
    v_otp := app.sms_otp_consume(v_tenant, v_otp_id, 'mobile_change', v_customer, null);
    if v_otp ->> 'mobile' is distinct from app.sms_to_mobile(v_tenant, p ->> 'new_mobile') then
      perform app.jobs_fail('otp_not_found', 'This code was sent to another number.');
    end if;
    v_used := true;
  elsif app.smsopt_mobile_code_needed(v_tenant) then
    if coalesce((p ->> 'no_sms')::boolean, false) then
      v_why := 'sms_not_set_up';
    elsif not app.smsopt_can_text(v_tenant, p ->> 'new_mobile') then
      v_why := 'number_cannot_get_sms';
    else
      perform app.jobs_fail('mobile_code_required', 'A code sent to the new number is needed.');
    end if;
  end if;
  perform app.customers_do_change_mobile(v_customer, p ->> 'new_mobile', p ->> 'reason');
  if v_why is not null then
    perform app.log_activity(v_tenant, 'customers.customer.mobile_changed_without_code', 'customers', v_customer,
      null, null, jsonb_build_object('why', v_why));
  end if;
  return jsonb_build_object('changed', true, 'with_code', v_used);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Rating link and tracking link by SMS (two switches, default off)
-- ---------------------------------------------------------------------------

-- The site address links start with: given by the server from its configured address only (never
-- from a visitor's request), https, no path (DL-1553).
create or replace function app.smsopt_link_base(p jsonb) returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  v text := lower(btrim(coalesce(p ->> 'link_base', '')));
begin
  if v !~ '^https://[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+(:[0-9]{2,5})?$' then
    perform app.jobs_fail('sms_link_unavailable', 'Links cannot be sent by SMS yet.');
  end if;
  return v;
end;
$$;

-- A link SMS asked again with the same request key (a double click, a retry) answers as a repeat
-- before any new link is made, so the link already texted keeps working (DL-1554). Serialised per key.
create or replace function app.smsopt_link_repeat(p_tenant_id uuid, p_request_key uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('sms_link:' || p_tenant_id::text || ':' || p_request_key::text, 0));
  select l.id into v_id from public.sms_log l where l.tenant_id = p_tenant_id and l.request_key = p_request_key;
  return case when v_id is null then null else jsonb_build_object('sms_log_id', v_id, 'repeat', true) end;
end;
$$;

-- The registered link text of an event, or a refusal (sms_no_template) when there is none with a link.
create or replace function app.smsopt_link_template(p_event text) returns public.sms_templates
language plpgsql stable
set search_path = ''
as $$
declare
  v_tpl public.sms_templates := app.sms_template_for(p_event);
begin
  if v_tpl.id is null or position('{#url#}' in v_tpl.body) = 0 then
    perform app.admin_fail('sms_no_template', 'This SMS is not set up yet.');
  end if;
  return v_tpl;
end;
$$;

-- One link SMS for one job per kind every 2 minutes, so a busy screen cannot spend credits twice.
create or replace function app.smsopt_link_not_just_sent(p_job public.jobs, p_event text) returns void
language plpgsql
set search_path = ''
as $$
begin
  if exists (select 1 from public.sms_log l
             where l.tenant_id = p_job.tenant_id and l.job_id = p_job.id and l.event_key = p_event
               and l.status <> 'failed' and l.created_at > now() - interval '2 minutes') then
    perform app.jobs_fail('sms_just_sent', 'This link was just sent by SMS. Wait 2 minutes before sending it again.');
  end if;
end;
$$;

-- Rating link by SMS: { job_id, request_key, link_base }. Same people and rules as "Send rating link"
-- (messaging, section 11.2); the new link replaces any earlier unused one.
create or replace function app.smsopt_rating_sms(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_key    uuid := app.smsopt_uuid(p, 'request_key');
  v_base   text := app.smsopt_link_base(p);
  v_rep    jsonb;
  v_job    public.jobs;
  v_tpl    public.sms_templates;
  v_token  text;
  v_vals   record;
  v_sms    jsonb;
begin
  if not coalesce((select s.is_rating_link_by_sms from public.sms_settings s where s.tenant_id = v_tenant), false) then
    perform app.jobs_fail('sms_option_off', 'Sending this link by SMS is switched off for this company.');
  end if;
  v_rep := app.smsopt_link_repeat(v_tenant, v_key);
  if v_rep is not null then
    return v_rep;
  end if;
  v_job := app.msg_load_job(app.smsopt_uuid(p, 'job_id'));
  perform 1 from public.jobs j where j.id = v_job.id for update;
  perform app.smsopt_link_not_just_sent(v_job, 'rating_link');
  v_tpl := app.smsopt_link_template('rating_link');
  v_token := app.msg_issue_rating_link(v_job);
  select * into v_vals from app.smsopt_link_values(v_tpl.body,
    (select b.trade_name from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id),
    v_base || '/r/' || v_token);
  v_sms := app.sms_queue(v_job.tenant_id, 'rating_link', app.msg_whatsapp_number(v_job), v_vals.vals, v_key,
                         v_vals.hide, v_job.branch_id, v_job.id, v_job.customer_id);
  insert into public.message_log (tenant_id, job_id, branch_id, kind, template_id, when_used, template_name, created_by, channel)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, 'rating_link', null, 'completed_rating', null, app.current_staff_id(), 'sms');
  return v_sms;
end;
$$;

-- Tracking link by SMS: { job_id, request_key, link_base }. Same people and rules as "Send tracking
-- link" (field module); the new link replaces the earlier one.
create or replace function app.smsopt_tracking_sms(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_key    uuid := app.smsopt_uuid(p, 'request_key');
  v_base   text := app.smsopt_link_base(p);
  v_rep    jsonb;
  v_job    public.jobs;
  v_tpl    public.sms_templates;
  v_link   jsonb;
  v_vals   record;
  v_sms    jsonb;
begin
  if not coalesce((select s.is_tracking_link_by_sms from public.sms_settings s where s.tenant_id = v_tenant), false) then
    perform app.jobs_fail('sms_option_off', 'Sending this link by SMS is switched off for this company.');
  end if;
  v_rep := app.smsopt_link_repeat(v_tenant, v_key);
  if v_rep is not null then
    return v_rep;
  end if;
  perform app.jobs_caller();
  v_job := app.jobs_load(app.smsopt_uuid(p, 'job_id'));
  perform 1 from public.jobs j where j.id = v_job.id for update;
  if not exists (select 1 from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id
                 and c.mobile is not null) then
    perform app.jobs_fail('no_mobile', 'This job has no customer mobile yet.');
  end if;
  perform app.smsopt_link_not_just_sent(v_job, 'tracking_link');
  v_tpl := app.smsopt_link_template('tracking_link');
  -- Who may send it, dispatched or started, no external driver: the field module's own checks.
  v_link := app.field_issue_tracking_link(v_job.id);
  select * into v_vals from app.smsopt_link_values(v_tpl.body,
    (select b.trade_name from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id),
    v_base || '/t/' || (v_link ->> 'token'));
  v_sms := app.sms_queue(v_job.tenant_id, 'tracking_link', v_link ->> 'whatsapp_number', v_vals.vals, v_key,
                         v_vals.hide, v_job.branch_id, v_job.id, v_job.customer_id);
  insert into public.message_log (tenant_id, job_id, branch_id, kind, template_id, when_used, template_name, created_by, channel)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, 'tracking_link', null, null, null, app.current_staff_id(), 'sms');
  return v_sms;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. The Owner's switches, and what staff screens may know
-- ---------------------------------------------------------------------------

-- { is_rating_link_by_sms, is_tracking_link_by_sms, is_mobile_change_otp }: Owner only. The row's
-- activity log entry is written by its table trigger.
create or replace function app.smsopt_save_settings(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes SMS settings.', '42501');
  end if;
  if jsonb_typeof(p -> 'is_rating_link_by_sms') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_tracking_link_by_sms') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_mobile_change_otp') is distinct from 'boolean' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.sms_settings s
  set is_rating_link_by_sms = (p ->> 'is_rating_link_by_sms')::boolean,
      is_tracking_link_by_sms = (p ->> 'is_tracking_link_by_sms')::boolean,
      is_mobile_change_otp = (p ->> 'is_mobile_change_otp')::boolean
  where s.tenant_id = v_tenant;
  return jsonb_build_object('saved', true);
end;
$$;

-- For any signed-in staff member of the company: the switches and the cancellation control, no
-- numbers. Screens combine it with smsAvailable (server) before offering an SMS button.
create or replace function public.sms_options() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_tenant_id() is null then null else
    jsonb_build_object(
      'rating_link_by_sms', coalesce(s.is_rating_link_by_sms, false),
      'tracking_link_by_sms', coalesce(s.is_tracking_link_by_sms, false),
      'mobile_change_code', coalesce(s.is_mobile_change_otp, false),
      'mobile_code_needed', app.smsopt_mobile_code_needed(app.current_tenant_id()),
      'cancel_by_code', coalesce((select ts.cancellation_control = 'needs_customer_code' from public.tenant_settings ts
                                  where ts.tenant_id = app.current_tenant_id()), false))
  end
  from (select 1) one
  left join public.sms_settings s on s.tenant_id = app.current_tenant_id()
$$;

comment on function public.sms_options() is
  'For the signed-in staff member''s company: the SMS option switches and whether cancelling asks for a customer code.';

-- ---------------------------------------------------------------------------
-- 7. The door (server key only)
-- ---------------------------------------------------------------------------

create or replace function app.smsopt_uuid(p jsonb, p_key text, p_required boolean default true) returns uuid
language plpgsql immutable
set search_path = ''
as $$
declare
  v text := nullif(btrim(coalesce(p ->> p_key, '')), '');
begin
  if v is null then
    if p_required then
      perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
    end if;
    return null;
  end if;
  if v !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  return v::uuid;
end;
$$;

create or replace function public.sms_options_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if jsonb_typeof(v) <> 'object' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'cancel_send_code' then v_out := app.smsopt_cancel_send_code(v);
    when 'cancel_with_code' then v_out := app.smsopt_cancel_with_code(v);
    when 'mobile_send_code' then v_out := app.smsopt_mobile_send_code(v);
    when 'change_mobile' then v_out := app.smsopt_change_mobile(v);
    when 'rating_sms' then v_out := app.smsopt_rating_sms(v);
    when 'tracking_sms' then v_out := app.smsopt_tracking_sms(v);
    when 'save_settings' then v_out := app.smsopt_save_settings(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.sms_options_action(uuid, inet, text, jsonb) is
  'Server only: SMS options (Phase 3 section 14) as the person of a live session, with the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 8. Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.sms_fill(text, text[], integer), app.smsopt_link_values(text, text, text), app.platform_sms_add_template(jsonb),
  app.jobs_cancel_core(uuid, text, text, uuid, boolean), app.smsopt_cancel_job(uuid), app.smsopt_cancel_send_code(jsonb),
  app.smsopt_cancel_with_code(jsonb), app.smsopt_mobile_code_needed(uuid),
  app.customers_do_change_mobile(uuid, text, text), app.smsopt_new_mobile(uuid, text), app.smsopt_mobile_send_code(jsonb),
  app.smsopt_change_mobile(jsonb), app.smsopt_can_text(uuid, text), app.smsopt_link_base(jsonb), app.smsopt_link_repeat(uuid, uuid),
  app.smsopt_link_template(text), app.smsopt_link_not_just_sent(public.jobs, text), app.smsopt_rating_sms(jsonb),
  app.smsopt_tracking_sms(jsonb), app.smsopt_save_settings(jsonb), app.smsopt_uuid(jsonb, text, boolean)
from public, anon, authenticated;

grant execute on all functions in schema app to service_role;

revoke execute on function public.sms_options_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.sms_options_action(uuid, inet, text, jsonb) to service_role;
revoke execute on function public.sms_options() from public, anon;
grant execute on function public.sms_options() to authenticated, service_role;
