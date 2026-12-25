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

-- One link per log row, per company, in order of time (then id). prev_hash is the link before
-- (64 zeros for the first); chain_hash = sha256(prev_hash || row_hash). The log row cannot be
-- deleted while its link points at it.
create table public.activity_log_chain (
  tenant_id  uuid not null references public.tenants (id) on delete restrict,
  seq        bigint not null check (seq >= 1),
  log_id     uuid not null,
  row_hash   text not null check (row_hash ~ '^[0-9a-f]{64}$'),
  prev_hash  text not null check (prev_hash ~ '^[0-9a-f]{64}$'),
  chain_hash text not null check (chain_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  primary key (tenant_id, seq),
  unique (tenant_id, log_id),
  foreign key (tenant_id, log_id) references public.activity_log (tenant_id, id) on delete restrict
);
comment on table public.activity_log_chain is
  'Hash chain over the activity log (standard 10.2; DL-3503). Append-only. Written only by app.run_activity_chain_seal.';
alter table public.activity_log_chain enable row level security;
revoke all on public.activity_log_chain from anon, authenticated;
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
  problem       text check (problem in ('row_changed', 'row_missing', 'link_broken', 'row_not_in_chain')),
  unchained_rows bigint not null default 0 check (unchained_rows >= 0),
  unique (tenant_id, id)
);
create index activity_log_chain_checks_tenant_idx on public.activity_log_chain_checks (tenant_id, created_at desc);
comment on table public.activity_log_chain_checks is
  'Daily hash-chain check per company (standard 10.2; DL-3505). Append-only.';
alter table public.activity_log_chain_checks enable row level security;
revoke all on public.activity_log_chain_checks from anon, authenticated;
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

-- Seals rows older than 15 minutes into the chain, oldest first, at most p_limit rows a run in
-- all. Rows are only read (DL-3503). The 15-minute margin lets slow saves commit first; a row that
-- still commits later than that is reported by the check as 'row_not_in_chain'. A company with
-- nothing new costs one index probe.
create or replace function app.run_activity_chain_seal(p_limit integer default 5000, p_now timestamptz default now())
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant  uuid;
  v_head    record;
  v_left    integer := greatest(coalesce(p_limit, 5000), 1);
  v_total   integer := 0;
  v_cut     timestamptz := p_now - interval '15 minutes';
  v_prev    text;
  v_seq     bigint;
  v_from_at timestamptz;
  v_from_id uuid;
  r         record;
begin
  if not pg_try_advisory_xact_lock(hashtext('homedesk-activity-chain-seal')) then
    return 0;
  end if;
  for v_tenant in select t.id from public.tenants t order by t.id loop
    exit when v_left <= 0;
    select c.seq, c.chain_hash, l.created_at, l.id into v_head
    from public.activity_log_chain c
    join public.activity_log l on l.tenant_id = c.tenant_id and l.id = c.log_id
    where c.tenant_id = v_tenant
    order by c.seq desc limit 1;
    if found then
      v_prev := v_head.chain_hash; v_seq := v_head.seq; v_from_at := v_head.created_at; v_from_id := v_head.id;
    else
      v_prev := repeat('0', 64); v_seq := 0; v_from_at := '-infinity'; v_from_id := '00000000-0000-0000-0000-000000000000';
    end if;
    -- Early exit: nothing new for this company.
    continue when not exists (
      select 1 from public.activity_log l
      where l.tenant_id = v_tenant and l.created_at >= v_from_at and l.created_at < v_cut
        and (l.created_at, l.id) > (v_from_at, v_from_id));
    for r in
      select l.id, app.activity_row_hash(l) as h
      from public.activity_log l
      where l.tenant_id = v_tenant and l.created_at >= v_from_at and l.created_at < v_cut
        and (l.created_at, l.id) > (v_from_at, v_from_id)
      order by l.created_at, l.id
      limit v_left
    loop
      v_seq := v_seq + 1;
      insert into public.activity_log_chain (tenant_id, seq, log_id, row_hash, prev_hash, chain_hash)
      values (v_tenant, v_seq, r.id, r.h, v_prev, app.activity_chain_link(v_prev, r.h));
      v_prev := app.activity_chain_link(v_prev, r.h);
      v_left := v_left - 1;
      v_total := v_total + 1;
    end loop;
  end loop;
  return v_total;
end;
$$;
revoke execute on function app.run_activity_chain_seal(integer, timestamptz) from public, anon, authenticated;
comment on function app.run_activity_chain_seal(integer, timestamptz) is
  'Adds activity log rows older than 15 minutes to the hash chain (standard 10.2; DL-3503). Cron every 15 minutes.';

-- Checks one company's whole chain in one pass: each row's fingerprint still matches, no linked
-- row is missing, every link follows the one before, and no row older than the chain's end is
-- outside it. Writes one result row and returns it.
create or replace function app.activity_chain_check_tenant(p_tenant_id uuid) returns public.activity_log_chain_checks
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bad     record;
  v_links   bigint;
  v_head_at timestamptz;
  v_head_id uuid;
  v_outside bigint := 0;
  v_row     public.activity_log_chain_checks;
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
  select l.created_at, l.id into v_head_at, v_head_id
  from public.activity_log_chain c join public.activity_log l on l.tenant_id = c.tenant_id and l.id = c.log_id
  where c.tenant_id = p_tenant_id order by c.seq desc limit 1;
  if v_head_at is not null then
    select count(*) into v_outside
    from public.activity_log l
    where l.tenant_id = p_tenant_id and (l.created_at, l.id) < (v_head_at, v_head_id)
      and not exists (select 1 from public.activity_log_chain c where c.tenant_id = l.tenant_id and c.log_id = l.id);
  end if;

  insert into public.activity_log_chain_checks (tenant_id, checked_links, is_ok, first_bad_seq, problem, unchained_rows)
  values (p_tenant_id, v_links, v_bad.seq is null and v_outside = 0, v_bad.seq,
          coalesce(v_bad.problem, case when v_outside > 0 then 'row_not_in_chain' end), v_outside)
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
  for v_tenant in select distinct c.tenant_id from public.activity_log_chain c loop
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

select cron.schedule('homedesk-activity-chain-seal', '3-59/15 * * * *', $$select app.run_activity_chain_seal()$$);
-- 22:40 UTC = 4:10 AM in India, after the other night runs.
select cron.schedule('homedesk-activity-chain-check', '40 22 * * *', $$select app.run_activity_chain_check()$$);
