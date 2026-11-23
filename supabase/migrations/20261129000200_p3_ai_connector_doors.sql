-- AI connector 3/3: the server-only steps of connecting an AI assistant, and the reads and actions
-- behind the Settings screen (DL-1003, DL-1007 to DL-1010). Tier C: login and permissions.
--
-- Every public.ai_* function below is for HomeDesk's own server only (service role), except
-- ai_connections() and my_ai_connector(), which a signed-in person calls about themselves.

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

create or replace function app.ai_fail(p_key text, p_message text, p_code text default '42501')
returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception '%', p_message using errcode = p_code, hint = p_key;
end;
$$;

-- A redirect address an assistant may register: https anywhere, or plain http only to this
-- computer (desktop assistants). No fragments, no spaces, at most 500 characters.
create or replace function app.ai_redirect_ok(p_uri text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_uri is not null and char_length(p_uri) <= 500 and position('#' in p_uri) = 0
     and (p_uri ~ '^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^[:space:]]*)?$'
          or p_uri ~ '^http://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]{1,5})?(/[^[:space:]]*)?$')
$$;

-- The PKCE check (S256): the assistant proves it is the one that started the sign-in.
create or replace function app.ai_pkce_s256(p_verifier text) returns text
language sql immutable
set search_path = ''
as $$
  select rtrim(translate(encode(extensions.digest(p_verifier, 'sha256'), 'base64'), '+/', '-_'), '=')
$$;

-- Stores a fresh access and refresh token pair for a connection (hashes only).
create or replace function app.ai_store_tokens(
  p_grant_id uuid, p_access_token text, p_access_sealed text, p_access_expires_at timestamptz,
  p_refresh_token text, p_refresh_sealed text
) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if coalesce(p_access_token, '') !~ '^[A-Za-z0-9_-]{43}$'
     or coalesce(p_refresh_token, '') !~ '^[A-Za-z0-9_-]{43}$'
     or p_access_token = p_refresh_token then
    perform app.ai_fail('value_invalid', 'Tokens are not valid.', '22023');
  end if;
  insert into app_auth.ai_tokens (token_hash, grant_id, kind, sealed, expires_at) values
    (app.auth_hash_token(p_access_token), p_grant_id, 'access', p_access_sealed,
     least(p_access_expires_at, now() + interval '65 minutes')),
    (app.auth_hash_token(p_refresh_token), p_grant_id, 'refresh', p_refresh_sealed,
     now() + interval '30 days');
end;
$$;

-- A connection that can still be used: activated, not revoked, its session not ended, and the
-- person may still connect (company switch on, role permission, account active).
create or replace function app.ai_grant_live(p_grant_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from app_auth.ai_grants g
    join app_auth.sessions s on s.session_id = g.session_id
    where g.id = p_grant_id and g.revoked_at is null and s.revoked_at is null and s.is_ai_connector
      and app.ai_staff_may_connect(g.tenant_id, g.staff_id)
  )
$$;

-- ---------------------------------------------------------------------------
-- 1. Registration (no sign-in needed; grants nothing by itself)
-- ---------------------------------------------------------------------------

create or replace function public.ai_register_client(p_name text, p_redirect_uris text[], p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_name text := left(btrim(regexp_replace(coalesce(p_name, ''), '[[:cntrl:]]', '', 'g')), 100);
  v_id   text;
  v_uri  text;
begin
  if p_redirect_uris is null or cardinality(p_redirect_uris) not between 1 and 5 then
    return jsonb_build_object('outcome', 'invalid_redirect_uri');
  end if;
  foreach v_uri in array p_redirect_uris loop
    if not app.ai_redirect_ok(v_uri) then
      return jsonb_build_object('outcome', 'invalid_redirect_uri');
    end if;
  end loop;
  -- Claude and ChatGPT register from their own shared servers, so a per-address limit alone would
  -- let one busy company block every other (review S2). Per hour: 200 from one address, 100 with one
  -- name, 1,000 in all.
  if (p_ip is not null and (select count(*) from app_auth.ai_clients c
                            where c.created_ip = p_ip and c.created_at > now() - interval '1 hour') >= 200)
     or (select count(*) from app_auth.ai_clients c
         where c.client_name = coalesce(nullif(v_name, ''), 'AI assistant')
           and c.created_at > now() - interval '1 hour') >= 100
     or (select count(*) from app_auth.ai_clients c where c.created_at > now() - interval '1 hour') >= 1000 then
    return jsonb_build_object('outcome', 'too_many');
  end if;
  v_id := 'hdc_' || left(app.auth_new_token(), 32);
  insert into app_auth.ai_clients (client_id, client_name, redirect_uris, created_ip)
  values (v_id, coalesce(nullif(v_name, ''), 'AI assistant'), p_redirect_uris, p_ip);
  return jsonb_build_object('outcome', 'ok', 'client_id', v_id,
                            'client_name', coalesce(nullif(v_name, ''), 'AI assistant'));
end;
$$;

create or replace function public.ai_client(p_client_id text) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('client_id', c.client_id, 'client_name', c.client_name,
                            'redirect_uris', to_jsonb(c.redirect_uris))
  from app_auth.ai_clients c where c.client_id = p_client_id
$$;

-- ---------------------------------------------------------------------------
-- 2. The person taps Allow (acts as their live browser session)
-- ---------------------------------------------------------------------------

create or replace function public.ai_authorize(
  p_session_id uuid, p_ip inet, p_client_id text, p_redirect_uri text, p_code_challenge text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user  uuid;
  v_staff uuid := null;
  v_tenant uuid;
  v_code  text;
begin
  v_user := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.session_is_ai_connector() then
    perform app.ai_fail('not_allowed', 'An AI assistant cannot connect another one.');
  end if;
  v_staff := app.current_staff_id();
  v_tenant := app.current_tenant_id();
  if v_staff is null then
    perform app.ai_fail('staff_only', 'Only company staff can connect an AI assistant.');
  end if;
  if not exists (select 1 from public.tenant_settings ts where ts.tenant_id = v_tenant and ts.is_ai_connector_on) then
    perform app.ai_fail('connector_off', 'The AI connector is turned off for this company.');
  end if;
  if not app.ai_staff_may_connect(v_tenant, v_staff) then
    perform app.ai_fail('not_allowed', 'This role may not connect an AI assistant.');
  end if;
  if not exists (select 1 from app_auth.ai_clients c
                 where c.client_id = p_client_id and p_redirect_uri = any (c.redirect_uris)) then
    perform app.ai_fail('client_invalid', 'Unknown AI assistant or return address.', '22023');
  end if;
  if coalesce(p_code_challenge, '') !~ '^[A-Za-z0-9_-]{43}$' then
    perform app.ai_fail('value_invalid', 'The sign-in request is not valid.', '22023');
  end if;
  v_code := app.auth_new_token();
  insert into app_auth.ai_auth_codes (code_hash, client_id, tenant_id, staff_id, user_id, redirect_uri,
                                      code_challenge, expires_at)
  values (app.auth_hash_token(v_code), p_client_id, v_tenant, v_staff, v_user, p_redirect_uri,
          p_code_challenge, now() + interval '5 minutes');
  return jsonb_build_object('code', v_code);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The assistant exchanges the code (server to server)
-- ---------------------------------------------------------------------------

-- Checks the code, the assistant, the return address and the PKCE proof, uses the code up, and
-- starts a (not yet live) connection. The server then makes the assistant's own sign-in and
-- calls ai_activate_grant.
create or replace function public.ai_redeem_code(
  p_code text, p_client_id text, p_redirect_uri text, p_code_verifier text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code  app_auth.ai_auth_codes;
  v_grant uuid;
  v_name  text;
begin
  select * into v_code from app_auth.ai_auth_codes c
  where c.code_hash = app.auth_hash_token(p_code)
  for update;
  if v_code.id is null then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  -- A code used twice has probably leaked: the connection made with it ends too (review S6).
  if v_code.used_at is not null then
    if v_code.grant_id is not null then
      perform app.ai_revoke_grant(v_code.grant_id, 'code_reused');
    end if;
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  if v_code.expires_at <= now() then
    update app_auth.ai_auth_codes set used_at = now() where id = v_code.id;
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  -- Any wrong detail uses the code up, so it cannot be tried again.
  update app_auth.ai_auth_codes set used_at = now() where id = v_code.id;
  if v_code.client_id is distinct from p_client_id or v_code.redirect_uri is distinct from p_redirect_uri
     or coalesce(p_code_verifier, '') !~ '^[A-Za-z0-9._~-]{43,128}$'
     or app.ai_pkce_s256(p_code_verifier) is distinct from v_code.code_challenge then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  if not app.ai_staff_may_connect(v_code.tenant_id, v_code.staff_id) then
    return jsonb_build_object('outcome', 'access_denied');
  end if;
  select c.client_name into v_name from app_auth.ai_clients c where c.client_id = v_code.client_id;
  insert into app_auth.ai_grants (tenant_id, staff_id, user_id, client_id, client_name, redirect_host)
  values (v_code.tenant_id, v_code.staff_id, v_code.user_id, v_code.client_id, v_name,
          lower(substring(v_code.redirect_uri from '^[A-Za-z]+://([^/?#]+)')))
  returning id into v_grant;
  update app_auth.ai_auth_codes set grant_id = v_grant where id = v_code.id;
  return jsonb_build_object('outcome', 'ok', 'grant_id', v_grant, 'user_id', v_code.user_id,
                            'login_email', app.auth_login_email(v_code.user_id));
end;
$$;

-- Makes the connection live: registers the assistant's own HomeDesk session (from the Supabase
-- sign-in the server just made for it) and stores the first token pair. Within 5 minutes of the code.
create or replace function public.ai_activate_grant(
  p_grant_id uuid, p_session_id uuid, p_ip inet,
  p_access_token text, p_access_sealed text, p_access_expires_at timestamptz,
  p_refresh_token text, p_refresh_sealed text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_grant app_auth.ai_grants;
begin
  select * into v_grant from app_auth.ai_grants g where g.id = p_grant_id for update;
  if v_grant.id is null or v_grant.session_id is not null or v_grant.revoked_at is not null
     or v_grant.created_at < now() - interval '5 minutes'
     or not app.ai_staff_may_connect(v_grant.tenant_id, v_grant.staff_id) then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  -- The Supabase sign-in must belong to this person and must not be registered already.
  if not exists (select 1 from auth.sessions a where a.id = p_session_id and a.user_id = v_grant.user_id)
     or exists (select 1 from app_auth.sessions s where s.session_id = p_session_id) then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code,
                                 ip_address, device_label, is_ai_connector)
  values (p_session_id, v_grant.user_id, 'staff', v_grant.tenant_id, v_grant.staff_id, false,
          p_ip, left('AI: ' || v_grant.client_name, 200), true);
  update app_auth.ai_grants set session_id = p_session_id, last_used_at = now() where id = v_grant.id;
  perform app.ai_store_tokens(v_grant.id, p_access_token, p_access_sealed, p_access_expires_at,
                              p_refresh_token, p_refresh_sealed);
  -- "Connected" in the activity log, as the person, marked via AI connector.
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  perform app.log_activity(v_grant.tenant_id, 'access.ai_connection.connected', 'ai_connection',
                           v_grant.id, null, null,
                           jsonb_build_object('ai_name', v_grant.client_name,
                                              'returns_to', v_grant.redirect_host));
  return jsonb_build_object('outcome', 'ok');
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Every tool call: check the access token, count the call, keep the session awake
-- ---------------------------------------------------------------------------

-- p_calls: the tool calls in this request (a batch counts each one); p_changes: how many of them
-- change something. 60 calls and 10 changes a minute per connection (DL-1008, review S1 and S4).
create or replace function public.ai_use_token(
  p_access_token text, p_ip inet, p_calls integer default 1, p_changes integer default 0
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tok    app_auth.ai_tokens;
  v_grant  app_auth.ai_grants;
  v_calls   integer;
  v_changes integer;
begin
  if p_calls is null or p_calls not between 1 and 20 or p_changes is null
     or p_changes not between 0 and p_calls then
    return jsonb_build_object('outcome', 'invalid_request');
  end if;
  if coalesce(p_access_token, '') !~ '^[A-Za-z0-9_-]{43}$' then
    return jsonb_build_object('outcome', 'invalid_token');
  end if;
  select * into v_tok from app_auth.ai_tokens t
  where t.token_hash = app.auth_hash_token(p_access_token) and t.kind = 'access';
  if v_tok.token_hash is null or v_tok.expires_at <= now() or not app.ai_grant_live(v_tok.grant_id) then
    return jsonb_build_object('outcome', 'invalid_token');
  end if;
  select * into v_grant from app_auth.ai_grants g where g.id = v_tok.grant_id;

  -- 60 calls and 10 changes a minute per connection.
  insert into app_auth.ai_call_counts as cc (grant_id, minute_start, calls, changes)
  values (v_grant.id, date_trunc('minute', now()), p_calls, p_changes)
  on conflict (grant_id, minute_start) do update
    set calls = cc.calls + excluded.calls, changes = cc.changes + excluded.changes
  returning cc.calls, cc.changes into v_calls, v_changes;
  if v_calls > 60 or v_changes > 10 then
    return jsonb_build_object('outcome', 'rate_limited');
  end if;

  -- An AI session stays awake while its assistant uses it (the idle sign-out is for screens).
  update app_auth.sessions set last_seen_at = now(), ip_address = coalesce(p_ip, ip_address)
  where session_id = v_grant.session_id;
  update app_auth.ai_grants set last_used_at = now() where id = v_grant.id;
  return jsonb_build_object('outcome', 'ok', 'session_id', v_grant.session_id,
                            'sealed', v_tok.sealed, 'grant_id', v_grant.id);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Refresh (rotation with reuse detection) and revocation
-- ---------------------------------------------------------------------------

create or replace function public.ai_begin_refresh(p_refresh_token text, p_client_id text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tok   app_auth.ai_tokens;
  v_grant app_auth.ai_grants;
begin
  if coalesce(p_refresh_token, '') !~ '^[A-Za-z0-9_-]{43}$' then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  select * into v_tok from app_auth.ai_tokens t
  where t.token_hash = app.auth_hash_token(p_refresh_token) and t.kind = 'refresh'
  for update;
  if v_tok.token_hash is null then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  select * into v_grant from app_auth.ai_grants g where g.id = v_tok.grant_id;
  if v_grant.client_id is distinct from p_client_id then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  if v_tok.used_at is not null then
    -- A refresh token used twice means it may have been copied: end the connection (a repeat
    -- within 30 seconds is a retry by the assistant itself and is only refused).
    if v_tok.used_at < now() - interval '30 seconds' then
      perform app.ai_revoke_grant(v_grant.id, 'refresh_reused');
    end if;
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  if v_tok.expires_at <= now() or not app.ai_grant_live(v_grant.id) then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  update app_auth.ai_tokens set used_at = now() where token_hash = v_tok.token_hash;
  return jsonb_build_object('outcome', 'ok', 'grant_id', v_grant.id, 'sealed', v_tok.sealed,
                            'session_id', v_grant.session_id);
end;
$$;

-- When the server could not renew the Supabase sign-in, the refresh token is given back once.
create or replace function public.ai_undo_refresh(p_refresh_token text) returns void
language sql volatile security definer
set search_path = ''
as $$
  update app_auth.ai_tokens set used_at = null
  where token_hash = app.auth_hash_token(p_refresh_token) and kind = 'refresh'
    and used_at > now() - interval '2 minutes'
$$;

create or replace function public.ai_finish_refresh(
  p_grant_id uuid, p_access_token text, p_access_sealed text, p_access_expires_at timestamptz,
  p_refresh_token text, p_refresh_sealed text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if not app.ai_grant_live(p_grant_id) then
    return jsonb_build_object('outcome', 'invalid_grant');
  end if;
  perform app.ai_store_tokens(p_grant_id, p_access_token, p_access_sealed, p_access_expires_at,
                              p_refresh_token, p_refresh_sealed);
  return jsonb_build_object('outcome', 'ok');
end;
$$;

-- Standard token revocation: the assistant (or anyone holding the token) ends the connection.
-- Returns the session to end in Supabase Auth too, or null.
create or replace function public.ai_revoke_token(p_token text) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_grant app_auth.ai_grants;
begin
  select g.* into v_grant from app_auth.ai_tokens t join app_auth.ai_grants g on g.id = t.grant_id
  where t.token_hash = app.auth_hash_token(p_token);
  if v_grant.id is null or v_grant.revoked_at is not null then
    return null;
  end if;
  perform app.ai_revoke_grant(v_grant.id, 'disconnected');
  return v_grant.session_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. For the Settings screen (signed-in people, about themselves)
-- ---------------------------------------------------------------------------

create or replace function public.my_ai_connector() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_staff_id() is null or app.session_is_ai_connector() then null
  else jsonb_build_object(
    'is_on', coalesce((select ts.is_ai_connector_on from public.tenant_settings ts
                       where ts.tenant_id = app.current_tenant_id()), false),
    'may_connect', app.ai_staff_may_connect(app.current_tenant_id(), app.current_staff_id()),
    'has_permission', app.is_owner() or exists (
       select 1 from public.staff_profiles sp
       join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
       join public.role_permissions rp on rp.role_id = r.id and rp.tenant_id = sp.tenant_id
       where sp.id = app.current_staff_id() and rp.permission_key = 'access.use_ai_connector' and rp.is_granted),
    'is_owner', app.is_owner())
  end
$$;

comment on function public.my_ai_connector() is
  'The signed-in person''s AI connector state: company switch, whether they may connect, whether they are the Owner.';

-- Live connections: the person's own; the Owner sees every connection of the company.
create or replace function public.ai_connections() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.current_staff_id() is null or app.session_is_ai_connector() then '[]'::jsonb
  else coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', g.id, 'ai_name', g.client_name, 'returns_to', g.redirect_host,
             'staff_name', sp.full_name,
             'is_mine', g.staff_id = app.current_staff_id(),
             'connected_at', g.created_at, 'last_used_at', g.last_used_at)
           order by g.created_at desc)
    from app_auth.ai_grants g
    join app_auth.sessions s on s.session_id = g.session_id
    join public.staff_profiles sp on sp.id = g.staff_id and sp.tenant_id = g.tenant_id
    where g.tenant_id = app.current_tenant_id()
      and g.revoked_at is null and s.revoked_at is null
      and (g.staff_id = app.current_staff_id() or app.is_owner())
  ), '[]'::jsonb)
  end
$$;

comment on function public.ai_connections() is
  'Connected AI assistants: the signed-in person''s own, or every one of the company for the Owner.';

-- The Settings screen's changes, through one server-only door as the person (same design as
-- access_action): the company switch (Owner) and Disconnect (own, or any for the Owner).
create or replace function public.ai_connector_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v       jsonb := coalesce(p_args, '{}'::jsonb);
  v_grant app_auth.ai_grants;
  v_me    uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.session_is_ai_connector() then
    perform app.ai_fail('not_allowed', 'An AI assistant cannot change the AI connector.');
  end if;
  v_me := app.current_staff_id();
  if v_me is null then
    perform app.ai_fail('not_allowed', 'Only company staff can do this.');
  end if;
  case p_action
    when 'set_on' then
      if not app.is_owner() then
        perform app.ai_fail('not_allowed', 'Only the Owner can turn the AI connector on or off.');
      end if;
      if jsonb_typeof(v -> 'on') is distinct from 'boolean' then
        perform app.ai_fail('value_invalid', 'On or off is missing.', '22023');
      end if;
      update public.tenant_settings set is_ai_connector_on = (v ->> 'on')::boolean
      where tenant_id = app.current_tenant_id();
    when 'disconnect' then
      select * into v_grant from app_auth.ai_grants g
      where g.id = nullif(v ->> 'grant_id', '')::uuid and g.tenant_id = app.current_tenant_id();
      if v_grant.id is null or (v_grant.staff_id <> v_me and not app.is_owner()) then
        perform app.ai_fail('not_found', 'That connection was not found.', '22023');
      end if;
      if v_grant.revoked_at is null then
        perform app.ai_revoke_grant(v_grant.id, 'disconnected', v_me);
        perform app.log_activity(v_grant.tenant_id, 'access.ai_connection.disconnected', 'ai_connection',
                                 v_grant.id, null, null,
                                 jsonb_build_object('ai_name', v_grant.client_name, 'staff_id', v_grant.staff_id,
                                                    'returns_to', v_grant.redirect_host));
      end if;
    else
      perform app.ai_fail('value_invalid', 'Unknown AI connector action.', '22023');
  end case;
  return jsonb_build_object('ok', true);
exception
  when invalid_text_representation then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.ai_fail(text, text, text), app.ai_redirect_ok(text), app.ai_pkce_s256(text),
  app.ai_store_tokens(uuid, text, text, timestamptz, text, text), app.ai_grant_live(uuid)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function
  public.ai_register_client(text, text[], inet), public.ai_client(text),
  public.ai_authorize(uuid, inet, text, text, text), public.ai_redeem_code(text, text, text, text),
  public.ai_activate_grant(uuid, uuid, inet, text, text, timestamptz, text, text),
  public.ai_use_token(text, inet, integer, integer), public.ai_begin_refresh(text, text), public.ai_undo_refresh(text),
  public.ai_finish_refresh(uuid, text, text, timestamptz, text, text), public.ai_revoke_token(text),
  public.ai_connector_action(uuid, inet, text, jsonb)
from public, anon, authenticated;
grant execute on function
  public.ai_register_client(text, text[], inet), public.ai_client(text),
  public.ai_authorize(uuid, inet, text, text, text), public.ai_redeem_code(text, text, text, text),
  public.ai_activate_grant(uuid, uuid, inet, text, text, timestamptz, text, text),
  public.ai_use_token(text, inet, integer, integer), public.ai_begin_refresh(text, text), public.ai_undo_refresh(text),
  public.ai_finish_refresh(uuid, text, text, timestamptz, text, text), public.ai_revoke_token(text),
  public.ai_connector_action(uuid, inet, text, jsonb)
to service_role;

revoke execute on function public.my_ai_connector(), public.ai_connections() from public, anon;
grant execute on function public.my_ai_connector(), public.ai_connections() to authenticated, service_role;
