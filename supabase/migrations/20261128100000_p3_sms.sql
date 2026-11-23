-- Phase 3 step 2: SMS provider connection, templates, credit ledger, super admin top-up (Phase 3
-- section 3). Tier C (credits are billing). Cards TC-P3M1-03 to TC-P3M1-06; decisions DL-920 to DL-939.
--
-- The tables and their rules were made by step 1 (migrations 20261128000000 to 0300). This step adds:
--   1. Building blocks the later steps use to send an SMS (all server-only, run inside their own doors):
--        app.sms_segments(text)            segments of a text (1 credit each, assumption 03-1)
--        app.sms_can_send(tenant, event)   is there an active text for the event and at least 1 credit?
--        app.sms_queue(...)                write the message, take its credits; refused at zero
--        app.sms_otp_start(...)            make a 6-digit code (hash kept only) and queue its SMS
--        app.sms_otp_consume(...)          use a code the server already verified, once, for the
--                                          same customer or job (the step's door calls this)
--   1b. public.sms_otp_verify(...)        server only, in its OWN call before the step's door: checks
--                                          a typed code and counts the try for good (5 tries)
--   2. public.sms_record_result(...)      server only: the gateway's answer; a refused message gets
--                                          its credits back
--   3. public.platform_sms_action(...)    the super admin's door: top up, correct, add a text,
--                                          switch a text on or off
--   4. public.sms_status()                any signed-in staff member: can SMS be sent now? (no numbers)
--   5. The low-credit bell also goes out as a push.
--   6. A sweep that returns the credits of a message whose gateway answer never arrived.
--
-- Nothing here sends an SMS on its own: Phase 3 steps 3, 9 and 14 call these from their actions.

-- ---------------------------------------------------------------------------
-- 1. Building blocks
-- ---------------------------------------------------------------------------

-- Segments of an SMS. Plain English (the GSM alphabet): 160 characters in one SMS, 153 per part when
-- longer. Anything else, such as Malayalam: 70, then 67 per part.
create or replace function app.sms_segments(p_text text) returns smallint
language sql immutable
set search_path = ''
as $$
  select case
    when p_text ~ '^[A-Za-z0-9 @£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ!"#¤%&''()*+,./:;<=>?¡ÄÖÑÜ§¿äöñüà-]*$' then
      case when char_length(p_text) <= 160 then 1 else ceil(char_length(p_text) / 153.0) end
    else
      case when char_length(p_text) <= 70 then 1 else ceil(char_length(p_text) / 67.0) end
  end::smallint
$$;

comment on function app.sms_segments(text) is
  'Number of SMS parts a text takes (GSM: 160, then 153 per part; other alphabets: 70, then 67). One credit each.';

-- The registered text with its {#var#} places filled in order. p_hide (1-based) is the value shown as
-- dots in the stored copy (a one-time code). Returns both texts.
create or replace function app.sms_fill(p_body text, p_values text[], p_hide integer default null,
  out body_real text, out body_shown text)
language plpgsql immutable
set search_path = ''
as $$
declare
  v_parts text[] := string_to_array(p_body, '{#var#}');
  v_i     integer;
begin
  if cardinality(v_parts) - 1 <> coalesce(cardinality(p_values), 0) then
    raise exception 'The SMS text needs % values.', cardinality(v_parts) - 1 using errcode = '22023', hint = 'sms_values_invalid';
  end if;
  body_real := v_parts[1];
  body_shown := v_parts[1];
  for v_i in 1 .. coalesce(cardinality(p_values), 0) loop
    -- DLT allows at most 30 characters per value; no line breaks.
    if p_values[v_i] is null or char_length(p_values[v_i]) > 30 or p_values[v_i] ~ '[\r\n]' then
      raise exception 'An SMS value is not valid.' using errcode = '22023', hint = 'sms_values_invalid';
    end if;
    body_real := body_real || p_values[v_i] || v_parts[v_i + 1];
    body_shown := body_shown || case when v_i = p_hide then repeat('•', char_length(p_values[v_i])) else p_values[v_i] end
                  || v_parts[v_i + 1];
  end loop;
end;
$$;

-- The active English text of an event (Malayalam needs its own registered text, section 3.1).
create or replace function app.sms_template_for(p_event_key text) returns public.sms_templates
language sql stable security definer
set search_path = ''
as $$
  select * from public.sms_templates t where t.event_key = p_event_key and t.language = 'en' and t.is_active
$$;

-- The gateway (MSG91 with Light Blue's DLT sender) serves Indian numbers only. A company's numbers
-- take its own country code (tenant_settings.phone_country_code, never hard-coded): a company in a
-- country the gateway does not serve cannot send SMS at all (review S2 of PR 57).
create or replace function app.sms_country_code(p_tenant_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select regexp_replace(coalesce((select ts.phone_country_code from public.tenant_settings ts where ts.tenant_id = p_tenant_id), ''),
                        '[^0-9]', '', 'g')
$$;

create or replace function app.sms_country_served(p_tenant_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.sms_country_code(p_tenant_id) = '91'
$$;

-- The full number the gateway needs, or a refusal: sms_country_unsupported when the company's country is
-- not served, sms_mobile_invalid for a number that is not a mobile of that country (10 digits starting
-- 6 to 9, typed with or without the country code or a leading 0).
create or replace function app.sms_to_mobile(p_tenant_id uuid, p_mobile text) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_cc     text := app.sms_country_code(p_tenant_id);
  v_mobile text := regexp_replace(coalesce(p_mobile, ''), '[^0-9]', '', 'g');
begin
  if not app.sms_country_served(p_tenant_id) then
    perform app.admin_fail('sms_country_unsupported', 'SMS cannot be sent to numbers in this country.');
  end if;
  if v_mobile ~ ('^' || v_cc || '[6-9][0-9]{9}$') then
    v_mobile := substr(v_mobile, char_length(v_cc) + 1);
  elsif v_mobile ~ '^0[6-9][0-9]{9}$' then
    v_mobile := substr(v_mobile, 2);
  end if;
  if v_mobile !~ '^[6-9][0-9]{9}$' then
    perform app.admin_fail('sms_mobile_invalid', 'This mobile number cannot get an SMS.');
  end if;
  return v_cc || v_mobile;
end;
$$;

-- Can the company send this kind of SMS now? Its country is served, an active registered text and at
-- least one credit. (An exact check of the credits a message needs is made when it is queued. Whether
-- the gateway itself is set up is known only to the server: see smsAvailable in src/modules/sms.)
create or replace function app.sms_can_send(p_tenant_id uuid, p_event_key text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.sms_country_served(p_tenant_id)
     and exists (select 1 from public.sms_templates t where t.event_key = p_event_key and t.language = 'en' and t.is_active)
     and coalesce((select s.balance_credits from public.sms_settings s where s.tenant_id = p_tenant_id), 0) > 0
$$;

comment on function app.sms_can_send(uuid, text) is
  'True when the company''s country is served, it has credits and the event has an active registered text. Server-side only.';

-- Writes one SMS as queued and takes its credits, in the caller's transaction. Returns the real text
-- for the gateway (never stored) and the DLT id. Refuses with hint sms_no_credits when the credits
-- are not enough (balance never below zero), sms_no_template when no text is registered, and
-- sms_mobile_invalid for a bad number. A repeated request key returns the same message, nothing new.
create or replace function app.sms_queue(
  p_tenant_id uuid, p_event_key text, p_mobile text, p_values text[], p_request_key uuid,
  p_hide integer default null, p_branch_id uuid default null, p_job_id uuid default null, p_customer_id uuid default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tpl     public.sms_templates;
  v_mobile  text;
  v_fill    record;
  v_seg     smallint;
  v_log     public.sms_log%rowtype;
begin
  if p_request_key is null then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_log from public.sms_log l where l.tenant_id = p_tenant_id and l.request_key = p_request_key;
  if found then
    return jsonb_build_object('sms_log_id', v_log.id, 'repeat', true);
  end if;
  v_mobile := app.sms_to_mobile(p_tenant_id, p_mobile);
  v_tpl := app.sms_template_for(p_event_key);
  if v_tpl.id is null then
    perform app.admin_fail('sms_no_template', 'This SMS is not set up yet.');
  end if;
  select * into v_fill from app.sms_fill(v_tpl.body, p_values, p_hide);
  v_seg := app.sms_segments(v_fill.body_real);

  begin
    insert into public.sms_log (tenant_id, branch_id, template_id, event_key, to_mobile, body_shown, segments, credits,
                                job_id, customer_id, request_key, created_by)
    values (p_tenant_id, p_branch_id, v_tpl.id, p_event_key, v_mobile, v_fill.body_shown, v_seg, v_seg,
            p_job_id, p_customer_id, p_request_key,
            case when app.current_tenant_id() = p_tenant_id then app.current_staff_id() end)
    returning * into v_log;
  exception when unique_violation then
    -- The same request at the same moment (a double click): the first one queued it.
    select * into v_log from public.sms_log l where l.tenant_id = p_tenant_id and l.request_key = p_request_key;
    return jsonb_build_object('sms_log_id', v_log.id, 'repeat', true);
  end;
  -- The credit entry refuses (and undoes the message too) when the balance would go below zero.
  insert into public.sms_credit_entries (tenant_id, entry_kind, credits, sms_log_id, request_key)
  values (p_tenant_id, 'used', v_seg, v_log.id, gen_random_uuid());

  return jsonb_build_object('sms_log_id', v_log.id, 'repeat', false, 'to', v_mobile, 'text', v_fill.body_real,
                            'dlt_template_id', v_tpl.dlt_template_id, 'segments', v_seg);
end;
$$;

comment on function app.sms_queue(uuid, text, text, text[], uuid, integer, uuid, uuid, uuid) is
  'Queues one SMS and takes its credits (refused below zero). Returns the text for the gateway. Server-side only.';

-- One-time codes (DL-923): 6 digits, valid 10 minutes, 5 tries, one use. At most 3 codes per number
-- and purpose in 15 minutes, and one every 30 seconds. Only a one-way hash of the code is stored.
-- Returns the code's id plus the SMS to send (as app.sms_queue).
create or replace function app.sms_otp_start(
  p_tenant_id uuid, p_purpose text, p_mobile text, p_request_key uuid,
  p_branch_id uuid default null, p_job_id uuid default null, p_customer_id uuid default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_mobile text;
  v_code   text;
  v_otp    public.sms_otps%rowtype;
  v_sms    jsonb;
  v_recent integer;
begin
  if p_request_key is null or p_purpose not in ('points_redeem', 'booking', 'cancel', 'mobile_change') then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_otp from public.sms_otps o where o.tenant_id = p_tenant_id and o.request_key = p_request_key;
  if found then
    return jsonb_build_object('otp_id', v_otp.id, 'repeat', true);
  end if;
  v_mobile := app.sms_to_mobile(p_tenant_id, p_mobile);
  -- Serialise codes for one number, so two quick requests cannot both pass the limits.
  perform pg_advisory_xact_lock(hashtextextended('sms_otp:' || p_tenant_id::text || ':' || v_mobile, 0));
  -- The same request that waited on the lock behind itself (a double click) answers as a repeat.
  select * into v_otp from public.sms_otps o where o.tenant_id = p_tenant_id and o.request_key = p_request_key;
  if found then
    return jsonb_build_object('otp_id', v_otp.id, 'repeat', true);
  end if;
  select count(*) into v_recent from public.sms_otps o
  where o.tenant_id = p_tenant_id and o.mobile = v_mobile and o.purpose = p_purpose
    and o.created_at > now() - interval '15 minutes';
  if v_recent >= 3 then
    perform app.admin_fail('otp_too_many', 'Too many codes were sent to this number. Try again in 15 minutes.');
  end if;
  if exists (select 1 from public.sms_otps o
             where o.tenant_id = p_tenant_id and o.mobile = v_mobile and o.purpose = p_purpose
               and o.created_at > now() - interval '30 seconds') then
    perform app.admin_fail('otp_wait', 'A code was just sent. Wait 30 seconds before asking again.');
  end if;

  v_code := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  insert into public.sms_otps (tenant_id, purpose, mobile, code_hash, expires_at, job_id, customer_id, request_key, created_by)
  values (p_tenant_id, p_purpose, v_mobile, extensions.crypt(v_code, extensions.gen_salt('bf', 6)),
          now() + interval '10 minutes', p_job_id, p_customer_id, p_request_key,
          case when app.current_tenant_id() = p_tenant_id then app.current_staff_id() end)
  returning * into v_otp;

  v_sms := app.sms_queue(p_tenant_id, 'otp_' || p_purpose, v_mobile, array[v_code], gen_random_uuid(), 1,
                         p_branch_id, p_job_id, p_customer_id);
  update public.sms_otps set sms_log_id = (v_sms ->> 'sms_log_id')::uuid where id = v_otp.id;
  return v_sms || jsonb_build_object('otp_id', v_otp.id);
end;
$$;

comment on function app.sms_otp_start(uuid, text, text, uuid, uuid, uuid, uuid) is
  'Makes a 6-digit one-time code (hash stored) and queues its SMS. 10 minutes, 5 tries, 3 per 15 minutes. Server-side only.';

-- Using a code is two calls, so a wrong try can never be undone (review B1 of PR 57):
--   1. public.sms_otp_verify: the SERVER calls it on its own, before the step's door, so it is its own
--      transaction. It counts the try and commits it, whatever the step's door does next. The right
--      code marks the code verified.
--   2. app.sms_otp_consume: the step's door calls it. It accepts only a verified code that was not used
--      yet, for the same customer or job, and marks it used. It may refuse with an error freely.
-- A door that tried to verify and use in one transaction is refused (otp_verify_separately), so a step
-- cannot fold the two together and lose the try count by raising.

-- Checks a typed code. Answers: ok, wrong, expired, too_many_tries, used, not_found. A code made for a
-- customer or a job matches only that customer or job (review S3). Never raises for a wrong code.
create or replace function public.sms_otp_verify(
  p_tenant_id uuid, p_otp_id uuid, p_purpose text, p_code text,
  p_customer_id uuid default null, p_job_id uuid default null)
returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_otp public.sms_otps%rowtype;
  v_right boolean;
begin
  perform set_config('app.otp_verified_in_tx', 'on', true);
  select * into v_otp from public.sms_otps o
  where o.id = p_otp_id and o.tenant_id = p_tenant_id and o.purpose = p_purpose
  for update;
  if not found
     or (v_otp.customer_id is not null and v_otp.customer_id is distinct from p_customer_id)
     or (v_otp.job_id is not null and v_otp.job_id is distinct from p_job_id) then
    return 'not_found';
  end if;
  if v_otp.consumed_at is not null then
    return 'used';
  end if;
  if v_otp.tries >= 5 then
    return 'too_many_tries';
  end if;
  if v_otp.expires_at <= now() then
    return 'expired';
  end if;
  v_right := p_code is not null and p_code ~ '^[0-9]{6}$' and extensions.crypt(p_code, v_otp.code_hash) = v_otp.code_hash;
  if not v_right then
    update public.sms_otps set tries = tries + 1, updated_at = now() where id = v_otp.id;
    return case when v_otp.tries + 1 >= 5 then 'too_many_tries' else 'wrong' end;
  end if;
  if v_otp.verified_at is null then
    update public.sms_otps set verified_at = now(), updated_at = now() where id = v_otp.id;
  end if;
  return 'ok';
end;
$$;

comment on function public.sms_otp_verify(uuid, uuid, text, text, uuid, uuid) is
  'Server only, in its own call before the step''s door: checks a typed one-time code and counts the try for good. '
  'ok, wrong, expired, too_many_tries, used, not_found.';

-- Uses a verified code once, inside the step's door. Refuses (errors, hint): otp_not_found (no such
-- code, another purpose, another customer or job), otp_used, otp_not_verified, otp_expired (verified
-- more than 10 minutes ago), otp_verify_separately (verified in this same transaction).
create or replace function app.sms_otp_consume(
  p_tenant_id uuid, p_otp_id uuid, p_purpose text, p_customer_id uuid default null, p_job_id uuid default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_otp public.sms_otps%rowtype;
begin
  if current_setting('app.otp_verified_in_tx', true) = 'on' then
    perform app.admin_fail('otp_verify_separately', 'The code must be checked before this step.');
  end if;
  select * into v_otp from public.sms_otps o
  where o.id = p_otp_id and o.tenant_id = p_tenant_id and o.purpose = p_purpose
  for update;
  if not found
     or (v_otp.customer_id is not null and v_otp.customer_id is distinct from p_customer_id)
     or (v_otp.job_id is not null and v_otp.job_id is distinct from p_job_id) then
    perform app.admin_fail('otp_not_found', 'This code is not for this.');
  end if;
  if v_otp.consumed_at is not null then
    perform app.admin_fail('otp_used', 'This code was already used.');
  end if;
  if v_otp.verified_at is null then
    perform app.admin_fail('otp_not_verified', 'Check the code first.');
  end if;
  if v_otp.verified_at < now() - interval '10 minutes' then
    perform app.admin_fail('otp_expired', 'This code has expired. Send a new one.');
  end if;
  update public.sms_otps set consumed_at = now(), updated_at = now() where id = v_otp.id;
  return jsonb_build_object('otp_id', v_otp.id, 'mobile', v_otp.mobile,
                            'customer_id', v_otp.customer_id, 'job_id', v_otp.job_id);
end;
$$;

comment on function app.sms_otp_consume(uuid, uuid, text, uuid, uuid) is
  'Uses a one-time code already verified by public.sms_otp_verify, once, for the same customer or job. Server-side only.';

-- ---------------------------------------------------------------------------
-- 2. The gateway's answer (server only). A refused or unsent message gets its credits back.
-- ---------------------------------------------------------------------------

create or replace function public.sms_record_result(
  p_sms_log_id uuid, p_sent boolean, p_provider text, p_provider_message_id text, p_failure_code text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_log public.sms_log%rowtype;
begin
  select * into v_log from public.sms_log where id = p_sms_log_id for update;
  if not found then
    raise exception 'No such SMS.' using errcode = '22023', hint = 'value_invalid';
  end if;
  if v_log.status <> 'queued' then
    -- The answer was already recorded (a retried call): nothing changes.
    return jsonb_build_object('status', v_log.status, 'repeat', true);
  end if;
  if p_sent then
    update public.sms_log
    set status = 'sent', sent_at = now(), provider = left(p_provider, 40), provider_message_id = left(p_provider_message_id, 200)
    where id = v_log.id;
  else
    update public.sms_log
    set status = 'failed', provider = left(p_provider, 40),
        failure_code = case when coalesce(p_failure_code, '') ~ '^[a-z_]{1,60}$' then p_failure_code else 'failed' end
    where id = v_log.id;
    insert into public.sms_credit_entries (tenant_id, entry_kind, credits, sms_log_id, request_key)
    values (v_log.tenant_id, 'returned', v_log.credits, v_log.id, gen_random_uuid());
  end if;
  return jsonb_build_object('status', case when p_sent then 'sent' else 'failed' end, 'repeat', false);
end;
$$;

comment on function public.sms_record_result(uuid, boolean, text, text, text) is
  'Server only: records the SMS gateway''s answer once; a message not sent gets its credits back.';

-- ---------------------------------------------------------------------------
-- 3. The super admin's door (section 3.2: "Super admin only"; Phase 4 adds prices).
-- ---------------------------------------------------------------------------

create or replace function app.platform_sms_tenant(p jsonb) returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_id uuid := nullif(p ->> 'tenant_id', '')::uuid;
begin
  if v_id is null or not exists (select 1 from public.tenants t where t.id = v_id) then
    perform app.admin_fail('tenant_not_found', 'This company does not exist.', '22023');
  end if;
  return v_id;
end;
$$;

create or replace function app.platform_sms_credits(p jsonb) returns integer
language plpgsql immutable
set search_path = ''
as $$
begin
  if jsonb_typeof(p -> 'credits') <> 'number' or (p ->> 'credits') !~ '^[0-9]{1,8}$'
     or (p ->> 'credits')::integer not between 1 and 1000000 then
    perform app.admin_fail('credits_invalid', 'Give a whole number of credits from 1 to 1,000,000.', '22023');
  end if;
  return (p ->> 'credits')::integer;
end;
$$;

create or replace function app.platform_sms_note(p jsonb) returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  v text := app.admin_text(p, 'note');
begin
  if v is null or char_length(v) > 300 then
    perform app.admin_fail('note_required', 'Write a note of up to 300 letters.', '22023');
  end if;
  return v;
end;
$$;

-- top_up: tenant_id, credits, note, request_key. A repeated request key adds nothing again.
create or replace function app.platform_sms_top_up(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.platform_sms_tenant(p);
  v_credits integer := app.platform_sms_credits(p);
  v_note    text := app.platform_sms_note(p);
  v_key     uuid := nullif(p ->> 'request_key', '')::uuid;
  v_entry   public.sms_credit_entries%rowtype;
begin
  if v_key is null then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
  if not found then
    begin
      insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id, request_key)
      values (v_tenant, 'top_up', v_credits, v_note, auth.uid(), v_key)
      returning * into v_entry;
    exception when unique_violation then
      -- The same form saved twice at the same moment: the first save added the credits.
      select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
    end;
  end if;
  return jsonb_build_object('entry_id', v_entry.id,
                            'balance', (select s.balance_credits from public.sms_settings s where s.tenant_id = v_tenant));
end;
$$;

-- correct: tenant_id, entry_id (the entry being fixed), direction plus|minus, credits, note,
-- request_key. A minus correction cannot take the balance below zero.
create or replace function app.platform_sms_correct(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.platform_sms_tenant(p);
  v_credits integer := app.platform_sms_credits(p);
  v_note    text := app.platform_sms_note(p);
  v_key     uuid := nullif(p ->> 'request_key', '')::uuid;
  v_fixes   uuid := nullif(p ->> 'entry_id', '')::uuid;
  v_dir     text := p ->> 'direction';
  v_entry   public.sms_credit_entries%rowtype;
begin
  if v_key is null or v_dir is null or v_dir not in ('plus', 'minus') then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_fixes is null or not exists (select 1 from public.sms_credit_entries e where e.id = v_fixes and e.tenant_id = v_tenant) then
    perform app.admin_fail('entry_not_found', 'Choose the entry this corrects.', '22023');
  end if;
  select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
  if not found then
    begin
      insert into public.sms_credit_entries (tenant_id, entry_kind, credits, corrects_entry_id, note, platform_user_id, request_key)
      values (v_tenant, 'correction_' || v_dir, v_credits, v_fixes, v_note, auth.uid(), v_key)
      returning * into v_entry;
    exception when unique_violation then
      select * into v_entry from public.sms_credit_entries e where e.tenant_id = v_tenant and e.request_key = v_key;
    end;
  end if;
  return jsonb_build_object('entry_id', v_entry.id,
                            'balance', (select s.balance_credits from public.sms_settings s where s.tenant_id = v_tenant));
end;
$$;

-- add_template: event_key, language, dlt_template_id, body. The new text becomes the active one for its
-- event and language; the old one is switched off (kept, so the log still shows it).
create or replace function app.platform_sms_add_template(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_event text := p ->> 'event_key';
  v_lang  text := coalesce(p ->> 'language', 'en');
  v_dlt   text := app.admin_text(p, 'dlt_template_id');
  v_body  text := btrim(p ->> 'body');
  v_id    uuid;
begin
  if v_event is null or v_event not in ('otp_points_redeem', 'otp_booking', 'otp_cancel', 'otp_mobile_change',
                                        'rating_link', 'tracking_link') or v_lang not in ('en', 'ml') then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_dlt is null or v_dlt !~ '^[0-9]{6,30}$' then
    perform app.admin_fail('dlt_id_invalid', 'Give the DLT template id (digits only).');
  end if;
  if v_body is null or char_length(v_body) not between 10 and 640 or v_body !~ '\{#var#\}' then
    perform app.admin_fail('body_invalid', 'Paste the registered text with {#var#} where each value goes.');
  end if;
  -- One-time code texts carry exactly one value: the code.
  if v_event like 'otp_%' and cardinality(string_to_array(v_body, '{#var#}')) <> 2 then
    perform app.admin_fail('body_one_value', 'A code text has exactly one {#var#}: the code.');
  end if;
  update public.sms_templates set is_active = false where event_key = v_event and language = v_lang and is_active;
  insert into public.sms_templates (event_key, language, dlt_template_id, body, created_by_user_id)
  values (v_event, v_lang, v_dlt, v_body, auth.uid())
  returning id into v_id;
  return jsonb_build_object('template_id', v_id);
end;
$$;

-- switch_template: template_id, is_active. Switching one on switches off the other text of its event
-- and language.
create or replace function app.platform_sms_switch_template(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tpl public.sms_templates%rowtype;
  v_on  boolean;
begin
  if jsonb_typeof(p -> 'is_active') <> 'boolean' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_on := (p ->> 'is_active')::boolean;
  select * into v_tpl from public.sms_templates where id = nullif(p ->> 'template_id', '')::uuid for update;
  if not found then
    perform app.admin_fail('template_not_found', 'This text is not on the list.', '22023');
  end if;
  if v_on then
    update public.sms_templates set is_active = false
    where event_key = v_tpl.event_key and language = v_tpl.language and is_active and id <> v_tpl.id;
  end if;
  update public.sms_templates set is_active = v_on where id = v_tpl.id;
  return jsonb_build_object('template_id', v_tpl.id, 'is_active', v_on);
end;
$$;

-- The door. Server key only: the server passes the session id from the caller's verified sign-in
-- token and the visitor address verified from the hosting platform's own headers. Only a live super
-- admin session may use it.
create or replace function public.platform_sms_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
  v_tenant uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    perform app.admin_fail('not_allowed', 'Only the super admin can do this.', '42501');
  end if;
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'top_up' then v_out := app.platform_sms_top_up(v);
    when 'correct' then v_out := app.platform_sms_correct(v);
    when 'add_template' then v_out := app.platform_sms_add_template(v);
    when 'switch_template' then v_out := app.platform_sms_switch_template(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  -- Credit entries are written to the company's activity log by their own trigger. Registered texts
  -- belong to no company, so the platform list itself records who added each one and when.
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.platform_sms_action(uuid, inet, text, jsonb) is
  'Server only: super admin SMS credit top-ups, corrections and registered texts, as a live super admin session.';

-- ---------------------------------------------------------------------------
-- 4. Can SMS be sent now? For every signed-in staff member (the screens show "SMS credits finished;
--    use WhatsApp"). No numbers: only yes or no per event.
-- ---------------------------------------------------------------------------

create or replace function public.sms_status() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_tenant_id() is null then null else
    jsonb_build_object(
      'has_credits', coalesce((select s.balance_credits > 0 from public.sms_settings s
                               where s.tenant_id = app.current_tenant_id()), false),
      'events', coalesce((select jsonb_object_agg(e, app.sms_can_send(app.current_tenant_id(), e))
                          from unnest(array['otp_points_redeem', 'otp_booking', 'otp_cancel', 'otp_mobile_change',
                                            'rating_link', 'tracking_link']) e), '{}'::jsonb))
  end
$$;

comment on function public.sms_status() is
  'For the signed-in staff member''s company: whether SMS can be sent now, overall and per kind. No balances.';

-- ---------------------------------------------------------------------------
-- 5. The low-credit bell also goes out as a push (section 3.2 "bell + push").
-- ---------------------------------------------------------------------------

create or replace function app.push_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.account_locked', 'jobs.pending_lead_waiting', 'jobs.pending_lead_reminder',
               'jobs.verification_needed', 'jobs.job_assigned', 'jobs.job_dispatched', 'jobs.cancel_requested',
               'jobs.job_cancelled', 'jobs.delay_not_dispatched', 'jobs.delay_not_completed',
               'money.cash_overdue', 'money.driver_cash_over_limit', 'messaging.low_rating',
               'messaging.sms_credits_low']
$$;

-- ---------------------------------------------------------------------------
-- 6. Messages whose gateway answer never arrived (review S4 of PR 57). The step's door commits the
--    message and its credits, then the server calls the gateway and records the answer. If the server
--    stops in between, the message would stay "queued" with its credits taken. Every 10 minutes, a
--    message queued more than 15 minutes ago is marked failed (no_answer) and its credits come back.
-- ---------------------------------------------------------------------------

create or replace function app.sms_sweep_stuck(p_older_than interval default interval '15 minutes') returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_n  integer := 0;
begin
  for v_id in
    select l.id from public.sms_log l
    where l.status = 'queued' and l.created_at < now() - p_older_than
    order by l.created_at
    limit 500
    for update skip locked
  loop
    perform public.sms_record_result(v_id, false, 'none', null, 'no_answer');
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

comment on function app.sms_sweep_stuck(interval) is
  'Marks messages queued for more than 15 minutes as failed (no_answer) and returns their credits.';

select cron.schedule('homedesk-sms-sweep', '*/10 * * * *', $$select app.sms_sweep_stuck()$$);


-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.sms_segments(text), app.sms_fill(text, text[], integer), app.sms_template_for(text), app.sms_can_send(uuid, text),
  app.sms_country_code(uuid), app.sms_country_served(uuid), app.sms_to_mobile(uuid, text), app.sms_sweep_stuck(interval),
  app.sms_queue(uuid, text, text, text[], uuid, integer, uuid, uuid, uuid),
  app.sms_otp_start(uuid, text, text, uuid, uuid, uuid, uuid), app.sms_otp_consume(uuid, uuid, text, uuid, uuid),
  app.platform_sms_tenant(jsonb), app.platform_sms_credits(jsonb), app.platform_sms_note(jsonb),
  app.platform_sms_top_up(jsonb), app.platform_sms_correct(jsonb), app.platform_sms_add_template(jsonb),
  app.platform_sms_switch_template(jsonb)
from public, anon, authenticated;

grant execute on all functions in schema app to service_role;

revoke execute on function public.sms_otp_verify(uuid, uuid, text, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.sms_otp_verify(uuid, uuid, text, text, uuid, uuid) to service_role;
revoke execute on function public.sms_record_result(uuid, boolean, text, text, text) from public, anon, authenticated;
grant execute on function public.sms_record_result(uuid, boolean, text, text, text) to service_role;
revoke execute on function public.platform_sms_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.platform_sms_action(uuid, inet, text, jsonb) to service_role;
revoke execute on function public.sms_status() from public, anon;
grant execute on function public.sms_status() to authenticated, service_role;
