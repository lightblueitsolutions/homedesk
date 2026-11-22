-- P1 core 2/7: permission catalogue, roles, branches, workspaces, staff and their links.
-- Tier C (schema). Phase 1 sections 4.2, 4.5, 4.6, 5.1.

-- ---------------------------------------------------------------------------
-- permission_keys: platform catalogue of permission keys (module.action). No tenant.
-- Each module adds its own keys in its own migration (Playbook 4.4 item 4).
-- ---------------------------------------------------------------------------

create table public.permission_keys (
  key         text primary key check (key ~ '^[a-z_]+\.[a-z_]+$'),
  module      text not null check (module in ('platform', 'access', 'customers', 'jobs', 'field', 'money',
                                              'loyalty', 'earnings', 'messaging', 'leads', 'insights')),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  check (split_part(key, '.', 1) = module)
);

comment on table public.permission_keys is
  'Platform catalogue of permission keys. Screen labels live in the language files under access.permissions.<key>.';

-- ---------------------------------------------------------------------------
-- roles and role_permissions (Phase 1 section 4.6)
-- ---------------------------------------------------------------------------

create table public.roles (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  name                  text not null check (char_length(btrim(name)) between 2 and 60),
  -- Built-in roles carry a fixed key; custom roles have none.
  base_key              text check (base_key in ('owner', 'branch_manager', 'receptionist', 'cashier', 'verifier', 'field_staff')),
  is_built_in           boolean not null default false,
  is_driver             boolean not null default false,
  is_active             boolean not null default true,
  copied_from_role_id   uuid,
  created_at            timestamptz not null default now(),
  created_by            uuid,
  updated_at            timestamptz,
  unique (tenant_id, id),
  check ((is_built_in and base_key is not null) or (not is_built_in and base_key is null)),
  foreign key (tenant_id, copied_from_role_id) references public.roles (tenant_id, id) on delete restrict
);

create unique index roles_tenant_name_key on public.roles (tenant_id, lower(name));
create unique index roles_tenant_base_key on public.roles (tenant_id, base_key) where is_built_in;
create index roles_copied_from_idx on public.roles (tenant_id, copied_from_role_id);

comment on table public.roles is
  'Built-in roles (fixed, cannot be edited) and custom roles (copies the Owner makes). The Owner always has every permission.';

create table public.role_permissions (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  role_id         uuid not null,
  permission_key  text not null references public.permission_keys (key) on delete restrict,
  -- full: allowed (within the branches the user can see); own: only records the user created or is
  -- assigned to; verification_only: only the verification stage.
  scope           text not null default 'full' check (scope in ('full', 'own', 'verification_only')),
  is_granted      boolean not null default true,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (role_id, permission_key),
  foreign key (tenant_id, role_id) references public.roles (tenant_id, id) on delete restrict
);

create index role_permissions_role_idx on public.role_permissions (tenant_id, role_id);
create index role_permissions_key_idx on public.role_permissions (permission_key);

comment on table public.role_permissions is
  'One row per role and permission key. Switched off with is_granted (toggle), never deleted.';

-- ---------------------------------------------------------------------------
-- workspaces (Phase 1 section 5.1, plus Ibrahim''s pending-leads toggle DL-010)
-- ---------------------------------------------------------------------------

create table public.workspaces (
  id                          uuid primary key default gen_random_uuid(),
  tenant_id                   uuid not null references public.tenants (id) on delete restrict,
  display_name                text not null check (char_length(btrim(display_name)) between 2 and 60),
  workspace_type              text not null default 'product_delivery' check (workspace_type in ('product_delivery', 'service')),
  job_number_prefix           text not null check (job_number_prefix ~ '^[A-Z]{2,4}$'),
  is_verification_required    boolean not null default false,
  proof_of_delivery           text not null default 'none' check (proof_of_delivery in ('none', 'photo', 'photo_or_note')),
  is_team_allowed             boolean not null default true,
  is_lead_worker_used         boolean not null default false,
  team_split                  text not null default 'equal' check (team_split in ('equal', 'set_percentages')),
  lead_worker_share_percent   numeric(5, 2) not null default 50 check (lead_worker_share_percent between 0 and 100),
  -- Ibrahim (DL-010): a separate "Pending lead" stage between first entry and the first stage.
  is_pending_leads_on         boolean not null default false,
  is_active                   boolean not null default true,
  sort_order                  integer not null default 0,
  created_at                  timestamptz not null default now(),
  created_by                  uuid,
  updated_at                  timestamptz,
  unique (tenant_id, id)
);

create unique index workspaces_tenant_name_key on public.workspaces (tenant_id, lower(display_name));
create unique index workspaces_tenant_prefix_key on public.workspaces (tenant_id, job_number_prefix);

comment on table public.workspaces is 'Lines of work of a tenant. At most 10 per tenant.';
comment on column public.workspaces.is_pending_leads_on is
  'When on, a first entry waits as a Pending lead until the department calls and confirms it.';

-- ---------------------------------------------------------------------------
-- branches (Phase 1 section 4.5). One level of parent and child.
-- ---------------------------------------------------------------------------

create table public.branches (
  id                                  uuid primary key default gen_random_uuid(),
  tenant_id                           uuid not null references public.tenants (id) on delete restrict,
  name                                text not null check (char_length(btrim(name)) between 2 and 80),
  trade_name                          text not null check (char_length(btrim(trade_name)) between 2 and 120),
  type_label                          text not null default 'Branch' check (char_length(btrim(type_label)) between 2 and 40),
  parent_branch_id                    uuid,
  address                             text not null check (char_length(btrim(address)) between 5 and 500),
  map_link                            text check (map_link ~ '^https://' and char_length(map_link) <= 500),
  latitude                            numeric(9, 6) check (latitude between -90 and 90),
  longitude                           numeric(9, 6) check (longitude between -180 and 180),
  pin_code                            text not null check (pin_code ~ '^[0-9]{6}$'),
  phone                               text not null check (phone ~ '^[0-9]{6,15}$'),
  google_review_link                  text check (google_review_link ~ '^https://' and char_length(google_review_link) <= 500),
  in_charge_staff_id                  uuid,
  is_in_charge_cancel_approver        boolean not null default false,
  is_in_charge_completed_editor       boolean not null default false,
  is_in_charge_cash_receiver          boolean not null default false,
  is_in_charge_day_closer             boolean not null default false,
  is_active                           boolean not null default true,
  created_at                          timestamptz not null default now(),
  created_by                          uuid,
  updated_at                          timestamptz,
  unique (tenant_id, id),
  check (parent_branch_id is distinct from id),
  -- Only a child branch has a branch in-charge.
  check (in_charge_staff_id is null or parent_branch_id is not null),
  foreign key (tenant_id, parent_branch_id) references public.branches (tenant_id, id) on delete restrict
);

create index branches_parent_idx on public.branches (tenant_id, parent_branch_id);
create unique index branches_tenant_name_key on public.branches (tenant_id, lower(name));

comment on table public.branches is
  'Locations of a tenant. A branch with a parent cannot itself be a parent. Deactivated with is_active, never deleted.';

-- Parent rules: the parent must be a top-level branch, and a branch that has children cannot get a parent.
create or replace function app.tg_branches_validate() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.parent_branch_id is not null then
    -- One parent change per tenant at a time, so two changes cannot together make a chain.
    perform 1 from public.tenants t where t.id = new.tenant_id for update;
    if exists (select 1 from public.branches p where p.id = new.parent_branch_id and p.parent_branch_id is not null) then
      raise exception 'A child branch cannot be a parent.' using errcode = '23514';
    end if;
    if exists (select 1 from public.branches c where c.parent_branch_id = new.id) then
      raise exception 'A branch that has child branches cannot get a parent.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger branches_validate before insert or update of parent_branch_id on public.branches
  for each row execute function app.tg_branches_validate();

-- ---------------------------------------------------------------------------
-- staff_profiles (Phase 1 section 4.2, 4.3)
-- ---------------------------------------------------------------------------

create table public.staff_profiles (
  id                              uuid primary key default gen_random_uuid(),
  tenant_id                       uuid not null references public.tenants (id) on delete restrict,
  -- Linked by the login module when the staff member first sets a password.
  user_id                         uuid unique references auth.users (id) on delete restrict,
  full_name                       text not null check (char_length(btrim(full_name)) between 2 and 120),
  -- Unique across all of HomeDesk (no tenant code at sign-in).
  username                        text not null check (username ~ '^[a-z0-9.-]{4,30}$'),
  mobile                          text not null check (mobile ~ '^[0-9]{6,15}$'),
  email                           text check (char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  role_id                         uuid not null,
  status                          text not null default 'active' check (status in ('active', 'locked', 'disabled')),
  disabled_at                     timestamptz,
  disabled_reason                 text check (char_length(disabled_reason) <= 500),
  is_incentive_approval_needed    boolean not null default true,
  incentive_approver_staff_id     uuid,
  has_location_history_consent    boolean not null default false,
  joined_on                       date default current_date,
  created_at                      timestamptz not null default now(),
  created_by                      uuid,
  updated_at                      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, role_id) references public.roles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, incentive_approver_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'disabled') = (disabled_at is not null))
);

create unique index staff_profiles_username_key on public.staff_profiles (username);
create index staff_profiles_role_idx on public.staff_profiles (tenant_id, role_id);
create index staff_profiles_approver_idx on public.staff_profiles (tenant_id, incentive_approver_staff_id);
create index staff_profiles_tenant_status_idx on public.staff_profiles (tenant_id, status);

comment on table public.staff_profiles is
  'Staff of a tenant. Never deleted: staff who leave are Disabled. Status changes only through the login module''s actions.';

-- Now that staff exist: branch in-charge foreign key.
alter table public.branches
  add foreign key (tenant_id, in_charge_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict;
create index branches_in_charge_idx on public.branches (tenant_id, in_charge_staff_id);

-- ---------------------------------------------------------------------------
-- Link tables (toggle lists). Switched off with a flag, never deleted.
-- ---------------------------------------------------------------------------

create table public.branch_workspaces (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  branch_id     uuid not null,
  workspace_id  uuid not null,
  is_enabled    boolean not null default true,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (branch_id, workspace_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict
);

create index branch_workspaces_branch_idx on public.branch_workspaces (tenant_id, branch_id);
create index branch_workspaces_workspace_idx on public.branch_workspaces (tenant_id, workspace_id);

comment on table public.branch_workspaces is 'Which workspaces each branch offers (toggle list on the branch).';

create table public.branch_managers (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  branch_id                 uuid not null,
  staff_id                  uuid not null,
  is_active                 boolean not null default true,
  -- "Managers who may see branch comparisons" (Phase 1 section 4.5).
  may_see_comparisons       boolean not null default false,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  unique (branch_id, staff_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index branch_managers_branch_idx on public.branch_managers (tenant_id, branch_id);
create index branch_managers_staff_idx on public.branch_managers (tenant_id, staff_id);

comment on table public.branch_managers is
  'Branch managers of a branch. A parent branch''s managers also manage its child branches.';

create table public.staff_branches (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  staff_id      uuid not null,
  branch_id     uuid not null,
  is_active     boolean not null default true,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (staff_id, branch_id),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict
);

create index staff_branches_staff_idx on public.staff_branches (tenant_id, staff_id);
create index staff_branches_branch_idx on public.staff_branches (tenant_id, branch_id);

comment on table public.staff_branches is 'Branches a staff member works in (toggle list on the staff member).';

-- ---------------------------------------------------------------------------
-- created_by -> staff_profiles on every tenant table created so far
-- ---------------------------------------------------------------------------

alter table public.tenant_settings   add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.roles             add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.role_permissions  add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.workspaces        add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.branches          add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.staff_profiles    add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.branch_workspaces add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.branch_managers   add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;
alter table public.staff_branches    add foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict;

create index tenant_settings_created_by_idx   on public.tenant_settings (tenant_id, created_by);
create index roles_created_by_idx             on public.roles (tenant_id, created_by);
create index role_permissions_created_by_idx  on public.role_permissions (tenant_id, created_by);
create index workspaces_created_by_idx        on public.workspaces (tenant_id, created_by);
create index branches_created_by_idx          on public.branches (tenant_id, created_by);
create index staff_profiles_created_by_idx    on public.staff_profiles (tenant_id, created_by);
create index branch_workspaces_created_by_idx on public.branch_workspaces (tenant_id, created_by);
create index branch_managers_created_by_idx   on public.branch_managers (tenant_id, created_by);
create index staff_branches_created_by_idx    on public.staff_branches (tenant_id, created_by);

-- ---------------------------------------------------------------------------
-- Row defaults trigger on every table above
-- ---------------------------------------------------------------------------

create trigger roles_row_defaults             before insert or update on public.roles             for each row execute function app.tg_row_defaults();
create trigger role_permissions_row_defaults  before insert or update on public.role_permissions  for each row execute function app.tg_row_defaults();
create trigger workspaces_row_defaults        before insert or update on public.workspaces        for each row execute function app.tg_row_defaults();
create trigger branches_row_defaults          before insert or update on public.branches          for each row execute function app.tg_row_defaults();
create trigger staff_profiles_row_defaults    before insert or update on public.staff_profiles    for each row execute function app.tg_row_defaults();
create trigger branch_workspaces_row_defaults before insert or update on public.branch_workspaces for each row execute function app.tg_row_defaults();
create trigger branch_managers_row_defaults   before insert or update on public.branch_managers   for each row execute function app.tg_row_defaults();
create trigger staff_branches_row_defaults    before insert or update on public.staff_branches    for each row execute function app.tg_row_defaults();

-- At most 10 workspaces per tenant (Phase 1 section 5.1). Runs after the insert (so permission
-- checks come first) and locks the tenant row so two people adding the 10th and 11th at the same
-- moment cannot both succeed.
create or replace function app.tg_workspaces_limit() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform 1 from public.tenants t where t.id = new.tenant_id for update;
  if (select count(*) from public.workspaces w where w.tenant_id = new.tenant_id) > 10 then
    raise exception 'A tenant can have at most 10 workspaces.' using errcode = '23514';
  end if;
  return null;
end;
$$;

create trigger workspaces_limit after insert on public.workspaces
  for each row execute function app.tg_workspaces_limit();

-- Link rows keep what they link: switch a link off and add a new one instead of repointing it.
-- tg_argv = the columns that can never change after insert.
create or replace function app.tg_freeze_columns() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_col text;
begin
  foreach v_col in array tg_argv loop
    if (to_jsonb(new) -> v_col) is distinct from (to_jsonb(old) -> v_col) then
      raise exception '% cannot change on %. Switch this one off and add a new one.', v_col, tg_table_name
        using errcode = '42501';
    end if;
  end loop;
  return new;
end;
$$;

create trigger role_permissions_freeze  before update on public.role_permissions  for each row execute function app.tg_freeze_columns('role_id', 'permission_key');
create trigger branch_workspaces_freeze before update on public.branch_workspaces for each row execute function app.tg_freeze_columns('branch_id', 'workspace_id');
create trigger branch_managers_freeze   before update on public.branch_managers   for each row execute function app.tg_freeze_columns('branch_id', 'staff_id');
create trigger staff_branches_freeze    before update on public.staff_branches    for each row execute function app.tg_freeze_columns('staff_id', 'branch_id');
