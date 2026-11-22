-- P1 money: payment modes (Phase 1 section 5.5; Tier C list item 9; assumption 17).
-- Tier C (money settings). See docs/tier-c/p1-payment-modes.md.
--
-- What this guarantees in the database itself (not only on screens):
--   * every tenant has the five built-in modes: Cash (cash-like), UPI, Card, Loyalty Points, Pay Later;
--   * built-in modes are never deleted, and their name, fixed key and cash-like flag never change;
--   * Loyalty Points and Pay Later are locked off: a locked mode is never active and takes no payment,
--     and only a HomeDesk update (a migration) can unlock it, never users or the server key;
--   * a mode used on any payment can never be deleted and its cash-like flag never changes
--     (changing it would silently rewrite every staff member's cash in hand); it can be switched off;
--   * only staff with "Manage settings" add, change or delete modes; every staff member reads them;
--   * every change is in the activity log; deleting an unused custom mode needs a reason.
-- Money is recorded, never moved: nothing here edits a money record.

create table public.payment_modes (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  name          text not null check (char_length(btrim(name)) between 1 and 40),
  -- Built-in modes carry a fixed key so code never depends on a display name.
  base_key      text check (base_key in ('cash', 'upi', 'card', 'loyalty_points', 'pay_later')),
  is_built_in   boolean not null default false,
  is_cash_like  boolean not null default false,
  is_active     boolean not null default true,
  -- Locked off until the phase that brings the mode (Pay Later: Phase 2, Loyalty Points: Phase 3).
  -- Only a later migration unlocks a mode.
  is_locked     boolean not null default false,
  -- Set once, by the database, when the first payment uses this mode. Never cleared.
  first_used_at timestamptz,
  sort_order    integer not null default 100,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  constraint payment_modes_built_in_has_key check (is_built_in = (base_key is not null)),
  constraint payment_modes_locked_is_built_in check (not is_locked or is_built_in),
  constraint payment_modes_locked_is_off check (not (is_locked and is_active))
);

create unique index payment_modes_tenant_base_key on public.payment_modes (tenant_id, base_key) where base_key is not null;
create unique index payment_modes_tenant_name_key on public.payment_modes (tenant_id, lower(btrim(name)));
create index payment_modes_tenant_order on public.payment_modes (tenant_id, sort_order, created_at);

comment on table public.payment_modes is
  'How a payment was made. Built-in modes plus the tenant''s own. Only cash-like modes enter cash handover.';
comment on column public.payment_modes.is_cash_like is
  'Payments in this mode count as cash in the collector''s hand until handed over. Fixed once the mode is used.';
comment on column public.payment_modes.is_locked is
  'Built-in mode not yet available in this phase: shown, but can never be switched on.';
comment on column public.payment_modes.first_used_at is
  'When the first payment used this mode (set by the database). A used mode can never be deleted.';

create trigger payment_modes_row_defaults before insert or update on public.payment_modes
  for each row execute function app.tg_row_defaults();

-- ---------------------------------------------------------------------------
-- Who is acting. Three kinds of caller reach this table:
--   * a direct statement from the app: signed-in users (authenticated) or HomeDesk's server code
--     using the server key (service_role). Both arrive through the Data API.
--   * a reviewed security-definer function (seeding, marking a mode used): runs as the owner,
--     but the connection still belongs to the Data API (session user authenticator).
--   * a migration, run by the builder's deploy as the database owner on its own connection.
-- Locking and unlocking a mode is a phase decision, so only a migration may do it (review P7-B1).
-- ---------------------------------------------------------------------------

create or replace function app.is_migration() returns boolean
language sql stable
set search_path = ''
as $$
  select current_user in ('postgres', 'supabase_admin')
     and session_user not in ('authenticator', 'authenticated', 'anon', 'service_role')
$$;

comment on function app.is_migration() is
  'True only for a statement run as the database owner on its own connection (a migration), never through the Data API.';

create or replace function app.is_direct_api_role() returns boolean
language sql stable
set search_path = ''
as $$ select current_user in ('authenticated', 'anon', 'service_role') $$;

comment on function app.is_direct_api_role() is
  'True for a statement run directly by a signed-in user or by server code with the server key.';

-- ---------------------------------------------------------------------------
-- Guard. Rules for everyone, then rules for direct statements (users and the server key).
-- Runs as the caller (not security definer) so it sees who is acting.
-- ---------------------------------------------------------------------------

create or replace function app.tg_payment_modes_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.is_built_in then
      raise exception 'A built-in payment mode can never be deleted. Switch it off instead.' using errcode = '42501';
    end if;
    if old.first_used_at is not null then
      raise exception 'This payment mode has payments, so it can never be deleted. Switch it off instead.'
        using errcode = '42501';
    end if;
    -- Every delete records why (Playbook 12.3 item 6), whoever deletes (review P7-N1).
    if coalesce(btrim(current_setting('homedesk.delete_reason', true)), '') = '' then
      raise exception 'Deleting a payment mode needs a reason. Use delete_payment_mode.' using errcode = '42501';
    end if;
    return old;
  end if;

  new.name := btrim(new.name);

  if tg_op = 'INSERT' then
    if app.is_direct_api_role() then
      if new.is_built_in or new.base_key is not null or new.is_locked or new.first_used_at is not null then
        raise exception 'Only HomeDesk creates built-in, locked or used payment modes.' using errcode = '42501';
      end if;
    end if;
    return new;
  end if;

  -- UPDATE: rules for everyone.
  if new.is_built_in is distinct from old.is_built_in or new.base_key is distinct from old.base_key then
    raise exception 'Whether a payment mode is built in, and its fixed key, can never change.' using errcode = '42501';
  end if;
  if old.is_built_in and (new.name is distinct from old.name or new.is_cash_like is distinct from old.is_cash_like) then
    raise exception 'The name and cash-like setting of a built-in payment mode are fixed.' using errcode = '42501';
  end if;
  if old.first_used_at is not null then
    if new.first_used_at is distinct from old.first_used_at then
      raise exception 'A used payment mode stays marked as used.' using errcode = '42501';
    end if;
    if new.is_cash_like is distinct from old.is_cash_like then
      raise exception 'This payment mode has payments, so whether it is cash-like can never change. Add a new mode instead.'
        using errcode = '42501';
    end if;
  end if;
  -- Locking and unlocking: migrations only, never users, server code or functions.
  if new.is_locked is distinct from old.is_locked and not app.is_migration() then
    raise exception 'Only a HomeDesk update can lock or unlock a payment mode.' using errcode = '42501';
  end if;
  if new.is_locked and new.is_active then
    raise exception 'This payment mode is available in a later update.' using errcode = '42501';
  end if;

  -- UPDATE: rules for direct statements. "Used" is set only by app.tg_payment_mode_used().
  if app.is_direct_api_role() and new.first_used_at is distinct from old.first_used_at then
    raise exception 'Only HomeDesk marks a payment mode as used, when a payment uses it.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger payment_modes_guard before insert or update or delete on public.payment_modes
  for each row execute function app.tg_payment_modes_guard();

-- ---------------------------------------------------------------------------
-- Activity log: insert and update through the generic trigger; delete written here.
-- ---------------------------------------------------------------------------

create trigger payment_modes_activity after insert or update on public.payment_modes
  for each row execute function app.tg_activity_log('money.payment_mode');

create or replace function app.tg_payment_modes_deleted() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.log_activity(old.tenant_id, 'money.payment_mode.deleted', 'payment_modes', old.id, null,
                           to_jsonb(old) - 'created_at' - 'updated_at',
                           jsonb_build_object('reason', nullif(current_setting('homedesk.delete_reason', true), '')));
  return null;
end;
$$;

create trigger payment_modes_deleted after delete on public.payment_modes
  for each row execute function app.tg_payment_modes_deleted();

-- Deleting needs a reason (Playbook 12.3 item 6), so users delete only through this function, never
-- with a direct statement. Only a custom mode that was never used can go (the guard refuses the rest).
create or replace function public.delete_payment_mode(p_id uuid, p_reason text) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
begin
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 then
    raise exception 'Give a reason of 3 to 500 characters.' using errcode = '22023';
  end if;
  select pm.tenant_id into v_tenant from public.payment_modes pm where pm.id = p_id;
  if v_tenant is null
     or not ((v_tenant = app.current_tenant_id() and app.has_permission('access.manage_settings'))
             or app.is_super_admin()) then
    raise exception 'You cannot delete this payment mode.' using errcode = '42501';
  end if;
  perform set_config('homedesk.delete_reason', btrim(p_reason), true);
  delete from public.payment_modes where id = p_id;
  perform set_config('homedesk.delete_reason', '', true);
end;
$$;

comment on function public.delete_payment_mode(uuid, text) is
  'Deletes a custom payment mode that was never used, with a reason (logged). Needs "Manage settings".';

-- ---------------------------------------------------------------------------
-- Marks a mode as used. Every table that records a payment mode must have this trigger, with the
-- column name as argument, and a restricting foreign key (tenant_id, <column>) -> payment_modes:
--   create trigger <table>_payment_mode_used after insert on public.<table>
--     for each row execute function app.tg_payment_mode_used('payment_mode_id');
-- The payment modes test fails if a referencing table misses either.
-- ---------------------------------------------------------------------------

create or replace function app.tg_payment_mode_used() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mode_id uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
  v_mode    record;
begin
  if v_mode_id is null then
    return null;
  end if;
  -- Lock the mode row so it cannot be switched off between this check and the commit.
  select pm.is_active, pm.is_locked into v_mode
  from public.payment_modes pm
  where pm.tenant_id = new.tenant_id and pm.id = v_mode_id
  for share;
  if not found then
    raise exception 'This payment mode does not exist for this company.' using errcode = '23503';
  end if;
  -- A payment is never recorded in a locked or switched-off mode, on any route (review P7-S1).
  if v_mode.is_locked then
    raise exception 'This payment mode is available in a later update.' using errcode = '23514';
  end if;
  if not v_mode.is_active then
    raise exception 'This payment mode is switched off.' using errcode = '23514';
  end if;
  update public.payment_modes
     set first_used_at = now()
   where tenant_id = new.tenant_id and id = v_mode_id and first_used_at is null;
  return null;
end;
$$;

comment on function app.tg_payment_mode_used() is
  'After insert on any table that records a payment mode: refuses a locked or switched-off mode, then marks the mode as used.';

-- ---------------------------------------------------------------------------
-- Built-in modes for every tenant: now (backfill) and whenever a tenant is created.
-- ---------------------------------------------------------------------------

create or replace function app.create_builtin_payment_modes(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, sort_order)
  values
    (p_tenant_id, 'Cash',           'cash',           true, true,  true,  false, 10),
    (p_tenant_id, 'UPI',            'upi',            true, false, true,  false, 20),
    (p_tenant_id, 'Card',           'card',           true, false, true,  false, 30),
    (p_tenant_id, 'Loyalty Points', 'loyalty_points', true, false, false, true,  40),
    (p_tenant_id, 'Pay Later',      'pay_later',      true, false, false, true,  50)
  on conflict do nothing;
end;
$$;

comment on function app.create_builtin_payment_modes(uuid) is
  'Creates the five built-in payment modes of a tenant. Server-side only. Idempotent.';

create or replace function app.tg_tenants_payment_modes() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.create_builtin_payment_modes(new.id);
  return null;
end;
$$;

create trigger tenants_payment_modes after insert on public.tenants
  for each row execute function app.tg_tenants_payment_modes();

select app.create_builtin_payment_modes(t.id) from public.tenants t;

-- ---------------------------------------------------------------------------
-- Row level security and grants
-- ---------------------------------------------------------------------------

alter table public.payment_modes enable row level security;

revoke all on public.payment_modes from anon, authenticated, public;
-- No delete right: users delete through public.delete_payment_mode(), which records a reason.
grant select, insert, update on public.payment_modes to authenticated;
grant all on public.payment_modes to service_role;

-- The guard runs as the caller, so its two "who is acting" helpers are callable by signed-in users
-- and server code (they only answer true or false about the caller).
revoke execute on function app.is_migration(), app.is_direct_api_role() from public, anon;
grant execute on function app.is_migration(), app.is_direct_api_role() to authenticated, service_role;

revoke execute on function public.delete_payment_mode(uuid, text) from public, anon;
grant execute on function public.delete_payment_mode(uuid, text) to authenticated, service_role;

-- Every staff member of the tenant reads the modes (needed to record a payment).
create policy payment_modes_select on public.payment_modes for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy payment_modes_insert on public.payment_modes for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));
create policy payment_modes_update on public.payment_modes for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));

-- New app functions: nobody but the server runs them directly (trigger functions still fire).
revoke execute on function
  app.tg_payment_modes_guard(),
  app.tg_payment_modes_deleted(),
  app.tg_payment_mode_used(),
  app.create_builtin_payment_modes(uuid),
  app.tg_tenants_payment_modes()
from public, anon, authenticated;
grant execute on function
  app.tg_payment_modes_guard(),
  app.tg_payment_modes_deleted(),
  app.tg_payment_mode_used(),
  app.create_builtin_payment_modes(uuid),
  app.tg_tenants_payment_modes()
to service_role;

-- The guard runs as the caller, so its two "who is acting" helpers are callable by signed-in users
-- and server code (they only answer true or false about the caller).
revoke execute on function app.is_migration(), app.is_direct_api_role() from public, anon;
grant execute on function app.is_migration(), app.is_direct_api_role() to authenticated, service_role;

revoke execute on function public.delete_payment_mode(uuid, text) from public, anon;
grant execute on function public.delete_payment_mode(uuid, text) to authenticated, service_role;
