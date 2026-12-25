-- Standard 6.1 section 10 (audit trail), thread E. Cards TC-P10M10-01 to 03 ("P10" marks standard 6.1 work). Decisions DL-3500 to DL-3509.
--
-- 1. Sign-out and failed sign-in go into the activity log (10.1). Successful sign-ins are already
--    there ('access.sign_in.succeeded', since PR 5). Both are written by triggers on the sign-in
--    tables, so the sign-in functions themselves are not redefined here (the two-factor work
--    changes those functions at the same time, DL-3501).
-- 2. A hash chain over the activity log with a daily check (10.2 SHOULD). The chain sits in its own
--    append-only table, sealed every 15 minutes, so writing a log row never waits on a lock
--    (DL-3503). Old rows are chained too, without being changed.
--
-- Activity log rows are never changed by this migration.
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

-- ===========================================================================
-- 1. Sign-out and failed sign-in rows
-- ===========================================================================

-- One row about a person's own sign-in. The actor is the person signed in from another session
-- of the same company when there is one (for example an Owner ending someone's sessions), else
-- the person the row is about (DL-3500).
create or replace function app.audit_sign_event(
  p_tenant_id uuid, p_staff_id uuid, p_user_id uuid, p_action text, p_values jsonb, p_ip inet
) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_actor uuid;
  v_actor_user uuid;
begin
  if p_tenant_id is null or p_staff_id is null then
    return;
  end if;
  begin
    v_actor := app.current_staff_id();
    v_actor_user := auth.uid();
  exception when others then
    v_actor := null;
  end;
  if v_actor is null or app.current_tenant_id() is distinct from p_tenant_id then
    v_actor := p_staff_id;
    v_actor_user := p_user_id;
  end if;
  insert into public.activity_log
    (tenant_id, created_by, actor_user_id, actor_kind, action, record_type, record_id, branch_id,
     old_values, new_values, ip_address)
  values
    (p_tenant_id, v_actor, v_actor_user, 'staff', p_action, 'staff_profiles', p_staff_id, null,
     null, p_values, coalesce(app.request_ip(), p_ip));
end;
$$;
revoke execute on function app.audit_sign_event(uuid, uuid, uuid, text, jsonb, inet) from public, anon, authenticated;
comment on function app.audit_sign_event(uuid, uuid, uuid, text, jsonb, inet) is
  'Writes one sign-in event into the activity log (standard 10.1; DL-3500). Never raises: a log problem must not block a sign-in or sign-out.';

-- A session ends: 'access.sign_in.signed_out' with the reason. A session that never finished its
-- sign-in (waiting for an email code) and ended for too many wrong codes is a failed sign-in.
-- AI connector links are logged by their own events (connected / disconnected).
create or replace function app.tg_audit_session_end() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_signed_in boolean := not new.needs_code or new.code_verified_at is not null;
begin
  if new.kind <> 'staff' or new.is_ai_connector or old.revoked_at is not null or new.revoked_at is null then
    return null;
  end if;
  begin
    if v_signed_in then
      perform app.audit_sign_event(new.tenant_id, new.staff_id, new.user_id, 'access.sign_in.signed_out',
        jsonb_build_object('reason', new.revoked_reason, 'device', left(new.device_label, 200)), new.ip_address);
    elsif new.revoked_reason = 'too_many_code_tries' then
      perform app.audit_sign_event(new.tenant_id, new.staff_id, new.user_id, 'access.sign_in.failed',
        jsonb_build_object('reason', 'too_many_code_tries'), new.ip_address);
    end if;
  exception when others then
    null; -- a log problem never stops a sign-out (DL-3500)
  end;
  return null;
end;
$$;
revoke execute on function app.tg_audit_session_end() from public, anon, authenticated;

create trigger sessions_audit_end
  after update of revoked_at on app_auth.sessions
  for each row execute function app.tg_audit_session_end();

-- A wrong password or a wrong email code counts one failure on the account (app.auth_count_failure);
-- each counted failure is one 'access.sign_in.failed' row with the count in a row. Platform
-- accounts have no company and are not logged here.
create or replace function app.tg_audit_sign_in_failed() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_sp record;
begin
  if new.failed_password_count <= coalesce(old.failed_password_count, 0) then
    return null;
  end if;
  begin
    select sp.tenant_id, sp.id into v_sp from public.staff_profiles sp where sp.user_id = new.user_id;
    if found then
      perform app.audit_sign_event(v_sp.tenant_id, v_sp.id, new.user_id, 'access.sign_in.failed',
        jsonb_build_object('reason', 'wrong_password_or_code', 'failures_in_a_row', new.failed_password_count), null);
    end if;
  exception when others then
    null;
  end;
  return null;
end;
$$;
revoke execute on function app.tg_audit_sign_in_failed() from public, anon, authenticated;

create trigger sign_in_state_audit_failed
  after update of failed_password_count on app_auth.sign_in_state
  for each row execute function app.tg_audit_sign_in_failed();

-- A wrong first-sign-in code for a person who has no account yet (invited, code only): the code has
-- a staff member but no user, so no failure is counted on an account. Logged here instead.
create or replace function app.tg_audit_code_failed() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
begin
  if new.user_id is not null or new.staff_id is null or new.used_at is not null
     or new.tries <= old.tries then
    return null;
  end if;
  begin
    select sp.tenant_id into v_tenant from public.staff_profiles sp where sp.id = new.staff_id;
    perform app.audit_sign_event(v_tenant, new.staff_id, null, 'access.sign_in.failed',
      jsonb_build_object('reason', 'wrong_code'), new.ip_address);
  exception when others then
    null;
  end;
  return null;
end;
$$;
revoke execute on function app.tg_audit_code_failed() from public, anon, authenticated;

create trigger sign_in_codes_audit_failed
  after update of tries on app_auth.sign_in_codes
  for each row execute function app.tg_audit_code_failed();

-- ===========================================================================
-- 2. Hash chain
-- ===========================================================================

-- The fingerprint of one log row: every column, in a fixed order, as text. jsonb prints its keys
-- in a fixed order, so the same row always gives the same fingerprint (DL-3504).
create or replace function app.activity_row_hash(l public.activity_log) returns text
language sql immutable
set search_path = ''
as $$
  select encode(extensions.digest(concat_ws(chr(31),
    l.id::text, l.tenant_id::text, ((extract(epoch from l.created_at) * 1000000)::bigint)::text,
    coalesce(l.created_by::text, ''), coalesce(l.actor_user_id::text, ''), l.actor_kind, l.action,
    l.record_type, coalesce(l.record_id::text, ''), coalesce(l.branch_id::text, ''),
    coalesce(l.old_values::text, ''), coalesce(l.new_values::text, ''), coalesce(l.ip_address::text, ''),
    coalesce(l.via, ''), coalesce(l.actor_display_name, ''), coalesce(l.user_agent, '')), 'sha256'), 'hex');
$$;
revoke execute on function app.activity_row_hash(public.activity_log) from public, anon, authenticated;

create or replace function app.activity_chain_link(p_prev text, p_row text) returns text
language sql immutable
set search_path = ''
as $$
  select encode(extensions.digest(p_prev || p_row, 'sha256'), 'hex');
$$;
revoke execute on function app.activity_chain_link(text, text) from public, anon, authenticated;

-- One link per log row, per company, in the order the rows were found ready (oldest first in each
-- run). prev_hash is the link before
-- (64 zeros for the first); chain_hash = sha256(prev_hash || row_hash). The log row cannot be
-- deleted while its link points at it.
create table public.activity_log_chain (
  tenant_id  uuid not null references public.tenants (id) on delete restrict,
  seq        bigint not null check (seq >= 1),
  log_id     uuid not null,
  row_hash   text not null check (row_hash ~ '^[0-9a-f]{64}$'),
  prev_hash  text not null check (prev_hash ~ '^[0-9a-f]{64}$'),
  chain_hash text not null check (chain_hash ~ '^[0-9a-f]{64}$'),
  log_at     timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (tenant_id, seq),
  unique (tenant_id, log_id),
  foreign key (tenant_id, log_id) references public.activity_log (tenant_id, id) on delete restrict
);
create index activity_log_chain_log_at_idx on public.activity_log_chain (tenant_id, log_at desc);
comment on column public.activity_log_chain.log_at is
  'When the linked row was written. The newest one tells the next run where to look from (DL-5242).';
comment on table public.activity_log_chain is
  'Hash chain over the activity log (standard 10.2; DL-3503). Append-only. Written only by app.run_activity_chain_seal.';
alter table public.activity_log_chain enable row level security;
revoke all on public.activity_log_chain from anon, authenticated;
-- The server key reads the chain (backups) and never writes it: only the sealing function does.
revoke insert, update, delete, truncate on public.activity_log_chain from service_role;
grant select on public.activity_log_chain to authenticated;
-- Readable by the same people as the log itself (company-wide rows: the all-branches right).
create policy activity_log_chain_select on public.activity_log_chain for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.view_activity_log'))
          and (select app.has_permission('access.all_branches')))
         or (select app.is_super_admin()));
create trigger activity_log_chain_refuse_update
  before update or delete on public.activity_log_chain
  for each row execute function app.tg_refuse_change();
create trigger activity_log_chain_refuse_truncate
  before truncate on public.activity_log_chain
  for each statement execute function app.tg_refuse_change();

-- The result of each daily check, per company. Append-only.
create table public.activity_log_chain_checks (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  created_at    timestamptz not null default clock_timestamp(),
  checked_links bigint not null default 0 check (checked_links >= 0),
  is_ok         boolean not null,
  first_bad_seq bigint,
  problem       text check (problem in ('row_changed', 'row_missing', 'link_broken', 'links_removed', 'row_not_in_chain')),
  unchained_rows bigint not null default 0 check (unchained_rows >= 0),
  -- The newest link at this check. The next check must still find it, unchanged (DL-5242).
  head_seq      bigint,
  head_hash     text check (head_hash ~ '^[0-9a-f]{64}$'),
  unique (tenant_id, id)
);
create index activity_log_chain_checks_tenant_idx on public.activity_log_chain_checks (tenant_id, created_at desc);
comment on table public.activity_log_chain_checks is
  'Daily hash-chain check per company (standard 10.2; DL-3505). Append-only.';
alter table public.activity_log_chain_checks enable row level security;
revoke all on public.activity_log_chain_checks from anon, authenticated;
revoke insert, update, delete, truncate on public.activity_log_chain_checks from service_role;
grant select on public.activity_log_chain_checks to authenticated;
create policy activity_log_chain_checks_select on public.activity_log_chain_checks for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.view_activity_log')))
         or (select app.is_super_admin()));
create trigger activity_log_chain_checks_refuse_update
  before update or delete on public.activity_log_chain_checks
  for each row execute function app.tg_refuse_change();
create trigger activity_log_chain_checks_refuse_truncate
  before truncate on public.activity_log_chain_checks
  for each statement execute function app.tg_refuse_change();

-- Seals rows older than 15 minutes into the chain, oldest first, at most p_limit rows a run in all.
-- Rows are only read (DL-3503). A row carries the time its save began, and a slow save can finish
-- after newer rows were sealed, so each run looks back p_look_back before the newest sealed row and
-- takes every row still outside the chain (DL-5242). p_look_back null looks at the whole log: the
-- daily check does that after it has reported a row that turned up later than that.
create or replace function app.run_activity_chain_seal(p_limit integer default 5000, p_now timestamptz default now(),
                                                       p_look_back interval default '1 day')
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant  uuid;
  v_left    integer := greatest(coalesce(p_limit, 5000), 1);
  v_total   integer := 0;
  v_cut     timestamptz := p_now - interval '15 minutes';
  v_prev    text;
  v_seq     bigint;
  v_from    timestamptz;
  r         record;
begin
  if not pg_try_advisory_xact_lock(hashtext('homedesk-activity-chain-seal')) then
    return 0;
  end if;
  for v_tenant in select t.id from public.tenants t order by t.id loop
    exit when v_left <= 0;
    v_seq := 0;
    v_prev := repeat('0', 64);
    select c.seq, c.chain_hash into v_seq, v_prev
    from public.activity_log_chain c where c.tenant_id = v_tenant order by c.seq desc limit 1;
    if not found then
      v_seq := 0;
      v_prev := repeat('0', 64);
    end if;
    select coalesce(max(c.log_at) - p_look_back, '-infinity') into v_from
    from public.activity_log_chain c where c.tenant_id = v_tenant;
    for r in
      select l.id, l.created_at, app.activity_row_hash(l) as h
      from public.activity_log l
      where l.tenant_id = v_tenant and l.created_at >= v_from and l.created_at < v_cut
        and not exists (select 1 from public.activity_log_chain c where c.tenant_id = l.tenant_id and c.log_id = l.id)
      order by l.created_at, l.id
      limit v_left
    loop
      v_seq := v_seq + 1;
      insert into public.activity_log_chain (tenant_id, seq, log_id, row_hash, prev_hash, chain_hash, log_at)
      values (v_tenant, v_seq, r.id, r.h, v_prev, app.activity_chain_link(v_prev, r.h), r.created_at);
      v_prev := app.activity_chain_link(v_prev, r.h);
      v_left := v_left - 1;
      v_total := v_total + 1;
    end loop;
  end loop;
  return v_total;
end;
$$;
revoke execute on function app.run_activity_chain_seal(integer, timestamptz, interval) from public, anon, authenticated;
comment on function app.run_activity_chain_seal(integer, timestamptz, interval) is
  'Adds activity log rows older than 15 minutes to the hash chain (standard 10.2; DL-3503, DL-5242). Cron every 15 minutes.';

-- Checks one company's whole chain in one pass: each row's fingerprint still matches, no linked
-- row is missing, every link follows the one before, the newest link of the last good check is still
-- there unchanged (so links cannot be cut off the end and made again), and no row more than a day older than the
-- newest sealed one is outside it (such a row was put in late: DL-5242). Writes one result row and returns it.
create or replace function app.activity_chain_check_tenant(p_tenant_id uuid) returns public.activity_log_chain_checks
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bad     record;
  v_links   bigint;
  v_newest  timestamptz;
  v_outside bigint := 0;
  v_row     public.activity_log_chain_checks;
  v_head    record;
  v_seen    record;
  v_cut_at  bigint;
begin
  with walk as (
    select c.seq, c.row_hash, c.prev_hash, c.chain_hash, l.id as present_id,
           case when l.id is null then null else app.activity_row_hash(l) end as actual_hash,
           lag(c.chain_hash) over (order by c.seq) as before_hash,
           row_number() over (order by c.seq) as n
    from public.activity_log_chain c
    left join public.activity_log l on l.tenant_id = c.tenant_id and l.id = c.log_id
    where c.tenant_id = p_tenant_id
  )
  select w.seq,
         case when w.present_id is null then 'row_missing'
              when w.actual_hash is distinct from w.row_hash then 'row_changed'
              else 'link_broken' end as problem
  into v_bad
  from walk w
  where w.present_id is null
     or w.actual_hash is distinct from w.row_hash
     or w.seq <> w.n
     or w.prev_hash <> coalesce(w.before_hash, repeat('0', 64))
     or w.chain_hash <> app.activity_chain_link(w.prev_hash, w.row_hash)
  order by w.seq
  limit 1;

  select count(*) into v_links from public.activity_log_chain c where c.tenant_id = p_tenant_id;
  select max(c.log_at) into v_newest from public.activity_log_chain c where c.tenant_id = p_tenant_id;
  select c.seq, c.chain_hash into v_head
  from public.activity_log_chain c where c.tenant_id = p_tenant_id order by c.seq desc limit 1;
  -- The newest link of the last check that passed. A check that failed is never the new measure, so
  -- a cut stays reported.
  select k.head_seq, k.head_hash into v_seen
  from public.activity_log_chain_checks k
  where k.tenant_id = p_tenant_id and k.is_ok and k.head_seq is not null
  order by k.created_at desc, k.id desc limit 1;
  if v_seen.head_seq is not null and not exists (
       select 1 from public.activity_log_chain c
       where c.tenant_id = p_tenant_id and c.seq = v_seen.head_seq and c.chain_hash = v_seen.head_hash) then
    v_cut_at := v_seen.head_seq;
  end if;
  if v_newest is not null then
    select count(*) into v_outside
    from public.activity_log l
    where l.tenant_id = p_tenant_id and l.created_at < v_newest - interval '1 day'
      and not exists (select 1 from public.activity_log_chain c where c.tenant_id = l.tenant_id and c.log_id = l.id);
  end if;

  insert into public.activity_log_chain_checks (tenant_id, checked_links, is_ok, first_bad_seq, problem, unchained_rows,
                                                head_seq, head_hash)
  values (p_tenant_id, v_links, v_bad.seq is null and v_cut_at is null and v_outside = 0, coalesce(v_bad.seq, v_cut_at),
          coalesce(v_bad.problem, case when v_cut_at is not null then 'links_removed'
                                       when v_outside > 0 then 'row_not_in_chain' end), v_outside,
          v_head.seq, v_head.chain_hash)
  returning * into v_row;
  return v_row;
end;
$$;
revoke execute on function app.activity_chain_check_tenant(uuid) from public, anon, authenticated;

-- Daily: seal what is waiting, then check every company that has a chain. A failed check is also
-- written into that company's activity log (system row), so the Audit Trail shows it (DL-3505).
create or replace function app.run_activity_chain_check() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_res    public.activity_log_chain_checks;
  v_bad    integer := 0;
begin
  perform app.run_activity_chain_seal(50000);
  -- Also a company whose links are all gone: an earlier check knows it had some.
  for v_tenant in select c.tenant_id from public.activity_log_chain c
                  union select k.tenant_id from public.activity_log_chain_checks k where k.head_seq is not null loop
    v_res := app.activity_chain_check_tenant(v_tenant);
    if not v_res.is_ok then
      v_bad := v_bad + 1;
      insert into public.activity_log (tenant_id, actor_kind, action, record_type, record_id, new_values)
      values (v_tenant, 'system', 'access.activity_log.chain_check_failed', 'activity_log_chain_checks', v_res.id,
              jsonb_build_object('problem', v_res.problem, 'first_bad_seq', v_res.first_bad_seq,
                                 'unchained_rows', v_res.unchained_rows));
    end if;
  end loop;
  return v_bad;
end;
$$;
revoke execute on function app.run_activity_chain_check() from public, anon, authenticated;
comment on function app.run_activity_chain_check() is
  'Daily hash-chain check of every company''s activity log (standard 10.2; DL-3505). Returns how many companies failed.';

-- The latest check for my company, for the Audit Trail page. Same right as reading the log.
create or replace function public.activity_chain_status()
returns table (checked_at timestamptz, is_ok boolean, checked_links bigint, problem text, unchained_rows bigint)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if not (app.is_owner() or app.has_permission('access.view_activity_log')) then
    return;
  end if;
  return query
  select k.created_at, k.is_ok, k.checked_links, k.problem, k.unchained_rows
  from public.activity_log_chain_checks k
  where k.tenant_id = app.current_tenant_id()
  order by k.created_at desc
  limit 1;
end;
$$;
revoke execute on function public.activity_chain_status() from public, anon;
grant execute on function public.activity_chain_status() to authenticated;

-- The platform Support role reads what a super admin reads (Phase 4 step 2).
select app.p4_mirror_support_reads();

-- The two jobs start in 20261227100600, once the fingerprint covers every column of the log.
