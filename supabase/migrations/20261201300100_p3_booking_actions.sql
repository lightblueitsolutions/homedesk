-- Phase 3 step 9, 2/2: the booking link's public doors, the staff door and the reads. Tier C (public
-- sign-in by one-time code, abuse limits, appointments). Cards TC-P3M9-01 to TC-P3M9-06, decisions
-- DL-1440 to DL-1469.
--
-- The customer's side (no one signed in; the server calls these with the server key only):
--   public.booking_page(code, ip)                 the branch's trade name, phone and workspaces
--   public.booking_send_code(code, ip, mobile, key) a one-time code by SMS (PR 57's app.sms_otp_start)
--   public.booking_verify(code, ip, otp, typed)    checks the code in its OWN call (PR 57's rule)
--   public.booking_open_session(code, ip, otp)     uses the verified code once; a 30-minute session
--   public.booking_session_info(token, ip)         name, saved addresses, "Book again", requests left
--   public.booking_slots(token, workspace, day)    free slots of a day (full slots hidden)
--   public.booking_submit(token, ip, request)      makes the job (stage New, source Booking link)
-- The answers carry no personal data before the code is proved, and say the same thing whether or
-- not a mobile number is known (no enumeration). Limits (DL-1450): 20 wrong link codes an hour per
-- internet address (then every link answers "not found" to it), 5 codes sent an hour per address,
-- 200 codes a day per link, 20 code checks an hour per address, PR 57's 3 codes per number in 15
-- minutes and 5 tries per code, and the link's requests per mobile per day (default 3).
--
-- The staff side: public.booking_action(session, ip, action, args), server only, as the person of a
-- live session; and three reads that run as the signed-in person.

-- ===========================================================================
-- Building blocks
-- ===========================================================================

create or replace function app.booking_fail(p_key text, p_message text, p_code text default '23514') returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception '%', p_message using errcode = p_code, hint = p_key;
end;
$$;

-- The bucket an internet address is counted in (review B2, S4 of PR 71): an IPv4 address as it is, an
-- IPv6 address by its /64 block (one connection usually holds a whole /64, so counting single
-- addresses would let one visitor rotate past every limit). An unknown address is one shared bucket
-- (null), counted like any other.
create or replace function app.booking_ip_key(p_ip inet) returns inet
language sql immutable
set search_path = ''
as $$
  select case when p_ip is null then null
              when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
              else host(p_ip)::inet end
$$;

-- How many events of a kind in the last interval: from one address bucket (p_link null), or for a
-- link from every address (p_ip null and p_link given).
create or replace function app.booking_count(p_kind text, p_ip inet, p_link uuid, p_since interval) returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::integer from booking_private.events e
  where e.kind = p_kind and e.at > now() - p_since
    and (p_link is null or e.booking_link_id = p_link)
    and ((p_link is not null and p_ip is null) or e.ip_address is not distinct from app.booking_ip_key(p_ip))
$$;

create or replace function app.booking_note(p_kind text, p_ip inet, p_link uuid) returns void
language sql volatile security definer
set search_path = ''
as $$
  insert into booking_private.events (kind, ip_address, booking_link_id) values (p_kind, app.booking_ip_key(p_ip), p_link)
$$;

-- Is this internet address locked out for wrong link codes (20 an hour)?
create or replace function app.booking_ip_blocked(p_ip inet) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.booking_count('miss', p_ip, null, interval '1 hour') >= 20
$$;

-- The link for a code, if the code has the right shape and exists. Counts a miss otherwise.
create or replace function app.booking_link_for(p_code text, p_ip inet) returns public.booking_links
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link public.booking_links;
begin
  if app.booking_ip_blocked(p_ip) then
    return null;
  end if;
  if p_code is not null and p_code ~ '^[A-Za-z0-9_-]{16,64}$' then
    select * into v_link from public.booking_links l where l.link_code = p_code;
  end if;
  if v_link.id is null then
    perform app.booking_note('miss', p_ip, null);
  end if;
  return v_link;
end;
$$;

-- Is the link taking requests: the company switch, the branch's link switch, an active branch.
create or replace function app.booking_link_open(p_link public.booking_links) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_link.id is not null and p_link.is_on
     and coalesce((select ts.is_booking_link_on from public.tenant_settings ts where ts.tenant_id = p_link.tenant_id), false)
     and exists (select 1 from public.branches b where b.tenant_id = p_link.tenant_id and b.id = p_link.branch_id and b.is_active)
$$;

-- The workspaces a link offers: its list (empty = every workspace the branch offers), only active
-- workspaces the branch has switched on.
create or replace function app.booking_workspaces(p_link public.booking_links) returns setof public.workspaces
language sql stable security definer
set search_path = ''
as $$
  select w.* from public.workspaces w
  where w.tenant_id = p_link.tenant_id and w.is_active
    and (cardinality(p_link.workspace_ids) = 0 or w.id = any (p_link.workspace_ids))
    and exists (select 1 from public.branch_workspaces bw
                where bw.tenant_id = w.tenant_id and bw.branch_id = p_link.branch_id and bw.workspace_id = w.id and bw.is_enabled)
  order by w.sort_order, w.display_name
$$;

-- Appointment settings that are live: the company add-on is on and the branch-workspace uses slots.
create or replace function app.booking_slot_settings(p_tenant_id uuid, p_branch_id uuid, p_workspace_id uuid)
returns public.appointment_settings
language sql stable security definer
set search_path = ''
as $$
  select a.* from public.appointment_settings a
  where a.tenant_id = p_tenant_id and a.branch_id = p_branch_id and a.workspace_id = p_workspace_id and a.is_slots_on
    -- A signed-in user reads only their own company (review S3 of PR 71); the server's own calls pass.
    and (app.current_tenant_id() is null or a.tenant_id = app.current_tenant_id())
    and coalesce((select ts.is_appointments_on from public.tenant_settings ts where ts.tenant_id = p_tenant_id), false)
$$;

-- The slots of one day: from the branch's opening time to its closing time in steps of the slot
-- length (the last slot ends by closing), none on a closed day or a holiday, none already started.
-- capacity = jobs per slot; booked = live slots booked.
create or replace function app.booking_day_slots(p_tenant_id uuid, p_branch_id uuid, p_workspace_id uuid, p_day date)
returns table (starts_at timestamptz, ends_at timestamptz, capacity integer, booked integer)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_set  public.appointment_settings;
  v_tz   text;
  v_open time;
  v_shut time;
  v_t    time;
begin
  v_set := app.booking_slot_settings(p_tenant_id, p_branch_id, p_workspace_id);
  if v_set.id is null or p_day is null then
    return;
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  select h.opens_at, h.closes_at into v_open, v_shut
  from public.branch_hours h
  where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.weekday = extract(isodow from p_day)::smallint
    and h.is_open
    and not exists (select 1 from public.branch_holidays x
                    where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id and x.holiday_on = p_day);
  if v_open is null or v_shut is null or v_shut <= v_open then
    return;
  end if;
  v_t := v_open;
  while v_t + make_interval(mins => v_set.slot_minutes) <= v_shut
        and v_t + make_interval(mins => v_set.slot_minutes) > v_t loop
    starts_at := (p_day + v_t) at time zone v_tz;
    ends_at := starts_at + make_interval(mins => v_set.slot_minutes);
    capacity := v_set.jobs_per_slot;
    -- Any live booking that overlaps counts, so a changed slot length cannot double-book (review S5).
    select count(*)::integer into booked from public.appointment_slots s
    where s.tenant_id = p_tenant_id and s.branch_id = p_branch_id and s.workspace_id = p_workspace_id
      and s.slot_starts_at < ends_at and s.slot_ends_at > starts_at and s.released_at is null;
    if starts_at > now() then
      return next;
    end if;
    v_t := v_t + make_interval(mins => v_set.slot_minutes);
  end loop;
end;
$$;

-- "10:00 to 11:00" in the company's time zone (kept as the job's requested window).
create or replace function app.booking_slot_label(p_tenant_id uuid, p_starts timestamptz, p_ends timestamptz) returns text
language sql stable security definer
set search_path = ''
as $$
  select to_char(p_starts at time zone ts.time_zone, 'HH24:MI') || ' to ' || to_char(p_ends at time zone ts.time_zone, 'HH24:MI')
  from public.tenant_settings ts where ts.tenant_id = p_tenant_id
$$;

-- Books one slot for a job: the slot must be one of the day's slots and not full. Serialised per slot
-- so two bookings at the same moment cannot both take the last place.
create or replace function app.booking_take_slot(p_job public.jobs, p_starts timestamptz) returns public.appointment_slots
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_day   date;
  v_slot  record;
  v_row   public.appointment_slots;
begin
  select (p_starts at time zone ts.time_zone)::date into v_day from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  perform pg_advisory_xact_lock(hashtextextended('homedesk.slot:' || p_job.tenant_id || ':' || p_job.branch_id || ':'
                                                 || p_job.workspace_id || ':' || p_starts::text, 0));
  select * into v_slot from app.booking_day_slots(p_job.tenant_id, p_job.branch_id, p_job.workspace_id, v_day) d
  where d.starts_at = p_starts;
  if v_slot.starts_at is null then
    perform app.booking_fail('slot_invalid', 'Choose one of the free slots.');
  end if;
  if v_slot.booked >= v_slot.capacity then
    perform app.booking_fail('slot_full', 'This slot was just taken. Choose another.');
  end if;
  insert into public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at, slot_ends_at, job_id, created_by)
  values (p_job.tenant_id, p_job.branch_id, p_job.workspace_id, v_slot.starts_at, v_slot.ends_at, p_job.id,
          case when app.current_tenant_id() = p_job.tenant_id then app.current_staff_id() end)
  returning * into v_row;
  return v_row;
end;
$$;

-- The session for a token: right shape, known fingerprint, not expired, link still open.
create or replace function app.booking_session(p_token text) returns booking_private.sessions
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s    booking_private.sessions;
  v_link public.booking_links;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{43}$' then
    return null;
  end if;
  select * into v_s from booking_private.sessions s
  where s.token_hash = extensions.digest(p_token, 'sha256') and s.expires_at > now();
  if v_s.id is null then
    return null;
  end if;
  select * into v_link from public.booking_links l where l.tenant_id = v_s.tenant_id and l.id = v_s.booking_link_id;
  if not app.booking_link_open(v_link) then
    return null;
  end if;
  return v_s;
end;
$$;

-- What the page shows before anyone proves a mobile: no personal data.
create or replace function app.booking_public_view(p_link public.booking_links) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'trade_name', b.trade_name,
    'branch_phone', b.phone,
    'booking_ahead_days', p_link.booking_ahead_days,
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
        'id', w.id, 'name', w.display_name, 'type', w.workspace_type,
        'slots', (app.booking_slot_settings(w.tenant_id, p_link.branch_id, w.id)).id is not null,
        'ahead_days', coalesce((app.booking_slot_settings(w.tenant_id, p_link.branch_id, w.id)).booking_ahead_days,
                               p_link.booking_ahead_days)))
      from app.booking_workspaces(p_link) w), '[]'::jsonb),
    'needs_pin', exists (select 1 from public.branch_pincodes p where p.tenant_id = p_link.tenant_id and p.branch_id = p_link.branch_id),
    'sms_ready', app.sms_can_send(p_link.tenant_id, 'otp_booking'),
    'time_zone', (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_link.tenant_id))
  from public.branches b where b.tenant_id = p_link.tenant_id and b.id = p_link.branch_id
$$;

-- Requests made today (company's day) by a mobile, across the company's links.
create or replace function app.booking_requests_today(p_tenant_id uuid, p_mobile text) returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::integer from public.booking_requests r
  where r.tenant_id = p_tenant_id and r.mobile = p_mobile and r.status = 'job_created'
    and r.created_at >= (app.tenant_today(p_tenant_id)::timestamp
                         at time zone (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_tenant_id))
$$;

-- A pin code in the form the branch lists use: spaces removed, capitals.
create or replace function app.booking_pin(p_pin text) returns text
language sql immutable
set search_path = ''
as $$
  select nullif(upper(regexp_replace(coalesce(p_pin, ''), '\s', '', 'g')), '')
$$;

-- ===========================================================================
-- The customer's side
-- ===========================================================================

create or replace function public.booking_page(p_code text, p_ip inet default null) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link public.booking_links;
begin
  v_link := app.booking_link_for(p_code, p_ip);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if not app.booking_link_open(v_link) then
    return jsonb_build_object('state', 'off',
      'trade_name', (select b.trade_name from public.branches b where b.tenant_id = v_link.tenant_id and b.id = v_link.branch_id));
  end if;
  return jsonb_build_object('state', 'open') || app.booking_public_view(v_link);
end;
$$;

comment on function public.booking_page(text, inet) is
  'Server only: the public booking page for a link code (trade name, branch phone, workspaces). No personal data.';

-- Sends a one-time code. Answers (state): sent (with the code's id and the SMS for the server to
-- send), call_branch (no SMS possible: no credits, no registered text, country not served, or the
-- link's daily SMS cap), limit_reached (this mobile used today's requests: no SMS spent), wait (a code
-- was just sent), busy (this internet address asked too often), mobile_invalid, not_found, off.
create or replace function public.booking_send_code(p_code text, p_ip inet, p_mobile text, p_request_key uuid)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link   public.booking_links;
  v_mobile text;
  v_to     text;
  v_sms    jsonb;
  v_hint   text;
begin
  v_link := app.booking_link_for(p_code, p_ip);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if not app.booking_link_open(v_link) then
    return jsonb_build_object('state', 'off');
  end if;
  if p_request_key is null then
    return jsonb_build_object('state', 'invalid');
  end if;
  if app.booking_count('send', p_ip, null, interval '1 hour') >= 5 then
    return jsonb_build_object('state', 'busy');
  end if;
  if app.booking_count('send', null, v_link.id, interval '1 day') >= 200 then
    return jsonb_build_object('state', 'call_branch');
  end if;
  v_mobile := app.normalise_phone(p_mobile, app.tenant_phone_country_code(v_link.tenant_id));
  if v_mobile is null or v_mobile !~ '^[0-9]{6,15}$' then
    return jsonb_build_object('state', 'mobile_invalid');
  end if;
  if app.booking_requests_today(v_link.tenant_id, v_mobile) >= v_link.daily_limit_per_mobile then
    return jsonb_build_object('state', 'limit_reached');
  end if;
  if not app.sms_can_send(v_link.tenant_id, 'otp_booking') then
    return jsonb_build_object('state', 'call_branch');
  end if;
  -- At most 6 booking codes a day to one number, from any address (review B2 of PR 71). The number in
  -- the gateway's form; one that cannot get an SMS is answered as not valid (review B3).
  begin
    v_to := app.sms_to_mobile(v_link.tenant_id, v_mobile);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    return jsonb_build_object('state', case when v_hint = 'sms_mobile_invalid' then 'mobile_invalid' else 'call_branch' end);
  end;
  if (select count(*) from public.sms_otps o
      where o.tenant_id = v_link.tenant_id and o.purpose = 'booking' and o.mobile = v_to
        and o.created_at > now() - interval '1 day') >= 6 then
    return jsonb_build_object('state', 'call_branch');
  end if;

  perform app.booking_note('send', p_ip, v_link.id);
  begin
    v_sms := app.sms_otp_start(v_link.tenant_id, 'booking', v_mobile, p_request_key, v_link.branch_id);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    return jsonb_build_object('state', case
      when v_hint in ('otp_too_many', 'otp_wait') then 'wait'
      when v_hint = 'sms_mobile_invalid' then 'mobile_invalid'
      else 'call_branch' end);
  end;
  return v_sms || jsonb_build_object('state', 'sent');
end;
$$;

comment on function public.booking_send_code(text, inet, text, uuid) is
  'Server only: sends a booking one-time code through the SMS credit ledger, within the booking link''s abuse limits.';

-- Checks a typed code in its own call (PR 57, DL-973): the try counts for good. Answers PR 57's
-- states (ok, wrong, expired, too_many_tries, used, not_found) or busy (20 checks an hour per
-- internet address) and not_found / off for the link.
create or replace function public.booking_verify(p_code text, p_ip inet, p_otp_id uuid, p_typed text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link public.booking_links;
begin
  v_link := app.booking_link_for(p_code, p_ip);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if not app.booking_link_open(v_link) then
    return jsonb_build_object('state', 'off');
  end if;
  if app.booking_count('check', p_ip, null, interval '1 hour') >= 20 then
    return jsonb_build_object('state', 'busy');
  end if;
  perform app.booking_note('check', p_ip, v_link.id);
  return jsonb_build_object('state', public.sms_otp_verify(v_link.tenant_id, p_otp_id, 'booking', p_typed));
end;
$$;

comment on function public.booking_verify(text, inet, uuid, text) is
  'Server only: checks a booking one-time code in its own transaction (tries count for good).';

-- Uses the verified code once and opens a 30-minute session. Returns the token once (only its
-- SHA-256 is kept). Answers state ok with token and expires_at, or expired.
create or replace function public.booking_open_session(p_code text, p_ip inet, p_otp_id uuid) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link   public.booking_links;
  v_otp    public.sms_otps;
  v_token  text;
  v_mobile text;
  v_s      booking_private.sessions;
begin
  v_link := app.booking_link_for(p_code, p_ip);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if not app.booking_link_open(v_link) then
    return jsonb_build_object('state', 'off');
  end if;
  select * into v_otp from public.sms_otps o
  where o.tenant_id = v_link.tenant_id and o.id = p_otp_id and o.purpose = 'booking';
  if v_otp.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  begin
    perform app.sms_otp_consume(v_link.tenant_id, v_otp.id, 'booking');
  exception when others then
    return jsonb_build_object('state', 'expired');
  end;
  v_mobile := app.normalise_phone(v_otp.mobile, app.tenant_phone_country_code(v_link.tenant_id));
  v_token := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  insert into booking_private.sessions (tenant_id, booking_link_id, mobile, otp_id, token_hash, expires_at, ip_address)
  values (v_link.tenant_id, v_link.id, v_mobile, v_otp.id, extensions.digest(v_token, 'sha256'),
          now() + interval '30 minutes', p_ip)
  returning * into v_s;
  return jsonb_build_object('state', 'ok', 'token', v_token, 'expires_at', v_s.expires_at);
end;
$$;

comment on function public.booking_open_session(text, inet, uuid) is
  'Server only: uses a verified booking code once and opens a 30-minute booking session (token returned once).';

-- The verified customer's own details for the form: name if known, saved addresses, the last three
-- jobs for "Book again" (workspaces this link offers), and requests left today.
create or replace function public.booking_session_info(p_token text, p_ip inet default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s        booking_private.sessions;
  v_link     public.booking_links;
  v_customer public.customers;
  v_id       uuid;
begin
  v_s := app.booking_session(p_token);
  if v_s.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_link from public.booking_links l where l.tenant_id = v_s.tenant_id and l.id = v_s.booking_link_id;
  select c.id into v_id from public.customers c where c.tenant_id = v_s.tenant_id and c.mobile = v_s.mobile;
  if v_id is not null then
    v_id := app.resolve_merged_customer(v_s.tenant_id, v_id);
    select * into v_customer from public.customers c where c.tenant_id = v_s.tenant_id and c.id = v_id;
    if app.customer_status(v_s.tenant_id, v_id) <> 'active' then
      return jsonb_build_object('state', 'call_branch') || app.booking_public_view(v_link);
    end if;
  end if;
  return jsonb_build_object(
    'state', 'open',
    'mobile_end', right(v_s.mobile, 4),
    'expires_at', v_s.expires_at,
    'requests_left', greatest(v_link.daily_limit_per_mobile - app.booking_requests_today(v_s.tenant_id, v_s.mobile), 0),
    'name', v_customer.name,
    'addresses', coalesce((select jsonb_agg(jsonb_build_object(
        'id', a.id, 'label', a.label, 'label_text', a.label_text, 'address_text', a.address_text,
        'landmark', a.landmark, 'pin_code', a.pin_code) order by a.is_default desc, a.created_at desc)
      from public.customer_addresses a
      where a.tenant_id = v_s.tenant_id and a.customer_id = v_customer.id and a.deleted_at is null and a.erased_at is null), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(r) from (
        select jsonb_build_object('workspace_id', j.workspace_id, 'workspace_name', w.display_name,
                                  'needs_text', left(j.needs_text, 300), 'address_id', j.address_id,
                                  'requested_on', j.requested_on) r
        from public.jobs j
        join app.booking_workspaces(v_link) w on w.id = j.workspace_id
        where j.tenant_id = v_s.tenant_id and j.customer_id = v_customer.id
        order by j.created_at desc
        limit 3) x), '[]'::jsonb)
  ) || app.booking_public_view(v_link);
end;
$$;

comment on function public.booking_session_info(text, inet) is
  'Server only: the verified booking customer''s name, saved addresses, last three jobs and requests left today.';

-- Free slots of a day for the form (full slots are not listed).
create or replace function public.booking_slots(p_token text, p_workspace_id uuid, p_day date) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s    booking_private.sessions;
  v_link public.booking_links;
begin
  v_s := app.booking_session(p_token);
  if v_s.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_link from public.booking_links l where l.tenant_id = v_s.tenant_id and l.id = v_s.booking_link_id;
  if not exists (select 1 from app.booking_workspaces(v_link) w where w.id = p_workspace_id) then
    return jsonb_build_object('state', 'open', 'slots', '[]'::jsonb);
  end if;
  -- Only days inside the booking window (review B1 of PR 71).
  if p_day is null or p_day < app.tenant_today(v_s.tenant_id)
     or p_day > app.tenant_today(v_s.tenant_id)
                + coalesce((app.booking_slot_settings(v_s.tenant_id, v_link.branch_id, p_workspace_id)).booking_ahead_days,
                           v_link.booking_ahead_days) then
    return jsonb_build_object('state', 'open', 'slots', '[]'::jsonb);
  end if;
  return jsonb_build_object('state', 'open', 'slots', coalesce((
    select jsonb_agg(jsonb_build_object('starts_at', d.starts_at,
                                        'label', app.booking_slot_label(v_s.tenant_id, d.starts_at, d.ends_at))
                     order by d.starts_at)
    from app.booking_day_slots(v_s.tenant_id, v_link.branch_id, p_workspace_id, p_day) d
    where d.booked < d.capacity), '[]'::jsonb));
end;
$$;

comment on function public.booking_slots(text, uuid, date) is 'Server only: the free appointment slots of a day for a booking session.';

-- Makes the job. Request: {request_key, workspace_id, requested_on, slot_starts_at?, name?,
-- address_id? | new_address {address_text, landmark?, pin_code?, latitude?, longitude?}, notes?}.
-- Answers state thanks (job number, date, slot), or a refusal state: expired, limit_reached,
-- workspace_invalid, date_invalid, slot_required, slot_invalid, slot_full, name_required,
-- address_required, address_invalid, pin_required, area_not_served, location_invalid, call_branch.
create or replace function public.booking_submit(p_token text, p_ip inet, p_request jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s         booking_private.sessions;
  v_link      public.booking_links;
  v_key       uuid;
  v_prev      public.booking_requests;
  v_ws        public.workspaces;
  v_set       public.appointment_settings;
  v_today     date;
  v_day       date;
  v_ahead     integer;
  v_slot_at   timestamptz;
  v_slot      public.appointment_slots;
  v_customer  uuid;
  v_name      text := nullif(btrim(p_request ->> 'name'), '');
  v_address   uuid;
  v_addr      public.customer_addresses;
  v_new       jsonb := p_request -> 'new_address';
  v_lat       numeric;
  v_lng       numeric;
  v_link_map  text;
  v_pin       text;
  v_notes     text := nullif(btrim(p_request ->> 'notes'), '');
  v_is_lead   boolean;
  v_job       public.jobs;
  v_watcher   uuid;
  v_window    text;
  v_hint      text;
begin
  v_s := app.booking_session(p_token);
  if v_s.id is null then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_link from public.booking_links l where l.tenant_id = v_s.tenant_id and l.id = v_s.booking_link_id;
  begin
    v_key := (p_request ->> 'request_key')::uuid;
  exception when others then
    v_key := null;
  end;
  if v_key is null then
    return jsonb_build_object('state', 'invalid');
  end if;

  -- One request at a time per mobile, so the daily limit holds under double clicks and two tabs.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.booking:' || v_s.tenant_id || ':' || v_s.mobile, 0));
  select * into v_prev from public.booking_requests r where r.tenant_id = v_s.tenant_id and r.request_key = v_key;
  if v_prev.id is not null then
    if v_prev.mobile <> v_s.mobile then
      return jsonb_build_object('state', 'invalid');
    end if;
    return jsonb_build_object('state', 'thanks', 'repeat', true,
      'job_number', (select j.job_number from public.jobs j where j.tenant_id = v_prev.tenant_id and j.id = v_prev.job_id),
      'requested_on', v_prev.requested_on);
  end if;
  if app.booking_requests_today(v_s.tenant_id, v_s.mobile) >= v_link.daily_limit_per_mobile then
    return jsonb_build_object('state', 'limit_reached');
  end if;

  -- Workspace and day.
  begin
    select w.* into v_ws from app.booking_workspaces(v_link) w where w.id = (p_request ->> 'workspace_id')::uuid;
    v_day := (p_request ->> 'requested_on')::date;
    v_slot_at := nullif(p_request ->> 'slot_starts_at', '')::timestamptz;
    v_lat := nullif(v_new ->> 'latitude', '')::numeric;
    v_lng := nullif(v_new ->> 'longitude', '')::numeric;
  exception when others then
    return jsonb_build_object('state', 'invalid');
  end;
  if v_ws.id is null then
    return jsonb_build_object('state', 'workspace_invalid');
  end if;
  v_set := app.booking_slot_settings(v_s.tenant_id, v_link.branch_id, v_ws.id);
  v_ahead := coalesce(v_set.booking_ahead_days, v_link.booking_ahead_days);
  v_today := app.tenant_today(v_s.tenant_id);
  if v_day is null or v_day < v_today or v_day > v_today + v_ahead then
    return jsonb_build_object('state', 'date_invalid');
  end if;
  if v_set.id is not null and v_slot_at is null then
    return jsonb_build_object('state', 'slot_required');
  end if;
  if v_set.id is null then
    v_slot_at := null;
  end if;
  -- The slot must be on the requested day (so also inside the window): review B1 of PR 71.
  if v_slot_at is not null
     and (select (v_slot_at at time zone ts.time_zone)::date from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id)
         is distinct from v_day then
    return jsonb_build_object('state', 'slot_invalid');
  end if;
  if v_notes is not null and char_length(v_notes) > 1000 then
    return jsonb_build_object('state', 'invalid');
  end if;

  -- The customer: known by the proved mobile, else new with the name given.
  select c.id into v_customer from public.customers c where c.tenant_id = v_s.tenant_id and c.mobile = v_s.mobile;
  if v_customer is not null then
    v_customer := app.resolve_merged_customer(v_s.tenant_id, v_customer);
    if app.customer_status(v_s.tenant_id, v_customer) <> 'active' then
      return jsonb_build_object('state', 'call_branch');
    end if;
  else
    if v_name is null or char_length(v_name) > 100 then
      return jsonb_build_object('state', 'name_required');
    end if;
    begin
      insert into public.customers (tenant_id, mobile, name, source)
      values (v_s.tenant_id, v_s.mobile, v_name, 'other')
      returning id into v_customer;
    exception when unique_violation then
      select c.id into v_customer from public.customers c where c.tenant_id = v_s.tenant_id and c.mobile = v_s.mobile;
      v_customer := app.resolve_merged_customer(v_s.tenant_id, v_customer);
    end;
  end if;

  -- The address: one of the customer's saved ones, or a new one. "Use my current location" gives a
  -- point, kept as a Google Maps link so the address rules read it like any pasted link.
  if nullif(p_request ->> 'address_id', '') is not null then
    begin
      select a.* into v_addr from public.customer_addresses a
      where a.tenant_id = v_s.tenant_id and a.id = (p_request ->> 'address_id')::uuid and a.customer_id = v_customer
        and a.deleted_at is null and a.erased_at is null;
    exception when others then
      v_addr := null;
    end;
    if v_addr.id is null then
      return jsonb_build_object('state', 'address_invalid');
    end if;
    v_pin := app.booking_pin(v_addr.pin_code);
  else
    if v_new is null or jsonb_typeof(v_new) <> 'object'
       or char_length(coalesce(btrim(v_new ->> 'address_text'), '')) not between 5 and 300 then
      return jsonb_build_object('state', 'address_required');
    end if;
    if char_length(coalesce(v_new ->> 'landmark', '')) > 120 then
      return jsonb_build_object('state', 'invalid');
    end if;
    v_pin := app.booking_pin(v_new ->> 'pin_code');
    if v_pin is not null and v_pin !~ '^[0-9A-Z-]{3,10}$' then
      return jsonb_build_object('state', 'pin_invalid');
    end if;
    if (v_lat is null) <> (v_lng is null) or v_lat not between -90 and 90 or v_lng not between -180 and 180 then
      return jsonb_build_object('state', 'location_invalid');
    end if;
    if v_lat is not null then
      v_link_map := 'https://www.google.com/maps?q=' || round(v_lat, 6)::text || ',' || round(v_lng, 6)::text;
    end if;
  end if;

  -- Pin code serviceability (section 12): a branch that lists pin codes serves only those.
  if exists (select 1 from public.branch_pincodes p where p.tenant_id = v_s.tenant_id and p.branch_id = v_link.branch_id) then
    if v_pin is null then
      return jsonb_build_object('state', 'pin_required');
    end if;
    if not exists (select 1 from public.branch_pincodes p
                   where p.tenant_id = v_s.tenant_id and p.branch_id = v_link.branch_id and app.booking_pin(p.pin_code) = v_pin) then
      return jsonb_build_object('state', 'area_not_served');
    end if;
  end if;

  if v_addr.id is null then
    insert into public.customer_addresses
      (tenant_id, customer_id, label, address_text, map_link, landmark, pin_code, is_default)
    values (v_s.tenant_id, v_customer, 'home', btrim(v_new ->> 'address_text'), v_link_map,
            nullif(btrim(v_new ->> 'landmark'), ''), v_pin,
            not exists (select 1 from public.customer_addresses x
                        where x.tenant_id = v_s.tenant_id and x.customer_id = v_customer and x.is_default))
    returning * into v_addr;
  end if;

  v_is_lead := v_ws.is_pending_leads_on;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           order_source, requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                           first_entry_by, location_kind, location_link)
  values (v_s.tenant_id, v_link.branch_id, v_ws.id, app.jobs_next_number(v_s.tenant_id, v_ws.id), v_customer, v_addr.id, true,
          'booking_link', v_day, null, coalesce(v_notes, 'Requested through the booking link.'), v_is_lead,
          case when v_is_lead then null else app.jobs_tag_stage(v_s.tenant_id, v_ws.id, 'new') end,
          null, case when v_addr.map_link is not null then 'map_link' else 'typed' end, v_addr.map_link)
  returning * into v_job;

  if v_slot_at is not null then
    begin
      v_slot := app.booking_take_slot(v_job, v_slot_at);
    exception when others then
      get stacked diagnostics v_hint = pg_exception_hint;
      raise exception 'slot' using errcode = 'P0001', hint = coalesce(v_hint, 'slot_invalid');
    end;
    v_window := app.booking_slot_label(v_s.tenant_id, v_slot.slot_starts_at, v_slot.slot_ends_at);
    update public.jobs set requested_window = v_window where tenant_id = v_job.tenant_id and id = v_job.id;
  end if;

  perform app.jobs_history(v_job, case when v_is_lead then 'pending_entered' else 'entered' end, null, v_job.stage_id,
                           'booking_link', null);

  insert into public.booking_requests (tenant_id, branch_id, booking_link_id, workspace_id, mobile, customer_id, job_id, otp_id,
                                       requested_on, slot_starts_at, pin_code, status, ip_address, request_key)
  values (v_s.tenant_id, v_link.branch_id, v_link.id, v_ws.id, v_s.mobile, v_customer, v_job.id, v_s.otp_id,
          v_day, v_slot.slot_starts_at, v_pin, 'job_created', p_ip, v_key);

  update public.customers set last_job_at = now() where tenant_id = v_s.tenant_id and id = v_customer;

  for v_watcher in select * from app.job_queue_watchers(v_s.tenant_id, v_link.branch_id) loop
    perform app.notify(v_s.tenant_id, v_watcher,
                       case when v_is_lead then 'jobs.pending_lead_waiting' else 'jobs.booking_request' end,
                       jsonb_build_object('job_number', v_job.job_number, 'workspace', v_ws.display_name),
                       'jobs', v_job.id, '/jobs/' || v_job.id);
  end loop;

  return jsonb_build_object('state', 'thanks', 'repeat', false, 'job_number', v_job.job_number,
                            'requested_on', v_day, 'slot', v_window);
exception
  -- A slot taken at the same moment: nothing of the request is kept (the whole call is undone).
  when sqlstate 'P0001' then
    get stacked diagnostics v_hint = pg_exception_hint;
    if v_hint in ('slot_full', 'slot_invalid') then
      return jsonb_build_object('state', v_hint);
    end if;
    raise;
end;
$$;

comment on function public.booking_submit(text, inet, jsonb) is
  'Server only: makes the job of a booking-link request (stage New or Pending lead, source Booking link), with its slot.';

-- ===========================================================================
-- The staff side: one server-only door
-- ===========================================================================

-- A new random link code: 32 random bytes, 43 characters.
create or replace function app.booking_new_code() returns text
language sql volatile
set search_path = ''
as $$
  select rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=')
$$;

-- Company switches: the Owner only.
create or replace function app.booking_save_company(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.is_owner(), false) then
    perform app.booking_fail('not_allowed', 'Only the Owner can change this.', '42501');
  end if;
  if jsonb_typeof(p -> 'booking_link_on') <> 'boolean' or jsonb_typeof(p -> 'appointments_on') <> 'boolean' then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.tenant_settings
  set is_booking_link_on = (p ->> 'booking_link_on')::boolean, is_appointments_on = (p ->> 'appointments_on')::boolean
  where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('booking_link_on', (p ->> 'booking_link_on')::boolean,
                            'appointments_on', (p ->> 'appointments_on')::boolean);
end;
$$;

-- Checks "Manage settings" for a branch the person can see; returns the branch's link (made with a
-- new code, off, the first time).
create or replace function app.booking_branch_link(p_branch_id uuid) returns public.booking_links
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_link   public.booking_links;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('access.manage_settings') then
    perform app.booking_fail('not_allowed', 'You cannot change settings.', '42501');
  end if;
  if p_branch_id is null or not app.can_see_branch(p_branch_id)
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = p_branch_id) then
    perform app.booking_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  insert into public.booking_links (tenant_id, branch_id, link_code, created_by)
  values (v_caller.tenant_id, p_branch_id, app.booking_new_code(), v_caller.staff_id)
  on conflict (tenant_id, branch_id) do nothing;
  select * into v_link from public.booking_links l where l.tenant_id = v_caller.tenant_id and l.branch_id = p_branch_id
  for update;
  return v_link;
end;
$$;

create or replace function app.booking_save_link(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_link public.booking_links := app.booking_branch_link((p ->> 'branch_id')::uuid);
  v_ws   uuid[];
  v_ahead integer := (p ->> 'booking_ahead_days')::integer;
  v_limit integer := (p ->> 'daily_limit_per_mobile')::integer;
begin
  if jsonb_typeof(p -> 'is_on') <> 'boolean' or jsonb_typeof(coalesce(p -> 'workspace_ids', '[]')) <> 'array'
     or v_ahead is null or v_ahead not between 0 and 90 or v_limit is null or v_limit not between 1 and 20 then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ws from jsonb_array_elements_text(coalesce(p -> 'workspace_ids', '[]')) x;
  update public.booking_links
  set is_on = (p ->> 'is_on')::boolean, workspace_ids = v_ws, booking_ahead_days = v_ahead, daily_limit_per_mobile = v_limit
  where id = v_link.id
  returning * into v_link;
  return jsonb_build_object('branch_id', v_link.branch_id, 'is_on', v_link.is_on, 'link_code', v_link.link_code);
end;
$$;

-- A new code: the old link stops working at once (and every session made through it).
create or replace function app.booking_new_link_code(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_link public.booking_links := app.booking_branch_link((p ->> 'branch_id')::uuid);
begin
  update public.booking_links set link_code = app.booking_new_code() where id = v_link.id returning * into v_link;
  delete from booking_private.sessions s where s.tenant_id = v_link.tenant_id and s.booking_link_id = v_link.id;
  return jsonb_build_object('branch_id', v_link.branch_id, 'link_code', v_link.link_code);
end;
$$;

create or replace function app.booking_save_appointments(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_branch uuid := (p ->> 'branch_id')::uuid;
  v_ws     uuid := (p ->> 'workspace_id')::uuid;
  v_min    integer := (p ->> 'slot_minutes')::integer;
  v_per    integer := (p ->> 'jobs_per_slot')::integer;
  v_ahead  integer := (p ->> 'booking_ahead_days')::integer;
  v_row    public.appointment_settings;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('access.manage_settings') then
    perform app.booking_fail('not_allowed', 'You cannot change settings.', '42501');
  end if;
  if v_branch is null or not app.can_see_branch(v_branch) then
    perform app.booking_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  if jsonb_typeof(p -> 'is_slots_on') <> 'boolean' or v_min is null or v_min not between 10 and 480
     or v_per is null or v_per not between 1 and 100 or v_ahead is null or v_ahead not between 0 and 90 then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.appointment_settings
  set is_slots_on = (p ->> 'is_slots_on')::boolean, slot_minutes = v_min, jobs_per_slot = v_per, booking_ahead_days = v_ahead
  where tenant_id = v_caller.tenant_id and branch_id = v_branch and workspace_id = v_ws
  returning * into v_row;
  if v_row.id is null then
    perform app.booking_fail('workspace_invalid', 'This branch does not offer that workspace.');
  end if;
  return jsonb_build_object('id', v_row.id, 'is_slots_on', v_row.is_slots_on);
end;
$$;

-- The job a staff member may change the slot of: one they can see, still open.
create or replace function app.booking_staff_job(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_job from public.jobs j where j.tenant_id = v_caller.tenant_id and j.id = p_job_id for update;
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    perform app.booking_fail('job_not_found', 'This job was not found.', '42501');
  end if;
  if not (app.has_permission('jobs.create_first_entry') or app.has_permission('jobs.move_stage')) then
    perform app.booking_fail('not_allowed', 'You cannot change this job''s slot.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.booking_fail('job_closed', 'This job is closed.');
  end if;
  return v_job;
end;
$$;

-- Books or moves a job's slot (the old one is freed in the same step).
create or replace function app.booking_book_slot(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job  public.jobs := app.booking_staff_job((p ->> 'job_id')::uuid);
  v_slot public.appointment_slots;
  v_label text;
begin
  if (app.booking_slot_settings(v_job.tenant_id, v_job.branch_id, v_job.workspace_id)).id is null then
    perform app.booking_fail('slots_off', 'Time slots are off for this workspace.');
  end if;
  update public.appointment_slots s set released_at = now()
  where s.tenant_id = v_job.tenant_id and s.job_id = v_job.id and s.released_at is null;
  v_slot := app.booking_take_slot(v_job, (p ->> 'slot_starts_at')::timestamptz);
  v_label := app.booking_slot_label(v_job.tenant_id, v_slot.slot_starts_at, v_slot.slot_ends_at);
  update public.jobs
  set requested_on = (v_slot.slot_starts_at at time zone (select ts.time_zone from public.tenant_settings ts
                                                          where ts.tenant_id = v_job.tenant_id))::date,
      requested_window = v_label
  where tenant_id = v_job.tenant_id and id = v_job.id;
  perform app.log_activity(v_job.tenant_id, 'jobs.appointment.booked', 'jobs', v_job.id, v_job.branch_id, null,
                           jsonb_build_object('slot', v_label, 'starts_at', v_slot.slot_starts_at));
  return jsonb_build_object('slot_id', v_slot.id, 'starts_at', v_slot.slot_starts_at, 'label', v_label);
end;
$$;

create or replace function app.booking_free_slot(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_job  public.jobs := app.booking_staff_job((p ->> 'job_id')::uuid);
  v_n    integer;
begin
  update public.appointment_slots s set released_at = now()
  where s.tenant_id = v_job.tenant_id and s.job_id = v_job.id and s.released_at is null;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    perform app.log_activity(v_job.tenant_id, 'jobs.appointment.freed', 'jobs', v_job.id, v_job.branch_id, null, null);
  end if;
  return jsonb_build_object('freed', v_n > 0);
end;
$$;

create or replace function public.booking_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
  case p_action
    when 'save_company' then v_out := app.booking_save_company(v);
    when 'save_link' then v_out := app.booking_save_link(v);
    when 'new_code' then v_out := app.booking_new_link_code(v);
    when 'save_appointments' then v_out := app.booking_save_appointments(v);
    when 'book_slot' then v_out := app.booking_book_slot(v);
    when 'free_slot' then v_out := app.booking_free_slot(v);
    else perform app.booking_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.booking_action(uuid, inet, text, jsonb) is
  'Server only: booking link and appointment settings, and booking or freeing a job''s slot, as the person of a live session.';

-- ===========================================================================
-- Reads (as the signed-in person)
-- ===========================================================================

-- The settings page: company switches, and per visible branch its link and slot settings.
create or replace function public.booking_settings() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_tenant_id() is null or not app.has_permission('access.manage_settings') then null
  else jsonb_build_object(
    'booking_link_on', ts.is_booking_link_on,
    'appointments_on', ts.is_appointments_on,
    'is_owner', coalesce(app.is_owner(), false),
    'branches', coalesce((select jsonb_agg(jsonb_build_object(
        'id', b.id, 'name', b.name, 'trade_name', b.trade_name,
        'link', (select jsonb_build_object('is_on', l.is_on, 'link_code', l.link_code, 'workspace_ids', l.workspace_ids,
                                           'booking_ahead_days', l.booking_ahead_days,
                                           'daily_limit_per_mobile', l.daily_limit_per_mobile)
                 from public.booking_links l where l.tenant_id = b.tenant_id and l.branch_id = b.id),
        'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', w.id, 'name', w.display_name, 'is_slots_on', a.is_slots_on, 'slot_minutes', a.slot_minutes,
            'jobs_per_slot', a.jobs_per_slot, 'booking_ahead_days', a.booking_ahead_days) order by w.sort_order, w.display_name)
          from public.branch_workspaces bw
          join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
          left join public.appointment_settings a on a.tenant_id = bw.tenant_id and a.branch_id = bw.branch_id and a.workspace_id = w.id
          where bw.tenant_id = b.tenant_id and bw.branch_id = b.id and bw.is_enabled), '[]'::jsonb))
        order by b.name)
      from public.branches b
      where b.tenant_id = ts.tenant_id and b.is_active and app.can_see_branch(b.id)), '[]'::jsonb))
  end
  from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id()
$$;

comment on function public.booking_settings() is
  'Booking link and appointment settings of the branches the person sees ("Manage settings" only).';

-- Free slots of a day for a staff screen (a branch the person sees).
create or replace function public.appointment_free_slots(p_branch_id uuid, p_workspace_id uuid, p_day date) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_tenant_id() is null or not app.can_see_branch(p_branch_id) then '[]'::jsonb
  else coalesce((select jsonb_agg(jsonb_build_object('starts_at', d.starts_at, 'free', d.capacity - d.booked,
                                                     'label', app.booking_slot_label(app.current_tenant_id(), d.starts_at, d.ends_at))
                                  order by d.starts_at)
                 from app.booking_day_slots(app.current_tenant_id(), p_branch_id, p_workspace_id, p_day) d
                 where d.booked < d.capacity), '[]'::jsonb) end
$$;

-- The branches and workspaces with live time slots that the person may see (calendar choices).
create or replace function public.appointment_places() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('branch_id', b.id, 'branch_name', b.name,
                                               'workspace_id', w.id, 'workspace_name', w.display_name)
                            order by b.name, w.sort_order, w.display_name), '[]'::jsonb)
  from public.appointment_settings a
  join public.branches b on b.tenant_id = a.tenant_id and b.id = a.branch_id and b.is_active
  join public.workspaces w on w.tenant_id = a.tenant_id and w.id = a.workspace_id and w.is_active
  join public.tenant_settings ts on ts.tenant_id = a.tenant_id and ts.is_appointments_on
  where a.tenant_id = app.current_tenant_id() and a.is_slots_on
    and app.has_permission('jobs.view_queue') and app.can_see_branch(a.branch_id)
$$;

-- A job's live slot and whether slots are on for its workspace (job sheet panel).
create or replace function public.job_appointment(p_job_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'slots_on', (app.booking_slot_settings(j.tenant_id, j.branch_id, j.workspace_id)).id is not null,
    'branch_id', j.branch_id, 'workspace_id', j.workspace_id,
    'is_open', j.completed_at is null and j.cancelled_at is null,
    'slot', (select jsonb_build_object('starts_at', s.slot_starts_at,
                                       'label', app.booking_slot_label(j.tenant_id, s.slot_starts_at, s.slot_ends_at),
                                       'day', (s.slot_starts_at at time zone ts.time_zone)::date)
             from public.appointment_slots s where s.tenant_id = j.tenant_id and s.job_id = j.id and s.released_at is null))
  from public.jobs j
  join public.tenant_settings ts on ts.tenant_id = j.tenant_id
  where j.tenant_id = app.current_tenant_id() and j.id = p_job_id and app.can_see_job(j.branch_id, j.id)
$$;

-- The calendar of a branch: days x slots, with the booked jobs the person may open. Runs as the
-- person: only rows row level security lets them see.
create or replace function public.appointments_calendar(p_branch_id uuid, p_workspace_id uuid, p_from date, p_days integer)
returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_tz     text;
  v_out    jsonb := '[]'::jsonb;
  v_day    date;
  v_set    public.appointment_settings;
  v_open   time;
  v_shut   time;
  v_t      time;
  v_start  timestamptz;
  v_slots  jsonb;
begin
  if v_tenant is null or p_branch_id is null or not app.can_see_branch(p_branch_id) or p_days not between 1 and 14 then
    return '[]'::jsonb;
  end if;
  v_set := app.booking_slot_settings(v_tenant, p_branch_id, p_workspace_id);
  if v_set.id is null then
    return '[]'::jsonb;
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;
  for i in 0 .. p_days - 1 loop
    v_day := p_from + i;
    v_slots := '[]'::jsonb;
    v_open := null;
    v_shut := null;
    select h.opens_at, h.closes_at into v_open, v_shut
    from public.branch_hours h
    where h.tenant_id = v_tenant and h.branch_id = p_branch_id and h.weekday = extract(isodow from v_day)::smallint and h.is_open
      and not exists (select 1 from public.branch_holidays x where x.tenant_id = h.tenant_id and x.branch_id = h.branch_id
                                                              and x.holiday_on = v_day);
    if v_open is not null and v_shut > v_open then
      v_t := v_open;
      while v_t + make_interval(mins => v_set.slot_minutes) <= v_shut
            and v_t + make_interval(mins => v_set.slot_minutes) > v_t loop
        v_start := (v_day + v_t) at time zone v_tz;
        v_slots := v_slots || jsonb_build_object(
          'starts_at', v_start,
          'label', to_char(v_t, 'HH24:MI'),
          'capacity', v_set.jobs_per_slot,
          'booked', (select count(*) from public.appointment_slots s
                     where s.tenant_id = v_tenant and s.branch_id = p_branch_id and s.workspace_id = p_workspace_id
                       and s.slot_starts_at < v_start + make_interval(mins => v_set.slot_minutes)
                       and s.slot_ends_at > v_start and s.released_at is null),
          'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
                            from public.appointment_slots s
                            join public.jobs j on j.tenant_id = s.tenant_id and j.id = s.job_id
                            where s.tenant_id = v_tenant and s.branch_id = p_branch_id and s.workspace_id = p_workspace_id
                              and s.slot_starts_at < v_start + make_interval(mins => v_set.slot_minutes)
                              and s.slot_ends_at > v_start and s.released_at is null), '[]'::jsonb));
        v_t := v_t + make_interval(mins => v_set.slot_minutes);
      end loop;
    end if;
    v_out := v_out || jsonb_build_object('day', v_day, 'slots', v_slots);
  end loop;
  return v_out;
end;
$$;

comment on function public.appointments_calendar(uuid, uuid, date, integer) is
  'A branch''s appointment calendar (days x slots, booked counts, jobs the person may see). Runs as the person.';

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.booking_fail(text, text, text), app.booking_ip_key(inet), app.booking_count(text, inet, uuid, interval), app.booking_note(text, inet, uuid),
  app.booking_ip_blocked(inet), app.booking_link_for(text, inet), app.booking_link_open(public.booking_links),
  app.booking_workspaces(public.booking_links), app.booking_slot_settings(uuid, uuid, uuid),
  app.booking_day_slots(uuid, uuid, uuid, date), app.booking_slot_label(uuid, timestamptz, timestamptz),
  app.booking_take_slot(public.jobs, timestamptz), app.booking_session(text), app.booking_public_view(public.booking_links),
  app.booking_requests_today(uuid, text), app.booking_pin(text), app.booking_new_code(), app.booking_save_company(jsonb),
  app.booking_branch_link(uuid), app.booking_save_link(jsonb), app.booking_new_link_code(jsonb),
  app.booking_save_appointments(jsonb), app.booking_staff_job(uuid), app.booking_book_slot(jsonb), app.booking_free_slot(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
-- The two helpers the calendar read uses as the person.
grant execute on function app.booking_slot_settings(uuid, uuid, uuid) to authenticated;

revoke execute on function
  public.booking_page(text, inet), public.booking_send_code(text, inet, text, uuid),
  public.booking_verify(text, inet, uuid, text), public.booking_open_session(text, inet, uuid),
  public.booking_session_info(text, inet), public.booking_slots(text, uuid, date), public.booking_submit(text, inet, jsonb),
  public.booking_action(uuid, inet, text, jsonb)
from public, anon, authenticated;
grant execute on function
  public.booking_page(text, inet), public.booking_send_code(text, inet, text, uuid),
  public.booking_verify(text, inet, uuid, text), public.booking_open_session(text, inet, uuid),
  public.booking_session_info(text, inet), public.booking_slots(text, uuid, date), public.booking_submit(text, inet, jsonb),
  public.booking_action(uuid, inet, text, jsonb)
to service_role;

revoke execute on function public.booking_settings(), public.appointment_free_slots(uuid, uuid, date), public.appointment_places(),
  public.job_appointment(uuid), public.appointments_calendar(uuid, uuid, date, integer) from public, anon;
grant execute on function public.booking_settings(), public.appointment_free_slots(uuid, uuid, date), public.appointment_places(),
  public.job_appointment(uuid), public.appointments_calendar(uuid, uuid, date, integer) to authenticated, service_role;

-- Old counters and ended sessions are cleared every hour (review S7 of PR 71: not only when someone
-- asks for a code).
create or replace function app.run_booking_cleanup() returns void
language sql volatile security definer
set search_path = ''
as $$
  delete from booking_private.events e where e.at < now() - interval '2 days';
  delete from booking_private.sessions s where s.expires_at < now() - interval '1 day';
$$;
revoke all on function app.run_booking_cleanup() from public, anon, authenticated;
select cron.schedule('homedesk-booking-cleanup', '25 * * * *', $$select app.run_booking_cleanup()$$);

-- Customer internet addresses on requests are not for staff screens (review S6 of PR 71).
revoke select on public.booking_requests from authenticated;
grant select (id, tenant_id, branch_id, booking_link_id, workspace_id, mobile, customer_id, job_id, otp_id, requested_on,
              slot_starts_at, pin_code, status, refused_reason, request_key, created_at, created_by, updated_at)
  on public.booking_requests to authenticated;
