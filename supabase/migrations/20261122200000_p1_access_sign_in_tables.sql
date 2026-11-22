-- P1 access 1/3: sign-in security tables and the live-session check.
-- Tier C (login and permissions). Phase 1 sections 3.1, 4.3, 4.4. See docs/tier-c/p1-m1-login-and-access.md.
--
-- Design (DL-022 to DL-028):
--   * Every person signs in to Supabase Auth through a hidden internal login address that never
--     changes: s.<staff profile id>@login.homedesk.invalid for staff, p.<user id>@... for super
--     admins. The username people type lives in HomeDesk's own tables, so renaming a user never
--     touches Supabase Auth, and the address cannot be guessed from the username.
--   * The tables below hold sign-in counters, internet-address blocks, sessions, sign-in codes and
--     one-time links. They live in their own schema, app_auth, which signed-in users and visitors
--     cannot reach at all (no schema rights, not exposed through the Data API). Only reviewed
--     security-definer functions read or write them.
--   * A sign-in counts only while HomeDesk's own session row says it is live: not signed out, not
--     ended by "Sign out everywhere", not idle past the tenant's minutes, and (where the sign-in
--     method needs one) with the email code entered. Every row level security helper now reads
--     the signed-in user through app.session_user_id(), so an ended session reads nothing at once,
--     even with a still-valid access token.

create schema if not exists app_auth;
comment on schema app_auth is
  'HomeDesk sign-in security (counters, sessions, codes, links). Server-only: no rights for signed-in users or visitors.';
revoke all on schema app_auth from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Super admin sign-in details (platform, no tenant). The super admin row itself is public.platform_admins.
-- ---------------------------------------------------------------------------

create table app_auth.platform_logins (
  user_id     uuid primary key references public.platform_admins (user_id) on delete restrict,
  username    text not null unique check (username ~ '^[a-z0-9.-]{4,30}$'),
  -- Real email for the sign-in code. Super admins always need one (Phase 1 section 3.1).
  email       text not null check (char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  locked_at   timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz
);

comment on table app_auth.platform_logins is 'Super admin username, sign-in code email and lock. Managed by trusted server code only.';

-- ---------------------------------------------------------------------------
-- Wrong-password counter per sign-in (staff and super admins).
-- ---------------------------------------------------------------------------

create table app_auth.sign_in_state (
  user_id                 uuid primary key references auth.users (id) on delete restrict,
  failed_password_count   integer not null default 0 check (failed_password_count >= 0),
  last_failed_at          timestamptz,
  last_signed_in_at       timestamptz,
  updated_at              timestamptz
);

comment on table app_auth.sign_in_state is
  'Wrong passwords in a row (Phase 1 section 4.4). Reset by a correct sign-in, an unblock or a re-enable.';

-- ---------------------------------------------------------------------------
-- Internet-address limit: 20 failed attempts in 15 minutes from one address blocks it for 15 minutes.
-- Counts wrong passwords, unknown usernames, refused accounts and wrong codes.
-- ---------------------------------------------------------------------------

create table app_auth.address_failures (
  id          bigint generated always as identity primary key,
  ip_address  inet not null,
  failed_at   timestamptz not null default now()
);

create index address_failures_ip_time_idx on app_auth.address_failures (ip_address, failed_at desc);

create table app_auth.address_blocks (
  ip_address     inet primary key,
  blocked_until  timestamptz not null
);

comment on table app_auth.address_failures is 'Failed sign-in attempts per internet address. Rows older than a day are cleared.';
comment on table app_auth.address_blocks is 'Internet addresses blocked from signing in until the given time.';

-- ---------------------------------------------------------------------------
-- Sessions: one row per Supabase Auth session that HomeDesk itself started.
-- A session Supabase Auth issued outside HomeDesk's sign-in has no row and reads nothing.
-- ---------------------------------------------------------------------------

create table app_auth.sessions (
  session_id        uuid primary key,
  user_id           uuid not null references auth.users (id) on delete restrict,
  kind              text not null check (kind in ('staff', 'platform')),
  tenant_id         uuid references public.tenants (id) on delete restrict,
  staff_id          uuid,
  -- True when the sign-in method needs an email code before the session counts.
  needs_code        boolean not null default false,
  code_verified_at  timestamptz,
  created_at        timestamptz not null default now(),
  last_seen_at      timestamptz not null default now(),
  revoked_at        timestamptz,
  revoked_reason    text check (revoked_reason in ('signed_out', 'idle', 'signed_out_everywhere', 'disabled',
                                                   'locked', 'password_changed', 'too_many_code_tries')),
  ip_address        inet,
  device_label      text check (char_length(device_label) <= 200),
  check ((kind = 'staff') = (tenant_id is not null and staff_id is not null)),
  check ((revoked_at is null) = (revoked_reason is null)),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index sessions_user_idx on app_auth.sessions (user_id) where revoked_at is null;
create index sessions_staff_idx on app_auth.sessions (tenant_id, staff_id);

comment on table app_auth.sessions is
  'HomeDesk sessions: live while not revoked, not idle past the tenant''s minutes and, when needed, the email code is entered.';

-- ---------------------------------------------------------------------------
-- Email sign-in codes: 6 digits, valid 10 minutes, 5 tries (Phase 1 section 4.4). Stored hashed.
-- Either bound to a session (password, then code) or to a code-only sign-in.
-- ---------------------------------------------------------------------------

create table app_auth.sign_in_codes (
  id            uuid primary key default gen_random_uuid(),
  -- Null for a code-only request whose username did not match an account (so the screen
  -- behaves the same either way and nobody can find out which usernames exist).
  user_id       uuid references auth.users (id) on delete restrict,
  session_id    uuid references app_auth.sessions (session_id) on delete restrict,
  code_hash     text not null,
  tries         integer not null default 0 check (tries between 0 and 5),
  expires_at    timestamptz not null,
  used_at       timestamptz,
  cancelled_at  timestamptz,
  ip_address    inet,
  created_at    timestamptz not null default now()
);

create index sign_in_codes_session_idx on app_auth.sign_in_codes (session_id);
create index sign_in_codes_user_idx on app_auth.sign_in_codes (user_id);

comment on table app_auth.sign_in_codes is 'Email sign-in codes, hashed. Single use, 10 minutes, 5 tries.';

-- ---------------------------------------------------------------------------
-- One-time links: set-up (first password), password reset, and the Owner set-up link from the
-- super admin (Owner also chooses a username). Valid 24 hours, single use, stored hashed.
-- ---------------------------------------------------------------------------

create table app_auth.one_time_links (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  staff_id            uuid not null,
  purpose             text not null check (purpose in ('staff_setup', 'password_reset', 'owner_setup')),
  token_hash          text not null unique,
  issued_by_user_id   uuid references auth.users (id) on delete restrict,
  issued_by_kind      text not null check (issued_by_kind in ('staff', 'super_admin', 'system')),
  expires_at          timestamptz not null,
  used_at             timestamptz,
  cancelled_at        timestamptz,
  created_at          timestamptz not null default now(),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index one_time_links_staff_idx on app_auth.one_time_links (tenant_id, staff_id);
create index one_time_links_issuer_idx on app_auth.one_time_links (issued_by_user_id);

comment on table app_auth.one_time_links is
  'Set-up and reset links. Only the hash of the link is stored; the issuer never sees the password.';

-- Row level security on as well, so even a future grant mistake exposes nothing.
alter table app_auth.platform_logins  enable row level security;
alter table app_auth.sign_in_state    enable row level security;
alter table app_auth.address_failures enable row level security;
alter table app_auth.address_blocks   enable row level security;
alter table app_auth.sessions         enable row level security;
alter table app_auth.sign_in_codes    enable row level security;
alter table app_auth.one_time_links   enable row level security;

revoke all on all tables in schema app_auth from public, anon, authenticated, service_role;
revoke all on all sequences in schema app_auth from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- The live-session check
-- ---------------------------------------------------------------------------

-- Grace after the idle limit: the screen signs out exactly on time; the database stops answering
-- two minutes later, so a heartbeat in flight is never refused by a race.
create or replace function app.session_user_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select s.user_id
  from app_auth.sessions s
  left join public.tenant_settings ts on ts.tenant_id = s.tenant_id
  where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
    and s.user_id = (select auth.uid())
    and s.revoked_at is null
    and (not s.needs_code or s.code_verified_at is not null)
    and s.last_seen_at > now() - make_interval(mins => coalesce(ts.idle_sign_out_minutes, 30) + 2)
$$;

comment on function app.session_user_id() is
  'The signed-in user''s id, but only while their HomeDesk session is live (not ended, not idle, code entered when needed).';

-- Every row level security helper written by the core schema reads the signed-in user as
-- (select auth.uid()). Point each one at the live-session check instead. The helper bodies stay
-- exactly as the core schema wrote them apart from that one call, and this fails loudly if a
-- helper changes shape so the swap no longer applies.
do $$
declare
  v_fn   text;
  v_def  text;
begin
  foreach v_fn in array array[
    'app.current_staff_id()', 'app.current_tenant_id()', 'app.is_super_admin()', 'app.is_owner()',
    'app.permission_scope(text)', 'app.visible_branch_ids()', 'app.manages_branch(uuid)',
    'app.can_see_staff(uuid)'
  ] loop
    v_def := pg_get_functiondef(v_fn::regprocedure);
    if position('(select auth.uid())' in v_def) = 0 then
      raise exception 'Helper % no longer reads (select auth.uid()); update the live-session swap.', v_fn;
    end if;
    execute replace(v_def, '(select auth.uid())', '(select app.session_user_id())');
  end loop;
end;
$$;

revoke execute on function app.session_user_id() from public, anon;
grant execute on function app.session_user_id() to authenticated, service_role;
