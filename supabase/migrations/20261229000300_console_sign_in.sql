-- Product Admin Console, part 4: sign-in (standard 8.1 §24.3, §24.4, §24.5, §24.8, §1.4).
-- Cards TC-P24M12-06 (three steps), -07 (lock), -08 (set-up and recovery), -09 (activity log).
--  * Accounts live in app_auth.console_accounts, apart from every other sign-in. They are added,
--    removed and reset only by the owner's reviewed database change (the app.console_*_product_admin
--    functions at the end, which no app role may run), or reset by another Product Admin.
--  * One server-only door, public.console_auth. It gets SHA-256 values of the session token, the
--    set-up link, the backup code and the typed Product ID, never those values themselves.
--  * Every wrong part gives the same answer, "no". The log says which step failed, never what was typed.
-- Changes no existing row.

-- ---------------------------------------------------------------------------
-- 1. Tables. No app role can read or write any of them.
-- ---------------------------------------------------------------------------
create table app_auth.console_accounts (
  user_id         uuid primary key references public.platform_admins (user_id) on delete restrict,
  email           text not null unique check (email = lower(btrim(email)) and char_length(email) <= 254
                                              and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  password_hash   text,
  totp_secret_enc text check (char_length(totp_secret_enc) between 20 and 400),
  totp_last_step  bigint not null default 0,
  set_up_at       timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz,
  check (set_up_at is null or (password_hash is not null and totp_secret_enc is not null))
);

create table app_auth.console_sessions (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references app_auth.console_accounts (user_id) on delete restrict,
  token_hash     text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  -- app: waiting for the authenticator code. email: waiting for the email code. open: signed in.
  step           text not null check (step in ('app', 'email', 'open')),
  created_at     timestamptz not null default now(),
  opened_at      timestamptz,
  last_seen_at   timestamptz not null default now(),
  second_step_at timestamptz,
  ended_at       timestamptz,
  ended_reason   text check (ended_reason in ('signed_out', 'idle', 'too_long', 'locked', 'not_finished', 'reset', 'replaced', 'wrong_codes')),
  ip_address     inet,
  device         text check (char_length(device) <= 200),
  -- The session row the product's existing functions check, made only when the console opens.
  session_id     uuid references app_auth.sessions (session_id) on delete set null,
  -- A new set of backup codes waiting for "I have saved these codes".
  staged_codes   text[],
  -- Wrong codes since the last right one. The fifth ends the session, whatever locks exist.
  wrong_codes    int not null default 0,
  check ((ended_at is null) = (ended_reason is null)),
  check ((step = 'open') = (opened_at is not null))
);
create index console_sessions_user_idx on app_auth.console_sessions (user_id) where ended_at is null;
create index console_sessions_session_idx on app_auth.console_sessions (session_id);

create table app_auth.console_codes (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references app_auth.console_accounts (user_id) on delete cascade,
  console_session_id uuid not null references app_auth.console_sessions (id) on delete cascade,
  code_hash          text not null,
  expires_at         timestamptz not null,
  wrong_tries        int not null default 0,
  used_at            timestamptz,
  created_at         timestamptz not null default now()
);
create index console_codes_user_idx on app_auth.console_codes (user_id, created_at desc);
create index console_codes_session_idx on app_auth.console_codes (console_session_id);

create table app_auth.console_backup_codes (
  id        uuid primary key default gen_random_uuid(),
  user_id   uuid not null references app_auth.console_accounts (user_id) on delete cascade,
  code_hash text not null check (code_hash ~ '^[0-9a-f]{64}$'),
  used_at   timestamptz,
  unique (user_id, code_hash)
);

create table app_auth.console_setup_links (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references app_auth.console_accounts (user_id) on delete cascade,
  token_hash    text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at    timestamptz not null,
  -- Start uses the link up: from then on only the browser that pressed it, with a token of its own, goes on.
  started_at    timestamptz,
  setup_hash    text unique check (setup_hash ~ '^[0-9a-f]{64}$'),
  used_at       timestamptz,
  cancelled_at  timestamptz,
  -- What was typed so far; it becomes the account's own only when the person has saved the codes.
  secret_enc    text check (char_length(secret_enc) between 20 and 400),
  password_hash text,
  totp_step     bigint,
  staged_codes  text[],
  created_at    timestamptz not null default now(),
  check ((started_at is null) = (setup_hash is null))
);
create index console_setup_links_user_idx on app_auth.console_setup_links (user_id);

-- One row per failed try, for counting. account_key is the SHA-256 of the typed address, known or not;
-- net is the visitor's address as app.console_net counts it.
create table app_auth.console_failures (
  id          bigint generated always as identity primary key,
  account_key text not null,
  net         text not null,
  created_at  timestamptz not null default now()
);
create index console_failures_account_idx on app_auth.console_failures (account_key, created_at desc);
create index console_failures_ip_idx on app_auth.console_failures (net, created_at desc);

-- Tries the server turned away before the database checked them (over its own limit a minute), counted
-- for each minute and address. The finished minutes go to the activity log, so a flood is one line.
create table app_auth.console_refusals (
  minute     timestamptz not null,
  net        text not null,
  step       text not null check (step in ('first', 'authenticator', 'second_step', 'email_code')),
  ip_address inet,
  tries      int not null default 1,
  primary key (minute, net, step)
);

create table app_auth.console_locks (
  id           uuid primary key default gen_random_uuid(),
  scope        text not null check (scope in ('account', 'ip')),
  key          text not null,
  created_at   timestamptz not null default now(),
  locked_until timestamptz not null
);
create index console_locks_key_idx on app_auth.console_locks (scope, key, locked_until desc);

-- Emails the server still has to send, one row for each person: set-up links, lock notices, "a backup
-- code was used". One that fails is tried again without sending the others twice. The link itself is
-- made by the server at the moment of sending, so it is never kept here.
create table app_auth.console_outbox (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null check (kind in ('setup', 'lock', 'backup_code')),
  user_id    uuid not null references app_auth.console_accounts (user_id) on delete cascade,
  details    jsonb not null default '{}',
  created_at timestamptz not null default now(),
  taken_at   timestamptz,
  tries      int not null default 0,
  sent_at    timestamptz
);
create index console_outbox_waiting_idx on app_auth.console_outbox (created_at) where sent_at is null;
create index console_outbox_user_idx on app_auth.console_outbox (user_id);

do $$
declare t text;
begin
  foreach t in array array['console_accounts', 'console_sessions', 'console_codes', 'console_backup_codes', 'console_setup_links',
                           'console_refusals', 'console_failures', 'console_locks', 'console_outbox'] loop
    execute format('alter table app_auth.%I enable row level security', t);
    execute format('revoke all on app_auth.%I from public, anon, authenticated, service_role', t);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. The activity log (§24.8) is public.platform_activity_log, already append-only. It gets the
--    company an entry is about and the device. The company's own trail is a separate table; the column
--    is not called tenant_id because these rows are Light Blue IT Solutions' record, never the
--    company's: they are not in its download and not removed with it.
-- ---------------------------------------------------------------------------
alter table public.platform_activity_log
  add column about_tenant_id uuid default nullif(current_setting('app.console_tenant', true), '')::uuid
    references public.tenants (id) on delete restrict,
  add column device text default nullif(current_setting('app.console_device', true), '') check (char_length(device) <= 200);
create index platform_activity_log_about_idx on public.platform_activity_log (about_tenant_id);

create function app.log_console(p_user uuid, p_action text, p_device text, p_details jsonb default null, p_about_user uuid default null) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.platform_activity_log (actor_user_id, action, record_type, record_id, new_values, ip_address, device)
  values (p_user, p_action, 'console', p_about_user, p_details, app.request_ip(), left(p_device, 200));
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Failures and the lock (§1.4, §24.4): 5 failures in 10 minutes, per account and per internet
--    address, lock for 30 minutes; every lock emails every Product Admin.
-- ---------------------------------------------------------------------------
-- The part of an address that is counted: an IPv6 visitor owns a whole /64 network, so that is one.
create function app.console_net(p_ip inet) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_ip is null then 'unknown'
              when p_ip << '::ffff:0:0/96' then substring(host(p_ip) from '[0-9.]+$')
              when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::text
              else host(p_ip) end
$$;

create function app.console_locked(p_account_key text, p_ip inet) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app_auth.console_locks l
                 where l.locked_until > now()
                   and ((l.scope = 'account' and l.key = p_account_key) or (l.scope = 'ip' and l.key = app.console_net(p_ip))))
$$;

-- One try at a time per account and per address, so two at the same moment both count.
create function app.console_one_at_a_time(p_account_key text, p_ip inet) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_a bigint := hashtextextended('console:' || p_account_key, 0);
  v_b bigint := hashtextextended('console:' || app.console_net(p_ip), 0);
begin
  perform pg_advisory_xact_lock(least(v_a, v_b));
  perform pg_advisory_xact_lock(greatest(v_a, v_b));
end;
$$;

-- Records one failure. True when it locked something. During a lock a try is written in the log and
-- nothing more: it makes no lock longer.
create function app.console_failed(p_account_key text, p_ip inet, p_user uuid, p_step text, p_device text) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_scope text;
  v_key   text;
  v_since timestamptz;
  v_count int;
  v_any   boolean := false;
begin
  if app.console_locked(p_account_key, p_ip) then
    perform app.log_console(null, 'console.sign_in.failed', p_device, jsonb_build_object('step', p_step, 'during_lock', true), p_user);
    return false;
  end if;
  insert into app_auth.console_failures (account_key, net) values (p_account_key, app.console_net(p_ip));
  delete from app_auth.console_failures where created_at < now() - interval '1 day';
  perform app.log_console(null, 'console.sign_in.failed', p_device, jsonb_build_object('step', p_step), p_user);
  foreach v_scope in array array['account', 'ip'] loop
    v_key := case v_scope when 'account' then p_account_key else app.console_net(p_ip) end;
    -- Failures from before the last lock were already paid for.
    select greatest(now() - interval '10 minutes', coalesce(max(l.created_at), '-infinity')) into v_since
    from app_auth.console_locks l where l.scope = v_scope and l.key = v_key;
    select count(*) into v_count from app_auth.console_failures f
    where f.created_at >= v_since
      and case v_scope when 'account' then f.account_key = p_account_key else f.net = v_key end;
    if v_count >= 5 then
      insert into app_auth.console_locks (scope, key, locked_until) values (v_scope, v_key, now() + interval '30 minutes');
      perform app.log_console(null, 'console.sign_in.locked', p_device, jsonb_build_object('scope', v_scope), p_user);
      v_any := true;
    end if;
  end loop;
  if v_any then
    -- One email for each person, also when this try locked both the account and the address.
    insert into app_auth.console_outbox (kind, user_id, details)
    select 'lock', a.user_id, jsonb_build_object('ip', host(p_ip), 'at', now()) from app_auth.console_accounts a
    join public.platform_admins pa on pa.user_id = a.user_id and pa.is_active;
  end if;
  return v_any;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Sessions
-- ---------------------------------------------------------------------------
create function app.console_end(p_session uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.console_sessions%rowtype;
begin
  update app_auth.console_sessions set ended_at = now(), ended_reason = p_reason, staged_codes = null
  where id = p_session and ended_at is null returning * into v_s;
  if v_s.session_id is not null then
    update app_auth.sessions set revoked_at = now(),
      revoked_reason = case p_reason when 'signed_out' then 'signed_out' when 'locked' then 'locked' when 'wrong_codes' then 'locked' when 'reset' then 'ended_by_admin' else 'idle' end
    where session_id = v_s.session_id and revoked_at is null;
  end if;
end;
$$;

-- The live session of this token at one of these steps, or nothing. Never touches the clock.
create function app.console_live(p_token_hash text, p_steps text[]) returns app_auth.console_sessions
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.console_sessions%rowtype;
begin
  select s.* into v_s from app_auth.console_sessions s
  join app_auth.console_accounts a on a.user_id = s.user_id and a.set_up_at is not null
  join public.platform_admins pa on pa.user_id = s.user_id and pa.is_active and pa.platform_role = 'super_admin'
  where s.token_hash = p_token_hash and s.ended_at is null and s.step = any (p_steps)
    and case when s.step = 'open'
             then s.last_seen_at > now() - interval '30 minutes' and s.opened_at > now() - interval '8 hours'
             else s.created_at > now() - interval '15 minutes' end
  for update of s;
  return v_s;
end;
$$;

-- A wrong code: counted for the lock, and on the session itself, which ends at a lock or at the fifth.
create function app.console_wrong_code(p_session app_auth.console_sessions, p_account_key text, p_ip inet, p_step text, p_device text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_locked boolean := app.console_failed(p_account_key, p_ip, p_session.user_id, p_step, p_device);
  v_wrong  int;
begin
  update app_auth.console_sessions set wrong_codes = wrong_codes + 1 where id = p_session.id returning wrong_codes into v_wrong;
  if not v_locked and v_wrong < 5 then return; end if;
  perform app.console_end(p_session.id, case when v_locked then 'locked' else 'wrong_codes' end);
  if p_session.step = 'open' then
    perform app.log_console(p_session.user_id, 'console.session.ended', p_device, '{"reason": "wrong_codes"}');
  end if;
end;
$$;

create function app.console_new_code(p_session app_auth.console_sessions) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code text := app.auth_new_code();
begin
  -- §1.4: at most 3 codes in 5 minutes for one person.
  if (select count(*) from app_auth.console_codes c where c.user_id = p_session.user_id and c.created_at > now() - interval '5 minutes') >= 3 then
    return jsonb_build_object('outcome', 'wait');
  end if;
  update app_auth.console_codes set used_at = now() where user_id = p_session.user_id and used_at is null;
  insert into app_auth.console_codes (user_id, console_session_id, code_hash, expires_at)
  values (p_session.user_id, p_session.id, extensions.crypt(v_code, extensions.gen_salt('bf', 6)), now() + interval '10 minutes');
  return jsonb_build_object('outcome', 'ok', 'code', v_code,
                            'email', (select a.email from app_auth.console_accounts a where a.user_id = p_session.user_id));
end;
$$;

-- §5.2 for the console, a little stricter: 12 to 72 characters with a letter and a number.
create function app.console_password_ok(p_password text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_password is not null and char_length(p_password) >= 12 and octet_length(p_password) <= 72
     and p_password ~ '[[:alpha:]]' and p_password ~ '[0-9]'
$$;

create function app.console_codes_ok(p_codes jsonb) returns boolean
language sql immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_codes) = 'array' and jsonb_array_length(p_codes) = 10
              then (select count(distinct x) = 10 and bool_and(x ~ '^[0-9a-f]{64}$') from jsonb_array_elements_text(p_codes) x) else false end
$$;

create function app.console_set_codes(p_user uuid, p_codes text[]) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  delete from app_auth.console_backup_codes where user_id = p_user;
  insert into app_auth.console_backup_codes (user_id, code_hash) select p_user, x from unnest(p_codes) x;
end;
$$;

-- Starts a set-up (first time, or after losing every method): everything old stops working now, and
-- the server emails a link. The newest link wins; it lives 24 hours and works once.
create function app.console_start_set_up(p_user uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  r record;
begin
  -- Emails, links, sessions, then the account: the order every other door takes them in.
  update app_auth.console_outbox set sent_at = now() where user_id = p_user and kind = 'setup' and sent_at is null;
  update app_auth.console_setup_links set cancelled_at = now() where user_id = p_user and used_at is null and cancelled_at is null;
  for r in select id from app_auth.console_sessions where user_id = p_user and ended_at is null order by id loop
    perform app.console_end(r.id, 'reset');
  end loop;
  update app_auth.console_accounts set password_hash = null, totp_secret_enc = null, totp_last_step = 0, set_up_at = null, updated_at = now()
  where user_id = p_user;
  delete from app_auth.console_backup_codes where user_id = p_user;
  insert into app_auth.console_outbox (kind, user_id) values ('setup', p_user);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. The server's one door for signing in
-- ---------------------------------------------------------------------------
create function public.console_auth(p_action text, p_token_hash text, p_ip inet, p_device text, p_args jsonb default '{}') returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  c_no     constant jsonb := '{"outcome": "no"}';
  -- A bcrypt value of nothing anyone can type, so an unknown address takes as long as a known one.
  c_dummy  constant text := '$2a$10$abcdefghijklmnopqrstuuGbJ7u6M8bqzJ8rWmYzQ1bJv2b0nJ0eS';
  v_s      app_auth.console_sessions%rowtype;
  v_a      app_auth.console_accounts%rowtype;
  v_l      app_auth.console_setup_links%rowtype;
  v_c      app_auth.console_codes%rowtype;
  v_key    text;
  v_salt   text;
  v_new    text := p_args ->> 'new_hash';
  v_step   bigint;
  v_ok     boolean;
  v_pass   boolean;
  v_prod   boolean;
  v_by     text;
  v_sid    uuid;
  v_out    jsonb;
begin
  perform app.auth_note_visitor_ip(p_ip);

  if p_action = 'sign_in' then
    -- First screen: address, Product ID and password together. All three are always worked out.
    v_key := app.auth_hash_token(lower(btrim(coalesce(p_args ->> 'email', ''))));
    perform app.console_one_at_a_time(v_key, p_ip);
    select a.* into v_a from app_auth.console_accounts a
    join public.platform_admins pa on pa.user_id = a.user_id and pa.is_active and pa.platform_role = 'super_admin'
    where a.email = lower(btrim(coalesce(p_args ->> 'email', ''))) and a.set_up_at is not null;
    v_pass := extensions.crypt(left(coalesce(p_args ->> 'password', ''), 200), coalesce(v_a.password_hash, c_dummy))
              = coalesce(v_a.password_hash, '');
    -- Both sides are hashed again with a fresh random value, so how far a compare got says nothing.
    v_salt := encode(extensions.gen_random_bytes(16), 'hex');
    v_prod := extensions.digest(v_salt || coalesce(p_args ->> 'product_hash', ''), 'sha256')
              = (select extensions.digest(v_salt || app.auth_hash_token(p.product_id), 'sha256') from public.product_identity p);
    if app.console_locked(v_key, p_ip) or v_a.user_id is null or not v_pass or v_prod is not true or v_new is null then
      perform app.console_failed(v_key, p_ip, v_a.user_id, 'first', p_device);
      return c_no;
    end if;
    insert into app_auth.console_sessions (user_id, token_hash, step, ip_address, device)
    values (v_a.user_id, v_new, 'app', p_ip, left(p_device, 200));
    return '{"outcome": "ok"}';
  end if;

  if p_action = 'refused' then
    if p_args ->> 'step' is null or p_args ->> 'step' not in ('first', 'authenticator', 'second_step', 'email_code') then return c_no; end if;
    insert into app_auth.console_refusals as x (minute, net, step, ip_address)
    values (date_trunc('minute', now()), app.console_net(p_ip), p_args ->> 'step', p_ip)
    on conflict (minute, net, step) do update set tries = x.tries + 1;
    return '{"outcome": "ok"}';
  end if;

  if p_action = 'secret' then
    -- For the server alone: the sealed authenticator key, to check the typed code against.
    v_s := app.console_live(p_token_hash, array['app', 'open']);
    if v_s.id is null then return c_no; end if;
    return (select jsonb_build_object('outcome', 'ok', 'secret_enc', a.totp_secret_enc, 'last_step', a.totp_last_step)
            from app_auth.console_accounts a where a.user_id = v_s.user_id);
  end if;

  if p_action in ('second_step', 'email_code', 'resend') then
    -- Always in this order, as the first screen does: the turn, then the session, then the account.
    select app.auth_hash_token(a.email) into v_key from app_auth.console_sessions s
    join app_auth.console_accounts a on a.user_id = s.user_id where s.token_hash = p_token_hash;
    if v_key is null then return c_no; end if;
    perform app.console_one_at_a_time(v_key, p_ip);
    v_s := app.console_live(p_token_hash, case p_action when 'second_step' then array['app', 'open'] else array['email'] end);
    if v_s.id is null then return c_no; end if;
    select * into v_a from app_auth.console_accounts where user_id = v_s.user_id for update;
    -- A lock stops every sign-in still on its way. A session that is already open keeps working.
    if v_s.step <> 'open' and app.console_locked(v_key, p_ip) then
      if p_action <> 'resend' then
        perform app.console_failed(v_key, p_ip, v_s.user_id, case v_s.step when 'app' then 'authenticator' else 'email_code' end, p_device);
      end if;
      perform app.console_end(v_s.id, 'locked');
      return c_no;
    end if;

    if p_action = 'resend' then return app.console_new_code(v_s); end if;

    if p_action = 'second_step' then
      v_step := (p_args ->> 'totp_step')::bigint;
      if v_step is not null and v_step > v_a.totp_last_step then
        update app_auth.console_accounts set totp_last_step = v_step where user_id = v_s.user_id;
        v_by := 'app';
      elsif p_args ->> 'code_hash' is not null then
        update app_auth.console_backup_codes set used_at = now()
        where user_id = v_s.user_id and code_hash = p_args ->> 'code_hash' and used_at is null;
        if found then
          v_by := 'backup_code';
          perform app.log_console(v_s.user_id, 'console.backup_code.used', p_device,
            jsonb_build_object('left', (select count(*) from app_auth.console_backup_codes b where b.user_id = v_s.user_id and b.used_at is null)));
          insert into app_auth.console_outbox (kind, user_id, details)
          values ('backup_code', v_s.user_id, jsonb_build_object('ip', host(p_ip), 'at', now()));
        end if;
      end if;
      if v_by is null then
        perform app.console_wrong_code(v_s, v_key, p_ip, case v_s.step when 'open' then 'second_step' else 'authenticator' end, p_device);
        return c_no;
      end if;
      if v_s.step = 'open' then
        update app_auth.console_sessions set second_step_at = now(), last_seen_at = now(), wrong_codes = 0 where id = v_s.id;
        return '{"outcome": "ok"}';
      end if;
      update app_auth.console_sessions set step = 'email', token_hash = v_new, wrong_codes = 0 where id = v_s.id returning * into v_s;
      v_out := app.console_new_code(v_s);
      return v_out || jsonb_build_object('outcome', 'ok', 'sent', v_out ->> 'outcome' = 'ok');
    end if;

    -- The email code: the newest one, once, 10 minutes, dead after 3 wrong tries.
    select * into v_c from app_auth.console_codes c
    where c.console_session_id = v_s.id and c.used_at is null and c.expires_at > now() and c.wrong_tries < 3
    order by c.created_at desc limit 1 for update;
    v_ok := v_c.id is not null and coalesce(p_args ->> 'code', '') ~ '^[0-9]{6}$'
            and extensions.crypt(p_args ->> 'code', v_c.code_hash) = v_c.code_hash;
    if not v_ok then
      update app_auth.console_codes set wrong_tries = wrong_tries + 1 where id = v_c.id;
      perform app.console_wrong_code(v_s, v_key, p_ip, 'email_code', p_device);
      return c_no;
    end if;
    update app_auth.console_codes set used_at = now() where user_id = v_s.user_id and used_at is null;
    v_sid := gen_random_uuid();
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label, signed_in_by, ends_at)
    values (v_sid, v_s.user_id, 'platform', true, now(), p_ip, left(p_device, 200), 'password', now() + interval '8 hours');
    update app_auth.console_sessions set step = 'open', token_hash = v_new, opened_at = now(), last_seen_at = now(), second_step_at = now(), session_id = v_sid, wrong_codes = 0
    where id = v_s.id;
    perform app.log_console(v_s.user_id, 'console.sign_in.succeeded', p_device);
    return '{"outcome": "ok"}';
  end if;

  if p_action = 'session' then
    v_s := app.console_live(p_token_hash, array['app', 'email', 'open']);
    if v_s.id is null then
      -- Say once why an open session is over, and write it down.
      select s.* into v_s from app_auth.console_sessions s where s.token_hash = p_token_hash and s.ended_at is null and s.step = 'open'
        and (s.last_seen_at <= now() - interval '30 minutes' or s.opened_at <= now() - interval '8 hours') for update;
      if v_s.id is null then return '{"status": "none"}'; end if;
      v_by := case when v_s.last_seen_at <= now() - interval '30 minutes' then 'idle' else 'too_long' end;
      perform app.console_end(v_s.id, v_by);
      perform app.log_console(v_s.user_id, 'console.session.ended', p_device, jsonb_build_object('reason', v_by));
      return jsonb_build_object('status', 'ended', 'reason', v_by);
    end if;
    if v_s.step = 'open' then
      update app_auth.console_sessions set last_seen_at = now() where id = v_s.id;
      update app_auth.sessions set last_seen_at = now() where session_id = v_s.session_id;
    end if;
    return jsonb_build_object('status', v_s.step, 'fresh', coalesce(v_s.second_step_at > now() - interval '5 minutes', false));
  end if;

  if p_action = 'sign_out' then
    v_s := app.console_live(p_token_hash, array['app', 'email', 'open']);
    if v_s.id is not null then
      perform app.console_end(v_s.id, 'signed_out');
      if v_s.step = 'open' then perform app.log_console(v_s.user_id, 'console.sign_out.done', p_device); end if;
    end if;
    return '{"outcome": "ok"}';
  end if;

  -- Set-up by link. It gives nothing away: not whose link it is, not the Product ID.
  if p_action = 'setup_start' then
    if v_new is null or p_args ->> 'secret_enc' is null then return c_no; end if;
    update app_auth.console_setup_links l set started_at = now(), setup_hash = v_new, secret_enc = p_args ->> 'secret_enc'
    where l.token_hash = p_token_hash and l.started_at is null and l.used_at is null and l.cancelled_at is null and l.expires_at > now()
      and exists (select 1 from public.platform_admins pa where pa.user_id = l.user_id and pa.is_active)
    returning * into v_l;
    if v_l.id is null then
      select l.* into v_l from app_auth.console_setup_links l join public.platform_admins pa on pa.user_id = l.user_id and pa.is_active
      where l.token_hash = p_token_hash;
      -- The browser that pressed Start on this very link before simply goes on.
      if v_l.setup_hash = p_args ->> 'held_hash' and v_l.used_at is null and v_l.cancelled_at is null and v_l.expires_at > now() then
        return '{"outcome": "started"}';
      end if;
      if v_l.id is not null then perform app.log_console(null, 'console.setup.refused', p_device, null, v_l.user_id); end if;
      return c_no;
    end if;
    perform app.log_console(null, 'console.setup.started', p_device, null, v_l.user_id);
    return '{"outcome": "ok"}';
  end if;
  if p_action in ('setup_open', 'setup_save', 'setup_finish') then
    select l.* into v_l from app_auth.console_setup_links l
    join public.platform_admins pa on pa.user_id = l.user_id and pa.is_active
    where l.setup_hash = p_token_hash and l.used_at is null and l.cancelled_at is null and l.expires_at > now()
    for update of l;
    if v_l.id is null then return c_no; end if;
    if p_action = 'setup_open' then
      return jsonb_build_object('outcome', 'ok', 'secret_enc', v_l.secret_enc);
    end if;
    if p_action = 'setup_save' then
      if not app.console_password_ok(p_args ->> 'password') then return '{"outcome": "password"}'; end if;
      if p_args ->> 'totp_step' is null or v_l.secret_enc is null then return '{"outcome": "code"}'; end if;
      if not app.console_codes_ok(p_args -> 'codes') then return c_no; end if;
      update app_auth.console_setup_links set password_hash = extensions.crypt(p_args ->> 'password', extensions.gen_salt('bf', 10)),
        totp_step = (p_args ->> 'totp_step')::bigint, staged_codes = array(select jsonb_array_elements_text(p_args -> 'codes'))
      where id = v_l.id;
      return '{"outcome": "ok"}';
    end if;
    if v_l.password_hash is null or v_l.staged_codes is null then return c_no; end if;
    update app_auth.console_accounts set password_hash = v_l.password_hash, totp_secret_enc = v_l.secret_enc, totp_last_step = v_l.totp_step,
      set_up_at = now(), updated_at = now() where user_id = v_l.user_id;
    perform app.console_set_codes(v_l.user_id, v_l.staged_codes);
    update app_auth.console_setup_links set used_at = now(), password_hash = null, secret_enc = null, staged_codes = null where id = v_l.id;
    perform app.log_console(v_l.user_id, 'console.setup.finished', p_device);
    return '{"outcome": "ok"}';
  end if;

  -- A new set of backup codes: shown once, and the old set works until the new one is saved.
  if p_action in ('codes_new', 'codes_saved') then
    v_s := app.console_live(p_token_hash, array['open']);
    if v_s.id is null then return c_no; end if;
    if v_s.second_step_at is null or v_s.second_step_at <= now() - interval '5 minutes' then return '{"outcome": "second_step"}'; end if;
    if p_action = 'codes_new' then
      if not app.console_codes_ok(p_args -> 'codes') then return c_no; end if;
      update app_auth.console_sessions set staged_codes = array(select jsonb_array_elements_text(p_args -> 'codes')), last_seen_at = now() where id = v_s.id;
      return '{"outcome": "ok"}';
    end if;
    if v_s.staged_codes is null then return c_no; end if;
    perform app.console_set_codes(v_s.user_id, v_s.staged_codes);
    update app_auth.console_sessions set staged_codes = null, last_seen_at = now() where id = v_s.id;
    perform app.log_console(v_s.user_id, 'console.backup_codes.replaced', p_device);
    return '{"outcome": "ok"}';
  end if;

  return c_no;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. The emails waiting to be sent. The server takes them, sends them and says how it went.
-- ---------------------------------------------------------------------------
create function public.console_outbox(p_action text, p_id uuid, p_link_hash text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_o   app_auth.console_outbox%rowtype;
  v_out jsonb;
begin
  if p_action = 'take' then
    with done as (delete from app_auth.console_refusals where minute < date_trunc('minute', now()) returning *)
    insert into public.platform_activity_log (action, record_type, new_values, ip_address)
    select 'console.sign_in.failed', 'console', jsonb_build_object('step', d.step, 'tries', d.tries), d.ip_address from done d order by d.minute;
    -- Not handed out again for a minute; given up after 60 tries.
    with due as (
      select o.id from app_auth.console_outbox o
      join public.platform_admins pa on pa.user_id = o.user_id and pa.is_active
      where o.sent_at is null and o.tries < 60 and (o.taken_at is null or o.taken_at < now() - interval '1 minute')
      -- One that has failed before waits behind a new one.
      order by o.tries, o.created_at limit 20 for update of o skip locked
    ), took as (
      update app_auth.console_outbox o set taken_at = now(), tries = o.tries + 1 from due where o.id = due.id returning o.*
    )
    select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'details', t.details, 'to', a.email) order by t.created_at, a.email), '[]')
    into v_out from took t join app_auth.console_accounts a on a.user_id = t.user_id;
    return v_out;
  end if;
  select * into v_o from app_auth.console_outbox where id = p_id and sent_at is null for update;
  if not found then return '{"outcome": "no"}'; end if;
  if p_action = 'link' and v_o.kind = 'setup' then
    -- Its email did arrive, although nobody could say so: the link of an earlier try has been started.
    -- A new link would end that set-up.
    if exists (select 1 from app_auth.console_setup_links l where l.user_id = v_o.user_id and l.started_at is not null and l.cancelled_at is null
                 and l.created_at >= v_o.created_at and l.expires_at > now()) then
      update app_auth.console_outbox set sent_at = now() where id = p_id;
      return '{"outcome": "no"}';
    end if;
    update app_auth.console_setup_links set cancelled_at = now() where user_id = v_o.user_id and used_at is null and cancelled_at is null;
    insert into app_auth.console_setup_links (user_id, token_hash, expires_at) values (v_o.user_id, p_link_hash, now() + interval '24 hours');
    return '{"outcome": "ok"}';
  elsif p_action = 'sent' then
    update app_auth.console_outbox set sent_at = now() where id = p_id;
    if v_o.kind = 'setup' then perform app.log_console(null, 'console.setup.sent', null, null, v_o.user_id); end if;
    return '{"outcome": "ok"}';
  elsif p_action = 'failed' then
    return '{"outcome": "ok"}';
  end if;
  return '{"outcome": "no"}';
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. The owner's reviewed database changes (§24.5). No app role can run these. The address is given
--    when the change is run; it is never written in a file of this repository.
-- ---------------------------------------------------------------------------
create function app.console_add_product_admin(p_name text, p_email text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user  uuid := gen_random_uuid();
  v_email text := lower(btrim(p_email));
begin
  if exists (select 1 from app_auth.console_accounts where email = v_email) then
    raise exception 'This address already belongs to a Product Admin.' using errcode = '23505';
  end if;
  -- A hidden address, no password, blocked for good in Supabase Auth: this person signs in only at the console.
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, confirmation_token, recovery_token,
                          email_change_token_new, email_change, raw_app_meta_data, raw_user_meta_data, banned_until, created_at, updated_at)
  values (v_user, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'p.' || replace(gen_random_uuid()::text, '-', '') || '@login.homedesk.invalid', '', '', '', '', '',
          '{"provider": "email", "providers": ["email"]}', '{}', now() + interval '100 years', now(), now());
  insert into public.platform_admins (user_id, full_name, platform_role) values (v_user, btrim(p_name), 'super_admin');
  insert into app_auth.console_accounts (user_id, email) values (v_user, v_email);
  perform app.console_start_set_up(v_user);
  perform app.log_console(null, 'console.admin.added', null, '{"by": "database change"}', v_user);
end;
$$;

create function app.console_reset_product_admin(p_email text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  select a.user_id into v_user from app_auth.console_accounts a join public.platform_admins pa on pa.user_id = a.user_id and pa.is_active
  where a.email = lower(btrim(p_email));
  if v_user is null then raise exception 'No active Product Admin has this address.' using errcode = '22023'; end if;
  perform app.console_start_set_up(v_user);
  perform app.log_console(null, 'console.admin.reset', null, '{"by": "database change"}', v_user);
end;
$$;

create function app.console_remove_product_admin(p_email text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  select a.user_id into v_user from app_auth.console_accounts a where a.email = lower(btrim(p_email));
  if v_user is null then raise exception 'No Product Admin has this address.' using errcode = '22023'; end if;
  perform app.console_start_set_up(v_user);
  update app_auth.console_outbox set sent_at = now() where user_id = v_user and sent_at is null;
  update public.platform_admins set is_active = false, deactivated_at = now(), updated_at = now() where user_id = v_user and is_active;
  perform app.log_console(null, 'console.admin.removed', null, '{"by": "database change"}', v_user);
end;
$$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
           where (n.nspname = 'app' and (p.proname like 'console\_%' or p.proname = 'log_console'))
              or (n.nspname = 'public' and p.proname in ('console_auth', 'console_outbox')) loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f.sig);
    if f.nspname = 'public' then execute format('grant execute on function %s to service_role', f.sig); end if;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. The old /platform page has no say over a Product Admin (§24.5): only the changes above do.
--    As in 20261202500100, plus that one check.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.platform_user_action(p_session_id uuid, p_ip inet, p_action text, p_target uuid, p_values jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_me        uuid;
  v_pa        public.platform_admins%rowtype;
  v_username  text;
  v_email     text;
  v_name      text;
  v_role      text;
  v_token     text;
begin
  v_me := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can manage platform users.' using errcode = '42501';
  end if;
  if p_target is null then
    return jsonb_build_object('outcome', 'invalid');
  end if;

  if p_action = 'add' then
    v_name := btrim(p_values ->> 'full_name');
    v_username := app.auth_normalise_username(p_values ->> 'username');
    v_email := lower(btrim(p_values ->> 'email'));
    v_role := p_values ->> 'role';
    if v_name is null or char_length(v_name) not between 2 and 120
       or v_role is null or v_role not in ('super_admin', 'support')
       or v_email is null or char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if v_username is null or not app.username_is_valid(v_username) then
      return jsonb_build_object('outcome', 'username_format');
    end if;
    -- Usernames are unique across all of HomeDesk (staff and platform).
    if exists (select 1 from public.staff_profiles sp where sp.username = v_username)
       or exists (select 1 from app_auth.platform_logins pl where pl.username = v_username) then
      return jsonb_build_object('outcome', 'username_taken');
    end if;
    -- The sign-in must be brand new: no staff member, platform user or password uses it yet, and it
    -- carries a HomeDesk hidden platform address.
    if not exists (select 1 from auth.users u where u.id = p_target
                   and u.email ~ '^p\.[0-9a-f]{32}@login\.homedesk\.invalid$')
       or exists (select 1 from public.staff_profiles sp where sp.user_id = p_target)
       or exists (select 1 from public.platform_admins pa where pa.user_id = p_target)
       or exists (select 1 from app_auth.credentials c where c.user_id = p_target) then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    insert into public.platform_admins (user_id, full_name, platform_role, created_by_user_id)
    values (p_target, v_name, v_role, v_me);
    insert into app_auth.platform_logins (user_id, username, email) values (p_target, v_username, v_email);
    insert into app_auth.credentials (user_id, login_email)
    values (p_target, (select u.email from auth.users u where u.id = p_target));
    v_token := app.p4_issue_platform_link(p_target);
    perform app.log_platform_activity('platform.platform_user.added', 'platform_admins', p_target, null,
                                      jsonb_build_object('full_name', v_name, 'username', v_username, 'role', v_role));
    return jsonb_build_object('outcome', 'ok', 'token', v_token);
  end if;

  -- Serialise changes that could leave no active Super admin (two people switching each other off):
  -- every active Super admin row is locked first, always in the same order, then the target.
  perform 1 from public.platform_admins where is_active and platform_role = 'super_admin'
  order by user_id for update;
  -- The caller may have been switched off by someone else while this call waited.
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can manage platform users.' using errcode = '42501';
  end if;
  select * into v_pa from public.platform_admins where user_id = p_target for update;
  if not found or exists (select 1 from app_auth.console_accounts c where c.user_id = p_target) then
    return jsonb_build_object('outcome', 'not_found');
  end if;

  if p_action = 'set_role' then
    v_role := p_values ->> 'role';
    if v_role is null or v_role not in ('super_admin', 'support') then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if p_target = v_me then
      return jsonb_build_object('outcome', 'self');
    end if;
    if v_role = v_pa.platform_role then
      return jsonb_build_object('outcome', 'ok');
    end if;
    if v_pa.platform_role = 'super_admin' and v_pa.is_active
       and (select count(*) from public.platform_admins where is_active and platform_role = 'super_admin') <= 1 then
      return jsonb_build_object('outcome', 'last_super_admin');
    end if;
    update public.platform_admins set platform_role = v_role, updated_at = now() where user_id = p_target;
    perform app.auth_revoke_sessions(p_target, 'signed_out_everywhere');
    perform app.log_platform_activity('platform.platform_user.role_changed', 'platform_admins', p_target,
                                      jsonb_build_object('role', v_pa.platform_role), jsonb_build_object('role', v_role));
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'deactivate' then
    if p_target = v_me then
      return jsonb_build_object('outcome', 'self');
    end if;
    if not v_pa.is_active then
      return jsonb_build_object('outcome', 'ok');
    end if;
    if v_pa.platform_role = 'super_admin'
       and (select count(*) from public.platform_admins where is_active and platform_role = 'super_admin') <= 1 then
      return jsonb_build_object('outcome', 'last_super_admin');
    end if;
    update public.platform_admins set is_active = false, deactivated_at = now(), updated_at = now()
    where user_id = p_target;
    update app_auth.platform_links set cancelled_at = now()
    where user_id = p_target and used_at is null and cancelled_at is null;
    perform app.auth_revoke_sessions(p_target, 'disabled');
    perform app.log_platform_activity('platform.platform_user.deactivated', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'reactivate' then
    if v_pa.is_active then
      return jsonb_build_object('outcome', 'ok');
    end if;
    update public.platform_admins set is_active = true, deactivated_at = null, updated_at = now()
    where user_id = p_target;
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = p_target;
    update app_auth.platform_logins set locked_at = null, updated_at = now() where user_id = p_target;
    perform app.log_platform_activity('platform.platform_user.reactivated', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'new_link' then
    if not v_pa.is_active then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    v_token := app.p4_issue_platform_link(p_target);
    perform app.log_platform_activity('platform.platform_user.link_issued', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok', 'token', v_token);
  end if;

  return jsonb_build_object('outcome', 'invalid');
end;
$$;
