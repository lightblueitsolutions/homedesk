-- P4 step 1 (P4-M1): Phase 4 schema and row level security. Tier C (schema, tenant separation,
-- login and permissions, money). Cards TC-P4M1-01 to TC-P4M1-04; decisions DL-1500 to DL-1516.
--
-- What this adds (Phase 4 sections 3, 6, 7, 8, 9):
--   * platform users: the existing platform_admins table gains a platform role, Super admin or
--     Support (DL-1500). app.is_super_admin() is now true only for an active Super admin; Support
--     is view only (app.is_platform_support()).
--   * plans and plan_modules (platform lists), tenant_subscriptions (one per tenant: plan, cycle,
--     allowed branches, paid until, state), subscription_payments (append-only), tenant_module_overrides,
--     tenant_status_history (append-only), sms_price (append-only, per tenant) and
--     sms_price_defaults (append-only, platform), platform_activity_log (append-only, platform).
--   * Support reads: every read rule that lets the Super admin see tenant data gets a twin that lets
--     Support see the same rows, read only (DL-1508). Support never gets a write rule, a storage rule
--     or a write door.
--
-- No prices are seeded: plan prices, branches included and the platform SMS credit price are
-- Ibrahim's to set (DL-1503, waiting for Ibrahim). Write doors for plans, payments, overrides and
-- states come with steps 6, 7 and 8; this step adds only the rules that must hold whoever writes.

-- ===========================================================================
-- 1. Platform users: Super admin or Support (DL-1500)
-- ===========================================================================

alter table public.platform_admins
  add column platform_role text not null default 'super_admin' check (platform_role in ('super_admin', 'support')),
  add column created_by_user_id uuid references public.platform_admins (user_id) on delete restrict,
  add column deactivated_at timestamptz;

create index platform_admins_created_by_idx on public.platform_admins (created_by_user_id);

comment on table public.platform_admins is
  'Light Blue IT Solutions platform users (Phase 4 "platform_users", DL-1500): Super admin (everything) or '
  'Support (view only). Platform table (no tenant_id). Changed only through the platform user doors.';

-- The live-session check stays in front of every helper (P1 access swap): each one reads the user
-- through app.session_user_id().
create or replace function app.is_super_admin() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = (select app.session_user_id()) and pa.is_active and pa.platform_role = 'super_admin'
  )
$$;

comment on function app.is_super_admin() is
  'True for an active Super admin with a live session. Support users are NOT super admins (DL-1500).';

create or replace function app.is_platform_support() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = (select app.session_user_id()) and pa.is_active and pa.platform_role = 'support'
  )
$$;

comment on function app.is_platform_support() is
  'True for an active Support user with a live session: view only, never writes or downloads (Phase 4 section 3.1).';

create or replace function app.is_platform_user() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = (select app.session_user_id()) and pa.is_active
  )
$$;

comment on function app.is_platform_user() is 'True for an active Super admin or Support user with a live session.';

-- ===========================================================================
-- 2. Modules (Phase 4 section 6.1)
-- ===========================================================================

-- The module keys a plan or override can name. Appointments is an add-on per tenant, not a plan
-- module (section 6.4), so it lives on tenant_subscriptions.
create or replace function app.p4_module_keys() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['tenants', 'access', 'customers', 'jobs', 'recurring_orders', 'field', 'money', 'loyalty',
               'earnings', 'messaging', 'leads', 'insights']
$$;

-- Modules every plan keeps (assumption 04-1 and section 6.1: jobs cannot run without them). The
-- plan screen shows them on and locked (DL-1501).
create or replace function app.p4_required_module_keys() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['tenants', 'access', 'customers', 'jobs', 'field', 'money', 'earnings', 'messaging']
$$;

-- ===========================================================================
-- 3. Plans and plan modules (platform lists, no tenant)
-- ===========================================================================

create table public.plans (
  id                          uuid primary key default gen_random_uuid(),
  plan_key                    text not null unique check (plan_key ~ '^[a-z][a-z0-9_]{1,29}$'),
  name                        text not null unique check (char_length(btrim(name)) between 2 and 60),
  -- Null = not set yet (Ibrahim sets every number; DL-1503).
  branches_included           integer check (branches_included between 1 and 1000),
  monthly_price               numeric(14, 2) check (monthly_price >= 0),
  yearly_price                numeric(14, 2) check (yearly_price >= 0),
  extra_branch_monthly_price  numeric(14, 2) check (extra_branch_monthly_price >= 0),
  extra_branch_yearly_price   numeric(14, 2) check (extra_branch_yearly_price >= 0),
  -- Prices are in the platform's own currency (Light Blue IT Solutions bills in INR).
  currency_code               text not null default 'INR' check (currency_code ~ '^[A-Z]{3}$'),
  is_active                   boolean not null default true,
  sort_order                  integer not null default 0 check (sort_order between 0 and 1000),
  created_at                  timestamptz not null default now(),
  updated_at                  timestamptz,
  updated_by_user_id          uuid references public.platform_admins (user_id) on delete restrict
);

create index plans_updated_by_idx on public.plans (updated_by_user_id);

comment on table public.plans is
  'HomeDesk plans (Core, Growth, Full) with branches included and prices. Platform list (no tenant_id). '
  'Never deleted: a plan is switched off instead.';

create table public.plan_modules (
  plan_id     uuid not null references public.plans (id) on delete restrict,
  module_key  text not null check (module_key = any (app.p4_module_keys())),
  is_on       boolean not null,
  updated_at  timestamptz,
  primary key (plan_id, module_key)
);

comment on table public.plan_modules is
  'Which modules each plan includes: one row per plan and module (on or off). Platform list (no tenant_id).';

insert into public.plans (plan_key, name, sort_order) values
  ('core', 'Core', 1), ('growth', 'Growth', 2), ('full', 'Full', 3);

-- Section 6.1, confirmed module sets. Core: no recurring orders, loyalty, leads or full insights
-- (Core keeps the Today board and daily job sheet, which belong to Jobs; assumption 04-1).
insert into public.plan_modules (plan_id, module_key, is_on)
select p.id, m.k,
       case when p.plan_key = 'core' then m.k not in ('recurring_orders', 'loyalty', 'leads', 'insights') else true end
from public.plans p cross join unnest(app.p4_module_keys()) as m(k);

-- ===========================================================================
-- 4. Tenant subscriptions (one per tenant), payments, overrides, state history
-- ===========================================================================

create table public.tenant_subscriptions (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null unique references public.tenants (id) on delete restrict,
  plan_id                  uuid not null references public.plans (id) on delete restrict,
  billing_cycle            text not null default 'monthly' check (billing_cycle in ('monthly', 'yearly')),
  allowed_branches         integer not null default 1 check (allowed_branches between 1 and 1000),
  -- Null only for tenants made before Phase 4 (the sandbox): no automatic overdue move (DL-1504).
  paid_until               date,
  status                   text not null default 'active'
                             check (status in ('active', 'read_only', 'suspended', 'scheduled_for_removal', 'removed')),
  status_changed_at        timestamptz not null default now(),
  -- Section 6.4: Appointments add-on, switched on by the super admin; the Owner then turns it on.
  has_appointments_addon   boolean not null default false,
  -- Section 6.4: a downgrade waits for the next billing cycle.
  pending_plan_id          uuid references public.plans (id) on delete restrict,
  pending_plan_from        date,
  -- Section 7 dates (step 7 writes them).
  suspended_at             timestamptz,
  removal_scheduled_at     timestamptz,
  removed_at               timestamptz,
  removal_reason           text check (char_length(btrim(removal_reason)) between 3 and 300),
  updated_by_user_id       uuid references public.platform_admins (user_id) on delete restrict,
  created_at               timestamptz not null default now(),
  created_by               uuid,
  updated_at               timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((pending_plan_id is null) = (pending_plan_from is null))
);

create index tenant_subscriptions_plan_idx on public.tenant_subscriptions (plan_id);
create index tenant_subscriptions_pending_plan_idx on public.tenant_subscriptions (pending_plan_id);
create index tenant_subscriptions_updated_by_idx on public.tenant_subscriptions (updated_by_user_id);
create index tenant_subscriptions_created_by_idx on public.tenant_subscriptions (tenant_id, created_by);
create index tenant_subscriptions_status_idx on public.tenant_subscriptions (status, paid_until);

comment on table public.tenant_subscriptions is
  'Each tenant''s plan, billing cycle, allowed branches, paid-until date and state (Phase 4 sections 6 to 8). '
  'One row per tenant, never deleted. Every state change adds a tenant_status_history row automatically.';

-- Payments received outside HomeDesk (section 8). Append-only: a mistake is fixed by a reversal row
-- that points at the payment, never by an edit.
create table public.subscription_payments (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  entry_kind           text not null check (entry_kind in ('payment', 'reversal')),
  paid_on              date not null,
  amount               numeric(14, 2) not null check (amount > 0),
  signed_amount        numeric(14, 2) generated always as (case when entry_kind = 'payment' then amount else -amount end) stored,
  method               text not null check (char_length(btrim(method)) between 2 and 60),
  reference            text check (char_length(btrim(reference)) between 1 and 120),
  period_from          date not null,
  period_to            date not null,
  note                 text check (char_length(btrim(note)) between 3 and 300),
  reverses_payment_id  uuid,
  recorded_by_user_id  uuid not null references public.platform_admins (user_id) on delete restrict,
  -- One-time key from the screen, so a double tap or a retried request records once.
  request_key          uuid not null,
  created_at           timestamptz not null default now(),
  created_by           uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, reverses_payment_id) references public.subscription_payments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (period_to >= period_from),
  check ((entry_kind = 'reversal') = (reverses_payment_id is not null)),
  check (entry_kind = 'payment' or note is not null)
);

create index subscription_payments_tenant_idx on public.subscription_payments (tenant_id, paid_on desc);
create index subscription_payments_reverses_idx on public.subscription_payments (tenant_id, reverses_payment_id);
create index subscription_payments_recorded_by_idx on public.subscription_payments (recorded_by_user_id);
create index subscription_payments_created_by_idx on public.subscription_payments (tenant_id, created_by);
-- A payment is reversed at most once.
create unique index subscription_payments_one_reversal_uq on public.subscription_payments (tenant_id, reverses_payment_id)
  where reverses_payment_id is not null;

comment on table public.subscription_payments is
  'Subscription payments received outside HomeDesk (no invoices). Append-only: corrections are reversal rows.';

-- Per-tenant module override (section 6.3): on, off, or follow the plan. Never deleted; a change
-- is a new value on the same row and goes to the activity log.
create table public.tenant_module_overrides (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  module_key           text not null check (module_key = any (app.p4_module_keys())),
  override_state       text not null default 'from_plan' check (override_state in ('from_plan', 'on', 'off')),
  reason               text check (char_length(btrim(reason)) between 3 and 300),
  updated_by_user_id   uuid references public.platform_admins (user_id) on delete restrict,
  created_at           timestamptz not null default now(),
  created_by           uuid,
  updated_at           timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, module_key),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index tenant_module_overrides_updated_by_idx on public.tenant_module_overrides (updated_by_user_id);
create index tenant_module_overrides_created_by_idx on public.tenant_module_overrides (tenant_id, created_by);

comment on table public.tenant_module_overrides is
  'Super admin''s per-tenant module switch over the plan (on, off, or from plan). Logged; never deleted.';

-- Every state move (section 7). Append-only; written by the database itself when the state changes.
create table public.tenant_status_history (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  from_status          text check (from_status in ('active', 'read_only', 'suspended', 'scheduled_for_removal', 'removed')),
  to_status            text not null check (to_status in ('active', 'read_only', 'suspended', 'scheduled_for_removal', 'removed')),
  reason               text not null check (char_length(btrim(reason)) between 3 and 300),
  changed_by_user_id   uuid references public.platform_admins (user_id) on delete restrict,
  changed_by_kind      text not null check (changed_by_kind in ('super_admin', 'system')),
  created_at           timestamptz not null default now(),
  created_by           uuid,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((changed_by_kind = 'super_admin') = (changed_by_user_id is not null))
);

create index tenant_status_history_tenant_idx on public.tenant_status_history (tenant_id, created_at desc);
create index tenant_status_history_changed_by_idx on public.tenant_status_history (changed_by_user_id);
create index tenant_status_history_created_by_idx on public.tenant_status_history (tenant_id, created_by);

comment on table public.tenant_status_history is 'Every tenant state change, who made it and why. Append-only.';

-- ===========================================================================
-- 5. SMS credit price (section 9): per tenant (history) and the platform default (history)
-- ===========================================================================

create table public.sms_price (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  price_per_credit     numeric(14, 2) not null check (price_per_credit >= 0),
  note                 text check (char_length(btrim(note)) between 3 and 300),
  set_by_user_id       uuid not null references public.platform_admins (user_id) on delete restrict,
  request_key          uuid not null,
  created_at           timestamptz not null default now(),
  created_by           uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index sms_price_tenant_idx on public.sms_price (tenant_id, created_at desc);
create index sms_price_set_by_idx on public.sms_price (set_by_user_id);
create index sms_price_created_by_idx on public.sms_price (tenant_id, created_by);

comment on table public.sms_price is
  'A tenant''s own SMS credit price; the newest row applies. None = the platform default. Append-only.';

create table public.sms_price_defaults (
  id                   uuid primary key default gen_random_uuid(),
  price_per_credit     numeric(14, 2) not null check (price_per_credit >= 0),
  currency_code        text not null default 'INR' check (currency_code ~ '^[A-Z]{3}$'),
  note                 text check (char_length(btrim(note)) between 3 and 300),
  set_by_user_id       uuid not null references public.platform_admins (user_id) on delete restrict,
  created_at           timestamptz not null default now()
);

create index sms_price_defaults_time_idx on public.sms_price_defaults (created_at desc);
create index sms_price_defaults_set_by_idx on public.sms_price_defaults (set_by_user_id);

comment on table public.sms_price_defaults is
  'Platform default SMS credit price (set by Ibrahim; none yet, DL-1507); the newest row applies. Append-only.';

-- ===========================================================================
-- 6. Platform activity log: platform actions that belong to no tenant (plans, platform users,
--    default prices). Tenant actions keep going to activity_log with actor "super_admin".
-- ===========================================================================

create table public.platform_activity_log (
  id              uuid primary key default gen_random_uuid(),
  created_at      timestamptz not null default now(),
  actor_user_id   uuid references public.platform_admins (user_id) on delete restrict,
  action          text not null check (action ~ '^[a-z_]+\.[a-z_]+\.[a-z_]+$'),
  record_type     text not null check (record_type ~ '^[a-z_]+$'),
  record_id       uuid,
  old_values      jsonb,
  new_values      jsonb,
  ip_address      inet
);

create index platform_activity_log_time_idx on public.platform_activity_log (created_at desc);
create index platform_activity_log_actor_idx on public.platform_activity_log (actor_user_id);
create index platform_activity_log_record_idx on public.platform_activity_log (record_type, record_id);

comment on table public.platform_activity_log is
  'Who changed a plan, a platform user or a platform price, when, from where. Append-only.';

create or replace function app.log_platform_activity(
  p_action text, p_record_type text, p_record_id uuid, p_old jsonb, p_new jsonb
) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.platform_activity_log (actor_user_id, action, record_type, record_id, old_values, new_values, ip_address)
  values ((select pa.user_id from public.platform_admins pa where pa.user_id = app.session_user_id()),
          p_action, p_record_type, p_record_id, p_old, p_new, app.request_ip());
end;
$$;

-- ===========================================================================
-- 7. Rules the database keeps, whoever writes
-- ===========================================================================

-- Append-only tables.
do $$
declare
  t text;
begin
  foreach t in array array['subscription_payments', 'tenant_status_history', 'sms_price', 'sms_price_defaults',
                           'platform_activity_log']
  loop
    execute format('create trigger %I before update or delete on public.%I for each row execute function app.tg_refuse_change()',
                   t || '_refuse_change', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function app.tg_refuse_change()',
                   t || '_refuse_truncate', t);
  end loop;
end;
$$;

-- Never deleted: plans, plan modules, subscriptions, overrides (switched off or set back to the plan).
do $$
declare
  t text;
begin
  foreach t in array array['plans', 'plan_modules', 'tenant_subscriptions', 'tenant_module_overrides']
  loop
    execute format('create trigger %I before delete on public.%I for each row execute function app.tg_refuse_change()',
                   t || '_refuse_delete', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function app.tg_refuse_change()',
                   t || '_refuse_truncate', t);
  end loop;
end;
$$;

-- Row defaults and the tenant activity log.
create trigger tenant_subscriptions_row_defaults before insert or update on public.tenant_subscriptions
  for each row execute function app.tg_row_defaults();
create trigger tenant_subscriptions_activity after insert or update on public.tenant_subscriptions
  for each row execute function app.tg_activity_log('platform.subscription', 'removal_reason');
create trigger subscription_payments_row_defaults before insert on public.subscription_payments
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger subscription_payments_activity after insert on public.subscription_payments
  for each row execute function app.tg_activity_log('platform.subscription_payment', 'reference,note');
create trigger tenant_module_overrides_row_defaults before insert or update on public.tenant_module_overrides
  for each row execute function app.tg_row_defaults();
create trigger tenant_module_overrides_activity after insert or update on public.tenant_module_overrides
  for each row execute function app.tg_activity_log('platform.module_override');
create trigger tenant_status_history_row_defaults before insert on public.tenant_status_history
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger sms_price_row_defaults before insert on public.sms_price
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger sms_price_activity after insert on public.sms_price
  for each row execute function app.tg_activity_log('platform.sms_price');

-- Plans and plan modules keep their own time stamp.
create or replace function app.tg_p4_touch() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger plans_touch before update on public.plans for each row execute function app.tg_p4_touch();
create trigger plan_modules_touch before update on public.plan_modules for each row execute function app.tg_p4_touch();

-- A required module can never be off in a plan or by an override (DL-1501); plan keys never change.
create or replace function app.tg_p4_module_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_table_name = 'plan_modules' then
    if not new.is_on and new.module_key = any (app.p4_required_module_keys()) then
      raise exception 'Module % is part of every plan.', new.module_key using errcode = '23514';
    end if;
    if tg_op = 'UPDATE' and (new.plan_id, new.module_key) is distinct from (old.plan_id, old.module_key) then
      raise exception 'A plan module row cannot move.' using errcode = '42501';
    end if;
  elsif tg_table_name = 'tenant_module_overrides' then
    if new.override_state = 'off' and new.module_key = any (app.p4_required_module_keys()) then
      raise exception 'Module % is part of every plan.', new.module_key using errcode = '23514';
    end if;
    if tg_op = 'UPDATE' and new.module_key is distinct from old.module_key then
      raise exception 'An override cannot change module.' using errcode = '42501';
    end if;
  elsif tg_table_name = 'plans' then
    if tg_op = 'UPDATE' and new.plan_key is distinct from old.plan_key then
      raise exception 'A plan key never changes.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger plan_modules_guard before insert or update on public.plan_modules
  for each row execute function app.tg_p4_module_guard();
create trigger tenant_module_overrides_guard before insert or update on public.tenant_module_overrides
  for each row execute function app.tg_p4_module_guard();
create trigger plans_guard before update on public.plans
  for each row execute function app.tg_p4_module_guard();

-- Subscriptions: the tenant never moves; "removed" is final; every state change is written to
-- tenant_status_history in the same step (reason from the door through app.p4_status_reason, or
-- "Not given"). Security definer only so it can write the history row; the writer is still read
-- from the live session.
create or replace function app.tg_tenant_subscriptions_state() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_reason text := coalesce(nullif(btrim(current_setting('app.p4_status_reason', true)), ''), 'Not given');
  v_by     uuid := (select pa.user_id from public.platform_admins pa where pa.user_id = app.session_user_id());
begin
  if tg_op = 'INSERT' then
    new.status_changed_at := now();
    insert into public.tenant_status_history (tenant_id, from_status, to_status, reason, changed_by_user_id, changed_by_kind)
    values (new.tenant_id, null, new.status, case when v_reason = 'Not given' then 'Subscription created' else v_reason end,
            v_by, case when v_by is null then 'system' else 'super_admin' end);
    return new;
  end if;
  if old.status = 'removed' and new is distinct from old then
    raise exception 'A removed tenant''s subscription never changes.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    new.status_changed_at := now();
    insert into public.tenant_status_history (tenant_id, from_status, to_status, reason, changed_by_user_id, changed_by_kind)
    values (new.tenant_id, old.status, new.status, v_reason, v_by, case when v_by is null then 'system' else 'super_admin' end);
  else
    new.status_changed_at := old.status_changed_at;
  end if;
  return new;
end;
$$;

create trigger tenant_subscriptions_state before insert or update on public.tenant_subscriptions
  for each row execute function app.tg_tenant_subscriptions_state();

-- A reversal must match the payment it reverses (same tenant, same amount; a reversal is never reversed).
create or replace function app.tg_subscription_payments_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_orig public.subscription_payments%rowtype;
begin
  if new.entry_kind = 'reversal' then
    select * into v_orig from public.subscription_payments
    where tenant_id = new.tenant_id and id = new.reverses_payment_id;
    if not found or v_orig.entry_kind <> 'payment' then
      raise exception 'Only a payment can be reversed.' using errcode = '23514';
    end if;
    if new.amount <> v_orig.amount then
      raise exception 'A reversal is for the full amount of the payment.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger subscription_payments_guard before insert on public.subscription_payments
  for each row execute function app.tg_subscription_payments_guard();

-- Every tenant has a subscription row from the moment it exists. A tenant made outside the
-- onboarding door (seed, sandbox) starts on the Full plan, active, with no paid-until date, so no
-- module disappears from it (DL-1504). The onboarding door (step 4) sets the real values.
create or replace function app.p4_tenant_defaults(p_tenant_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.tenant_subscriptions (tenant_id, plan_id, billing_cycle, allowed_branches)
  select p_tenant_id, p.id, 'monthly',
         greatest(1, (select count(*)::int from public.branches b where b.tenant_id = p_tenant_id and b.is_active))
  from public.plans p where p.plan_key = 'full'
  on conflict (tenant_id) do nothing;
  insert into public.tenant_module_overrides (tenant_id, module_key)
  select p_tenant_id, k from unnest(app.p4_module_keys()) as k
  on conflict (tenant_id, module_key) do nothing;
end;
$$;

create or replace function app.tg_p4_tenant_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.p4_tenant_defaults(new.tenant_id);
  return null;
end;
$$;

create trigger tenant_settings_p4_defaults after insert on public.tenant_settings
  for each row execute function app.tg_p4_tenant_defaults();

select app.p4_tenant_defaults(t.id) from public.tenants t;

-- ===========================================================================
-- 8. Row level security
--    Platform lists and the platform log: platform users read; nobody writes directly.
--    Tenant tables: the tenant's Owner reads their own (plan, payments, state; never other
--    tenants'); Super admin and Support read all. Nobody writes directly: steps 4 to 8 add
--    server-only doors that check the Super admin in the database.
-- ===========================================================================

do $$
declare
  t text;
begin
  foreach t in array array['plans', 'plan_modules', 'tenant_subscriptions', 'subscription_payments',
                           'tenant_module_overrides', 'tenant_status_history', 'sms_price', 'sms_price_defaults',
                           'platform_activity_log']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on public.%I to authenticated, service_role', t);
  end loop;
end;
$$;

create policy plans_select on public.plans for select to authenticated
  using ((select app.is_platform_user()));
create policy plan_modules_select on public.plan_modules for select to authenticated
  using ((select app.is_platform_user()));
create policy sms_price_defaults_select on public.sms_price_defaults for select to authenticated
  using ((select app.is_platform_user()));
-- The platform log: Super admin only (it names platform users and addresses).
create policy platform_activity_log_select on public.platform_activity_log for select to authenticated
  using ((select app.is_super_admin()));

do $$
declare
  t text;
begin
  foreach t in array array['tenant_subscriptions', 'subscription_payments', 'tenant_module_overrides',
                           'tenant_status_history', 'sms_price']
  loop
    execute format(
      'create policy %I on public.%I for select to authenticated using '
      '((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))',
      t || '_select', t);
  end loop;
end;
$$;

-- ===========================================================================
-- 9. Support reads what the Super admin reads, and nothing more (DL-1508)
--    For every read rule on a public table that lets the Super admin in, a twin read rule lets
--    Support in on the same terms. Each twin is "is Support AND (the source rule with Super admin
--    read as Support)", so it is false at once for every company user: it can never give company
--    staff anything, and a later change to the company part of the source rule cannot be undone
--    by a stale copy. Only SELECT twins are made, so Support can never insert, change or delete
--    a row. Storage (files) is left out on purpose: Support cannot download. The platform users
--    list, the platform log and the SMS texts stay Super admin only (DL-1509).
--    The function re-syncs: it drops every twin it made before (marked by the policy comment)
--    and builds them again from the rules as they are now, so twins of changed, renamed or
--    dropped rules never linger. Any later migration that adds or changes a read rule which lets
--    the Super admin in must end with `select app.p4_mirror_support_reads();`, and so must any
--    migration that lands on the hosted database after this one with an older number (DL-1508).
-- ===========================================================================

create or replace function app.p4_mirror_support_reads() returns integer
language plpgsql
set search_path = ''
as $$
declare
  r       record;
  v_qual  text;
  v_name  text;
  v_count integer := 0;
begin
  -- 1. Drop every twin made before.
  for r in
    select c.relname as tablename, pol.polname as policyname
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    join pg_catalog.pg_description d
      on d.objoid = pol.oid and d.classoid = 'pg_catalog.pg_policy'::regclass and d.objsubid = 0
    where n.nspname = 'public' and d.description = 'p4 support twin'
  loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;

  -- 2. Build them again from the rules as they are now.
  for r in
    select p.tablename, p.policyname, p.qual
    from pg_policies p
    where p.schemaname = 'public'
      and p.cmd in ('SELECT', 'ALL')
      and p.permissive = 'PERMISSIVE'
      and p.qual like '%app.is_super_admin()%'
      and p.tablename not in ('platform_admins', 'platform_activity_log', 'sms_templates')
  loop
    v_name := left(r.policyname, 50) || '_support';
    v_qual := replace(r.qual, 'app.is_super_admin()', 'app.is_platform_support()');
    execute format(
      'create policy %I on public.%I for select to authenticated using ((select app.is_platform_support()) and (%s))',
      v_name, r.tablename, v_qual);
    execute format('comment on policy %I on public.%I is %L', v_name, r.tablename, 'p4 support twin');
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

comment on function app.p4_mirror_support_reads() is
  'Re-syncs the read-only Support twin of every Super admin read rule on public tables: drops the old twins, builds each as "is Support and (source rule)" (DL-1508). Run by migrations only.';

select app.p4_mirror_support_reads();

-- ===========================================================================
-- 10. Rights on the new functions
-- ===========================================================================

revoke execute on function
  app.is_platform_support(), app.is_platform_user(), app.p4_module_keys(), app.p4_required_module_keys(),
  app.log_platform_activity(text, text, uuid, jsonb, jsonb), app.tg_p4_touch(), app.tg_p4_module_guard(),
  app.tg_tenant_subscriptions_state(), app.tg_subscription_payments_guard(), app.p4_tenant_defaults(uuid),
  app.tg_p4_tenant_defaults(), app.p4_mirror_support_reads()
from public, anon;
-- Read helpers are used inside read rules, so signed-in users run them; they reveal only "am I".
grant execute on function app.is_platform_support(), app.is_platform_user(), app.p4_module_keys(),
  app.p4_required_module_keys(), app.tg_p4_touch(), app.tg_p4_module_guard(), app.tg_tenant_subscriptions_state(),
  app.tg_subscription_payments_guard(), app.tg_p4_tenant_defaults()
to authenticated, service_role;
revoke execute on function app.log_platform_activity(text, text, uuid, jsonb, jsonb), app.p4_tenant_defaults(uuid),
  app.p4_mirror_support_reads()
from authenticated;
grant execute on function app.log_platform_activity(text, text, uuid, jsonb, jsonb), app.p4_tenant_defaults(uuid),
  app.p4_mirror_support_reads()
to service_role;
