-- AI connector 1/3: the company switch, the role permission, and the sign-in records of AI
-- assistants (DL-1000 to DL-1012). Tier C: login and permissions, tenant separation.
--
-- What this is: one web link (the "connector link", <site>/api/mcp) that a person pastes into an AI
-- assistant that supports MCP connectors (Claude, ChatGPT and others). The assistant opens the
-- HomeDesk sign-in page, the person signs in as themselves and taps Allow, and from then on the
-- assistant can do only what that person may do in HomeDesk, through a fixed, short list of tools.
--
-- Design:
--   * Each connected assistant gets its OWN HomeDesk session (app_auth.sessions, marked
--     is_ai_connector), separate from the person's browser. Every existing check therefore applies
--     unchanged: row level security reads the person's live session, and every change goes
--     through the same server doors (jobs_action and so on) that act as that session.
--   * The assistant never holds a Supabase key or a Supabase sign-in token. It holds HomeDesk's own
--     random tokens; only their hashes are stored here. The Supabase session behind it is kept
--     sealed (encrypted) with a key that only the assistant's own token can unlock (DL-1003).
--   * An AI session may use only a short allow-list of permissions, enforced in the database by
--     app.permission_scope (DL-1005): no money, no cancelling, no settings, no staff, no deletes,
--     even for the Owner and even if the server had a bug.
--   * Every change an assistant makes is marked "via AI connector" in the activity log (DL-1006).
--   * The Owner turns the connector on for the company (off by default); each role must also be
--     given "Connect an AI assistant" (no built-in role has it; the Owner always does).
--     Turning the company switch off disconnects every assistant at once (DL-1001, DL-1002).

-- ---------------------------------------------------------------------------
-- 1. Company switch and role permission
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_ai_connector_on boolean not null default false;

comment on column public.tenant_settings.is_ai_connector_on is
  'AI connector for the company (Owner only). Off by default; turning it off disconnects every connected AI assistant.';

insert into public.permission_keys (key, module, sort_order) values
  ('access.use_ai_connector', 'access', 340)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- 2. AI sessions
-- ---------------------------------------------------------------------------

alter table app_auth.sessions
  add column is_ai_connector boolean not null default false;

alter table app_auth.sessions drop constraint sessions_revoked_reason_check;
alter table app_auth.sessions add constraint sessions_revoked_reason_check check (revoked_reason in (
  'signed_out', 'idle', 'signed_out_everywhere', 'disabled', 'locked', 'password_changed',
  'too_many_code_tries', 'ai_disconnected'));

-- An AI session is always a staff member's (never a super admin's) and never waits for a code.
alter table app_auth.sessions add constraint sessions_ai_is_staff
  check (not is_ai_connector or (kind = 'staff' and not needs_code));

comment on column app_auth.sessions.is_ai_connector is
  'True for the session of a connected AI assistant (DL-1000). Such a session may use only the AI allow-list of permissions.';

-- ---------------------------------------------------------------------------
-- 3. Registered AI assistants (OAuth dynamic client registration, as the MCP standard requires)
-- ---------------------------------------------------------------------------

create table app_auth.ai_clients (
  client_id      text primary key check (client_id ~ '^hdc_[A-Za-z0-9_-]{20,64}$'),
  -- The name the assistant gave itself. Not trusted: the Allow screen says "calls itself".
  client_name    text not null check (char_length(client_name) between 1 and 100),
  redirect_uris  text[] not null check (cardinality(redirect_uris) between 1 and 5),
  created_ip     inet,
  created_at     timestamptz not null default now()
);

create index ai_clients_created_ip_idx on app_auth.ai_clients (created_ip, created_at);
create index ai_clients_created_at_idx on app_auth.ai_clients (created_at);
create index ai_clients_name_idx on app_auth.ai_clients (client_name, created_at);

comment on table app_auth.ai_clients is
  'AI assistants that registered themselves (public clients, no secret). Registration alone grants nothing.';

-- ---------------------------------------------------------------------------
-- 4. Connections ("grants"): one per assistant a person allowed
-- ---------------------------------------------------------------------------

create table app_auth.ai_grants (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  staff_id          uuid not null,
  user_id           uuid not null references auth.users (id) on delete restrict,
  client_id         text not null references app_auth.ai_clients (client_id) on delete restrict,
  client_name       text not null check (char_length(client_name) between 1 and 100),
  -- Where the assistant's sign-in returned (for example claude.ai): shown beside the self-chosen
  -- name in Settings and the activity log (review S3).
  redirect_host     text not null check (char_length(redirect_host) between 1 and 255),
  -- Set when the assistant first exchanges its code; until then the connection is not live.
  session_id        uuid unique references app_auth.sessions (session_id) on delete restrict,
  created_at        timestamptz not null default now(),
  last_used_at      timestamptz,
  revoked_at        timestamptz,
  revoked_reason    text check (revoked_reason in ('disconnected', 'connector_off', 'refresh_reused',
                                                   'code_reused', 'not_activated')),
  revoked_by        uuid,
  check ((revoked_at is null) = (revoked_reason is null)),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, revoked_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index ai_grants_tenant_idx on app_auth.ai_grants (tenant_id, staff_id);
create index ai_grants_user_idx on app_auth.ai_grants (user_id);
create index ai_grants_client_idx on app_auth.ai_grants (client_id);
create index ai_grants_revoked_by_idx on app_auth.ai_grants (tenant_id, revoked_by);

comment on table app_auth.ai_grants is
  'Each AI assistant a person connected: live while not revoked and its HomeDesk session is live.';

-- ---------------------------------------------------------------------------
-- 5. One-time codes (5 minutes, single use, PKCE) and tokens (hashed)
-- ---------------------------------------------------------------------------

create table app_auth.ai_auth_codes (
  id              uuid primary key default gen_random_uuid(),
  code_hash       text not null unique,
  client_id       text not null references app_auth.ai_clients (client_id) on delete restrict,
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  staff_id        uuid not null,
  user_id         uuid not null references auth.users (id) on delete restrict,
  redirect_uri    text not null check (char_length(redirect_uri) <= 500),
  code_challenge  text not null check (code_challenge ~ '^[A-Za-z0-9_-]{43}$'),
  expires_at      timestamptz not null,
  used_at         timestamptz,
  grant_id        uuid references app_auth.ai_grants (id) on delete restrict,
  created_at      timestamptz not null default now(),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index ai_auth_codes_client_idx on app_auth.ai_auth_codes (client_id);
create index ai_auth_codes_staff_idx on app_auth.ai_auth_codes (tenant_id, staff_id);
create index ai_auth_codes_user_idx on app_auth.ai_auth_codes (user_id);
create index ai_auth_codes_grant_idx on app_auth.ai_auth_codes (grant_id);

create table app_auth.ai_tokens (
  token_hash   text primary key,
  grant_id     uuid not null references app_auth.ai_grants (id) on delete restrict,
  kind         text not null check (kind in ('access', 'refresh')),
  -- The Supabase sign-in behind this token, encrypted with a key made from the token itself
  -- (access: the short sign-in token; refresh: the long one). Useless without the token.
  sealed       text not null check (char_length(sealed) between 20 and 8000),
  expires_at   timestamptz not null,
  -- Refresh tokens are single use: each refresh gives a new pair (rotation).
  used_at      timestamptz,
  created_at   timestamptz not null default now()
);

create index ai_tokens_grant_idx on app_auth.ai_tokens (grant_id, kind);

-- Calls per connection per minute (rate limit, DL-1008).
create table app_auth.ai_call_counts (
  grant_id      uuid not null references app_auth.ai_grants (id) on delete restrict,
  minute_start  timestamptz not null,
  calls         integer not null default 0 check (calls >= 0),
  -- Changes (first entry, stage move, note) are counted on their own too: at most 10 a minute.
  changes       integer not null default 0 check (changes >= 0),
  primary key (grant_id, minute_start)
);

alter table app_auth.ai_clients     enable row level security;
alter table app_auth.ai_grants      enable row level security;
alter table app_auth.ai_auth_codes  enable row level security;
alter table app_auth.ai_tokens      enable row level security;
alter table app_auth.ai_call_counts enable row level security;

revoke all on app_auth.ai_clients, app_auth.ai_grants, app_auth.ai_auth_codes, app_auth.ai_tokens,
  app_auth.ai_call_counts from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. "Via AI connector" on the activity log
-- ---------------------------------------------------------------------------

alter table public.activity_log
  add column via text check (via in ('ai_connector'));

comment on column public.activity_log.via is
  'ai_connector when the change was made by a connected AI assistant acting for the person (DL-1006). Set by the database, never by the caller.';
