-- P1-M2 settings 1/2: stages, custom fields, Quick Entry buttons, transport options, vehicles,
-- external drivers, message templates, and the default rows each new workspace or tenant gets.
-- Tier C (schema). Phase 1 section 5.2 to 5.7. Payment modes are NOT here (separate Opus thread).
--
-- Rules shared by every table here: required tenant_id, composite foreign keys, nothing is ever
-- deleted (switch it off), row defaults and activity log triggers. Policies are in the next file.

-- ---------------------------------------------------------------------------
-- workspace_stages (5.2). Ibrahim: tenants define as many stages as they like.
-- Three system rows exist in every workspace and cannot be removed, hidden or re-tagged:
--   New (always first), Completed (the delivered stage, always the last of the flow),
--   Cancelled (where cancellations and the daily auto-cancel of pending first entries land).
-- Everything between New and Completed is the tenant's own. There is no minimum of middle stages.
-- Pending lead is not a stage row: it is the workspace switch (is_pending_leads_on).
-- ---------------------------------------------------------------------------

create table public.workspace_stages (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  workspace_id  uuid not null,
  name          text not null check (char_length(btrim(name)) between 2 and 40),
  tag           text not null check (tag in ('new', 'verification', 'ready', 'dispatched', 'in_progress', 'on_hold', 'completed', 'cancelled')),
  colour        text not null default 'blue' check (colour in ('blue', 'green', 'amber', 'red', 'purple', 'teal', 'pink', 'grey')),
  sort_order    integer not null,
  is_hidden     boolean not null default false,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, workspace_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- New is fixed first, Completed and Cancelled fixed last; every other stage sits between.
  -- Places 1 to 9 are reserved so nothing of the company's own can come before Verification (place 5).
  check ((tag = 'new' and sort_order = 0)
      or (tag = 'verification' and sort_order = 5)
      or (tag = 'completed' and sort_order = 999999)
      or (tag = 'cancelled' and sort_order = 1000000)
      or (tag not in ('new', 'verification', 'completed', 'cancelled') and sort_order between 10 and 999998)),
  check (not (is_hidden and tag in ('new', 'completed', 'cancelled')))
);

create unique index workspace_stages_name_key on public.workspace_stages (tenant_id, workspace_id, lower(name));
create unique index workspace_stages_one_new_key on public.workspace_stages (workspace_id) where tag = 'new';
create unique index workspace_stages_one_completed_key on public.workspace_stages (workspace_id) where tag = 'completed';
create unique index workspace_stages_one_cancelled_key on public.workspace_stages (workspace_id) where tag = 'cancelled';
create unique index workspace_stages_one_verification_key on public.workspace_stages (workspace_id) where tag = 'verification';
create index workspace_stages_workspace_idx on public.workspace_stages (tenant_id, workspace_id, sort_order);
create index workspace_stages_created_by_idx on public.workspace_stages (tenant_id, created_by);

comment on table public.workspace_stages is
  'Ordered stages of a workspace. New, Completed and Cancelled always exist; the tenant adds any number of stages between. Never deleted: hide instead.';

-- ---------------------------------------------------------------------------
-- workspace_custom_fields (5.3). At most 15 switched-on fields per workspace.
-- ---------------------------------------------------------------------------

create table public.workspace_custom_fields (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  workspace_id              uuid not null,
  label                     text not null check (char_length(btrim(label)) between 2 and 60),
  field_type                text not null default 'text' check (field_type in ('text', 'long_text', 'number', 'money', 'date', 'dropdown', 'toggle', 'photo')),
  options                   text[] check (options is null or (cardinality(options) between 1 and 30)),
  -- Null means "Never".
  required_before_stage_id  uuid,
  is_visible_to_field       boolean not null default true,
  is_active                 boolean not null default true,
  sort_order                integer not null default 0,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id, required_before_stage_id) references public.workspace_stages (tenant_id, workspace_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((field_type = 'dropdown') = (options is not null))
);

create unique index workspace_custom_fields_label_key on public.workspace_custom_fields (tenant_id, workspace_id, lower(label));
create index workspace_custom_fields_workspace_idx on public.workspace_custom_fields (tenant_id, workspace_id, sort_order);
create index workspace_custom_fields_stage_idx on public.workspace_custom_fields (tenant_id, workspace_id, required_before_stage_id);
create index workspace_custom_fields_created_by_idx on public.workspace_custom_fields (tenant_id, created_by);

comment on table public.workspace_custom_fields is
  'Extra fields on the job sheet of one workspace. Never deleted: switch off. Maximum 15 switched on per workspace.';

-- ---------------------------------------------------------------------------
-- quick_entry_buttons (5.4) and the branches each one is shown in. Up to 3 switched on per workspace.
-- ---------------------------------------------------------------------------

create table public.quick_entry_buttons (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  workspace_id    uuid not null,
  label           text not null check (char_length(btrim(label)) between 1 and 20),
  colour          text not null default 'blue' check (colour in ('blue', 'green', 'amber', 'red', 'purple', 'teal', 'pink', 'grey')),
  icon            text not null default 'zap' check (icon in (
                    'zap', 'phone', 'truck', 'package', 'shopping-bag', 'house', 'clipboard-list', 'calendar',
                    'clock', 'map-pin', 'user', 'users', 'star', 'bell', 'wrench', 'droplet', 'thermometer',
                    'scissors', 'car', 'bike', 'box', 'gift', 'credit-card', 'message-circle', 'shield', 'tag',
                    'flag', 'camera', 'key', 'mail')),
  pre_filled_note text check (char_length(pre_filled_note) <= 300),
  is_active       boolean not null default true,
  sort_order      integer not null default 0,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create unique index quick_entry_buttons_label_key on public.quick_entry_buttons (tenant_id, workspace_id, lower(label));
create index quick_entry_buttons_workspace_idx on public.quick_entry_buttons (tenant_id, workspace_id, sort_order);
create index quick_entry_buttons_created_by_idx on public.quick_entry_buttons (tenant_id, created_by);

create table public.quick_entry_button_branches (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  button_id   uuid not null,
  branch_id   uuid not null,
  is_enabled  boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (button_id, branch_id),
  foreign key (tenant_id, button_id) references public.quick_entry_buttons (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index quick_entry_button_branches_button_idx on public.quick_entry_button_branches (tenant_id, button_id);
create index quick_entry_button_branches_branch_idx on public.quick_entry_button_branches (tenant_id, branch_id);
create index quick_entry_button_branches_created_by_idx on public.quick_entry_button_branches (tenant_id, created_by);

comment on table public.quick_entry_buttons is 'One-tap first entry buttons of a workspace. Up to 3 switched on per workspace.';
comment on table public.quick_entry_button_branches is 'Toggle list: the branches where a Quick Entry button is shown.';

-- ---------------------------------------------------------------------------
-- transport_options (5.6)
-- ---------------------------------------------------------------------------

create table public.transport_options (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  name          text not null check (char_length(btrim(name)) between 2 and 60),
  needs_driver  boolean not null default false,
  is_external   boolean not null default false,
  is_active     boolean not null default true,
  sort_order    integer not null default 0,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create unique index transport_options_name_key on public.transport_options (tenant_id, lower(name));
create index transport_options_created_by_idx on public.transport_options (tenant_id, created_by);

comment on table public.transport_options is 'How a field person reaches a job. Defaults: own bike, company vehicle, cab, public transport, external driver.';

-- ---------------------------------------------------------------------------
-- vehicles and external drivers (5.6), each with a branch toggle list
-- ---------------------------------------------------------------------------

create table public.vehicles (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  name            text not null check (char_length(btrim(name)) between 2 and 60),
  vehicle_number  text not null check (vehicle_number ~ '^[A-Z0-9][A-Z0-9 -]{2,18}[A-Z0-9]$'),
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

-- "KL 07 AB 1234" and "KL07-AB1234" are the same vehicle.
create unique index vehicles_number_key on public.vehicles (tenant_id, regexp_replace(vehicle_number, '[^A-Z0-9]', '', 'g'));
create index vehicles_created_by_idx on public.vehicles (tenant_id, created_by);

create table public.vehicle_branches (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  vehicle_id  uuid not null,
  branch_id   uuid not null,
  is_enabled  boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (vehicle_id, branch_id),
  foreign key (tenant_id, vehicle_id) references public.vehicles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index vehicle_branches_vehicle_idx on public.vehicle_branches (tenant_id, vehicle_id);
create index vehicle_branches_branch_idx on public.vehicle_branches (tenant_id, branch_id);
create index vehicle_branches_created_by_idx on public.vehicle_branches (tenant_id, created_by);

create table public.external_drivers (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  name            text not null check (char_length(btrim(name)) between 2 and 120),
  phone           text not null check (phone ~ '^[0-9]{6,15}$'),
  vehicle_number  text not null check (vehicle_number ~ '^[A-Z0-9][A-Z0-9 -]{2,18}[A-Z0-9]$'),
  -- Typed by the tenant, for example "Auto-rickshaw". Never built in.
  vehicle_type    text check (char_length(btrim(vehicle_type)) between 2 and 60),
  notes           text check (char_length(notes) <= 1000),
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index external_drivers_created_by_idx on public.external_drivers (tenant_id, created_by);
create index external_drivers_phone_idx on public.external_drivers (tenant_id, phone);

create table public.external_driver_branches (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  driver_id   uuid not null,
  branch_id   uuid not null,
  is_enabled  boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (driver_id, branch_id),
  foreign key (tenant_id, driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index external_driver_branches_driver_idx on public.external_driver_branches (tenant_id, driver_id);
create index external_driver_branches_branch_idx on public.external_driver_branches (tenant_id, branch_id);
create index external_driver_branches_created_by_idx on public.external_driver_branches (tenant_id, created_by);

comment on table public.vehicles is 'Company vehicles. Vehicle number is unique per tenant ignoring spaces and dashes. Never deleted: switch off.';
comment on table public.external_drivers is 'Drivers hired from outside. They have no sign-in. Never deleted: switch off.';

-- ---------------------------------------------------------------------------
-- message_templates (5.7), per workspace
-- ---------------------------------------------------------------------------

create table public.message_templates (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  workspace_id  uuid not null,
  name          text not null check (char_length(btrim(name)) between 2 and 80),
  when_used     text not null default 'custom' check (when_used in (
                  'job_received', 'dispatched_tracking', 'completed_rating', 'verification_needed', 'cancelled', 'custom')),
  message_text  text not null check (char_length(btrim(message_text)) between 1 and 1000),
  is_active     boolean not null default true,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create unique index message_templates_name_key on public.message_templates (tenant_id, workspace_id, lower(name));
-- One switched-on template per automatic event; any number of custom ones.
create unique index message_templates_one_active_per_event_key
  on public.message_templates (tenant_id, workspace_id, when_used) where is_active and when_used <> 'custom';
create index message_templates_workspace_idx on public.message_templates (tenant_id, workspace_id);
create index message_templates_created_by_idx on public.message_templates (tenant_id, created_by);

comment on table public.message_templates is 'Messages sent to customers, per workspace. Only the listed placeholders are allowed.';

-- ---------------------------------------------------------------------------
-- Row defaults and column freezes
-- ---------------------------------------------------------------------------

create trigger workspace_stages_row_defaults          before insert or update on public.workspace_stages          for each row execute function app.tg_row_defaults();
create trigger workspace_custom_fields_row_defaults   before insert or update on public.workspace_custom_fields   for each row execute function app.tg_row_defaults();
create trigger quick_entry_buttons_row_defaults       before insert or update on public.quick_entry_buttons       for each row execute function app.tg_row_defaults();
create trigger quick_entry_button_branches_row_defaults before insert or update on public.quick_entry_button_branches for each row execute function app.tg_row_defaults();
create trigger transport_options_row_defaults         before insert or update on public.transport_options         for each row execute function app.tg_row_defaults();
create trigger vehicles_row_defaults                  before insert or update on public.vehicles                  for each row execute function app.tg_row_defaults();
create trigger vehicle_branches_row_defaults          before insert or update on public.vehicle_branches          for each row execute function app.tg_row_defaults();
create trigger external_drivers_row_defaults          before insert or update on public.external_drivers          for each row execute function app.tg_row_defaults();
create trigger external_driver_branches_row_defaults  before insert or update on public.external_driver_branches  for each row execute function app.tg_row_defaults();
create trigger message_templates_row_defaults         before insert or update on public.message_templates         for each row execute function app.tg_row_defaults();

create trigger workspace_stages_freeze        before update on public.workspace_stages        for each row execute function app.tg_freeze_columns('workspace_id', 'tag');
create trigger workspace_custom_fields_freeze before update on public.workspace_custom_fields for each row execute function app.tg_freeze_columns('workspace_id', 'field_type');
create trigger quick_entry_buttons_freeze     before update on public.quick_entry_buttons     for each row execute function app.tg_freeze_columns('workspace_id');
create trigger quick_entry_button_branches_freeze before update on public.quick_entry_button_branches for each row execute function app.tg_freeze_columns('button_id', 'branch_id');
create trigger vehicle_branches_freeze        before update on public.vehicle_branches        for each row execute function app.tg_freeze_columns('vehicle_id', 'branch_id');
create trigger external_driver_branches_freeze before update on public.external_driver_branches for each row execute function app.tg_freeze_columns('driver_id', 'branch_id');
create trigger message_templates_freeze       before update on public.message_templates       for each row execute function app.tg_freeze_columns('workspace_id');

-- Activity log (Build Brief: every change recorded). Link rows carry branch_id for branch filtering.
create trigger workspace_stages_activity        after insert or update on public.workspace_stages        for each row execute function app.tg_activity_log('settings.stage');
create trigger workspace_custom_fields_activity after insert or update on public.workspace_custom_fields for each row execute function app.tg_activity_log('settings.custom_field');
create trigger quick_entry_buttons_activity     after insert or update on public.quick_entry_buttons     for each row execute function app.tg_activity_log('settings.quick_entry_button');
create trigger quick_entry_button_branches_activity after insert or update on public.quick_entry_button_branches for each row execute function app.tg_activity_log('settings.quick_entry_branch');
create trigger transport_options_activity       after insert or update on public.transport_options       for each row execute function app.tg_activity_log('settings.transport_option');
create trigger vehicles_activity                after insert or update on public.vehicles                for each row execute function app.tg_activity_log('settings.vehicle');
create trigger vehicle_branches_activity        after insert or update on public.vehicle_branches        for each row execute function app.tg_activity_log('settings.vehicle_branch');
create trigger external_drivers_activity        after insert or update on public.external_drivers        for each row execute function app.tg_activity_log('settings.external_driver', 'phone');
create trigger external_driver_branches_activity after insert or update on public.external_driver_branches for each row execute function app.tg_activity_log('settings.external_driver_branch');
create trigger message_templates_activity       after insert or update on public.message_templates       for each row execute function app.tg_activity_log('settings.message_template');

-- ---------------------------------------------------------------------------
-- Normalise vehicle numbers: upper case, single spaces.
-- ---------------------------------------------------------------------------

create or replace function app.tg_normalise_vehicle_number() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.vehicle_number := upper(regexp_replace(btrim(new.vehicle_number), '\s+', ' ', 'g'));
  return new;
end;
$$;

create trigger vehicles_normalise_number         before insert or update of vehicle_number on public.vehicles         for each row execute function app.tg_normalise_vehicle_number();
create trigger external_drivers_normalise_number before insert or update of vehicle_number on public.external_drivers for each row execute function app.tg_normalise_vehicle_number();

-- ---------------------------------------------------------------------------
-- Stage rules for signed-in users. The three system stages and the verification stage are made
-- and kept by the database (workspace defaults below); users add, rename, recolour, reorder and
-- hide only their own in-between stages.
-- ---------------------------------------------------------------------------

create or replace function app.tg_workspace_stages_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not app.is_untrusted() or app.is_super_admin() then
    return new;
  end if;
  if new.tag <> 'verification' and lower(btrim(new.name)) = 'verification' then
    raise exception 'The name Verification is kept for the Verification stage.' using errcode = '23514';
  end if;
  if tg_op = 'INSERT' then
    if new.tag in ('new', 'completed', 'cancelled', 'verification') then
      raise exception 'The New, Completed, Cancelled and Verification stages are managed by the system.' using errcode = '42501';
    end if;
  else
    if old.tag in ('new', 'completed', 'cancelled', 'verification') then
      if new.sort_order is distinct from old.sort_order then
        raise exception 'This stage has a fixed place and cannot be moved.' using errcode = '42501';
      end if;
      if new.is_hidden is distinct from old.is_hidden then
        raise exception 'This stage cannot be hidden. Verification follows the workspace Verification switch.' using errcode = '42501';
      end if;
    end if;
  end if;
  return new;
end;
$$;

create trigger workspace_stages_guard before insert or update on public.workspace_stages
  for each row execute function app.tg_workspace_stages_guard();

-- A field can be required before a stage that jobs really pass through: not New, not Cancelled
-- (that would block cancelling) and not a hidden stage.
create or replace function app.tg_custom_fields_stage_check() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.required_before_stage_id is not null and exists (
       select 1 from public.workspace_stages s
       where s.id = new.required_before_stage_id and (s.tag in ('new', 'cancelled') or s.is_hidden)) then
    raise exception 'A field cannot be required before the New or Cancelled stage, or before a hidden stage.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger workspace_custom_fields_stage_check before insert or update of required_before_stage_id on public.workspace_custom_fields
  for each row execute function app.tg_custom_fields_stage_check();

-- ---------------------------------------------------------------------------
-- Limits: 15 custom fields and 3 Quick Entry buttons per workspace (switched on). Lock the
-- workspace row so two people adding at the same moment cannot both pass.
-- ---------------------------------------------------------------------------

create or replace function app.tg_custom_fields_limit() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_active then
    perform 1 from public.workspaces w where w.id = new.workspace_id for update;
    if (select count(*) from public.workspace_custom_fields f
        where f.workspace_id = new.workspace_id and f.is_active) > 15 then
      raise exception 'A workspace can have at most 15 custom fields switched on.' using errcode = '23514';
    end if;
  end if;
  return null;
end;
$$;

create trigger workspace_custom_fields_limit after insert or update of is_active on public.workspace_custom_fields
  for each row execute function app.tg_custom_fields_limit();

create or replace function app.tg_quick_entry_limit() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_active then
    perform 1 from public.workspaces w where w.id = new.workspace_id for update;
    if (select count(*) from public.quick_entry_buttons b
        where b.workspace_id = new.workspace_id and b.is_active) > 3 then
      raise exception 'A workspace can have at most 3 Quick Entry buttons switched on.' using errcode = '23514';
    end if;
  end if;
  return null;
end;
$$;

create trigger quick_entry_buttons_limit after insert or update of is_active on public.quick_entry_buttons
  for each row execute function app.tg_quick_entry_limit();

-- A new button is shown in every branch that offers its workspace (default, Phase 1 section 5.4).
create or replace function app.tg_quick_entry_default_branches() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.quick_entry_button_branches (tenant_id, button_id, branch_id)
  select new.tenant_id, new.id, bw.branch_id
  from public.branch_workspaces bw
  where bw.workspace_id = new.workspace_id and bw.is_enabled
  on conflict (button_id, branch_id) do nothing;
  return null;
end;
$$;

create trigger quick_entry_buttons_default_branches after insert on public.quick_entry_buttons
  for each row execute function app.tg_quick_entry_default_branches();

-- A button is shown only in branches that offer its workspace.
create or replace function app.tg_quick_entry_branch_check() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_enabled and not exists (
       select 1 from public.quick_entry_buttons b
       join public.branch_workspaces bw on bw.workspace_id = b.workspace_id and bw.branch_id = new.branch_id and bw.is_enabled
       where b.id = new.button_id) then
    raise exception 'This branch does not offer the workspace of the button.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger quick_entry_button_branches_check before insert or update of is_enabled on public.quick_entry_button_branches
  for each row execute function app.tg_quick_entry_branch_check();

-- ---------------------------------------------------------------------------
-- Message template placeholders (5.7): only the listed ones.
-- ---------------------------------------------------------------------------

create or replace function app.tg_message_templates_validate() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_token text;
  v_allowed text[] := array['customer name', 'customer label', 'job number', 'workspace', 'branch trade name',
    'branch phone', 'tracking link', 'rating link', 'google review link', 'amount due', 'staff name',
    'driver name', 'driver phone', 'vehicle number', 'date', 'time'];
begin
  for v_token in select m[1] from regexp_matches(new.message_text, '\{([^{}]*)\}', 'g') as m loop
    if not (lower(btrim(v_token)) = any (v_allowed)) then
      raise exception 'Unknown placeholder {%}.', v_token using errcode = '23514';
    end if;
  end loop;
  if new.message_text ~ '\{[^}]*$' or new.message_text ~ '^[^{]*\}' then
    raise exception 'A placeholder is not closed.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger message_templates_validate before insert or update of message_text on public.message_templates
  for each row execute function app.tg_message_templates_validate();

-- ---------------------------------------------------------------------------
-- Defaults for a new workspace (stages and message templates) and for a new tenant (transport
-- options). Idempotent: running again adds only what is missing.
-- ---------------------------------------------------------------------------

create or replace function app.create_workspace_defaults(p_workspace_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  w public.workspaces%rowtype;
begin
  select * into w from public.workspaces where id = p_workspace_id;
  if not found then
    return;
  end if;

  insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
  select w.tenant_id, w.id, s.name, s.tag, s.colour, s.sort_order
  from (values
    ('New',        'new',         'blue',   0),
    ('Ready',      'ready',       'teal',   10),
    ('Dispatched', 'dispatched',  'purple', 20),
    (case w.workspace_type when 'service' then 'Started' else 'Out for delivery' end, 'in_progress', 'amber', 30),
    ('Completed',  'completed',   'green',  999999),
    ('Cancelled',  'cancelled',   'red',    1000000)
  ) as s(name, tag, colour, sort_order)
  where not exists (select 1 from public.workspace_stages x where x.workspace_id = w.id and (x.tag = s.tag or lower(x.name) = lower(s.name)))
    -- A tenant that removed (hid) Ready, Dispatched or In progress does not get them back on a re-run.
    and (s.tag in ('new', 'completed', 'cancelled') or not exists (select 1 from public.workspace_stages y where y.workspace_id = w.id));

  if w.is_verification_required then
    -- A company's own stage that already uses the name makes way for the real Verification stage.
    update public.workspace_stages set name = left(name, 30) || ' (own)'
    where workspace_id = w.id and tag <> 'verification' and lower(btrim(name)) = 'verification';
    insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
    values (w.tenant_id, w.id, 'Verification', 'verification', 'amber', 5)
    on conflict (workspace_id) where tag = 'verification' do nothing;
    update public.workspace_stages set is_hidden = false
    where workspace_id = w.id and tag = 'verification' and is_hidden;
  else
    update public.workspace_stages set is_hidden = true
    where workspace_id = w.id and tag = 'verification' and not is_hidden;
  end if;

  insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
  select w.tenant_id, w.id, t.name, t.when_used, t.message_text
  from (values
    ('Job received', 'job_received',
     'Hello {customer name}, we have received your request {job number} at {branch trade name}. We will be in touch shortly. Call us on {branch phone} if you need anything.'),
    ('Dispatched with tracking link', 'dispatched_tracking',
     'Hello {customer name}, {staff name} is on the way for {job number}. Follow progress here: {tracking link}'),
    ('Completed with rating link', 'completed_rating',
     'Hello {customer name}, {job number} is complete. Thank you for choosing {branch trade name}. Please rate us: {rating link}'),
    ('Verification needed', 'verification_needed',
     'Hello {customer name}, to go ahead with {job number} please send us a photo for verification. Call {branch phone} for help.'),
    ('Cancelled', 'cancelled',
     'Hello {customer name}, {job number} has been cancelled. Call {branch phone} at {branch trade name} if this is a mistake.')
  ) as t(name, when_used, message_text)
  where not exists (select 1 from public.message_templates m where m.workspace_id = w.id and m.when_used = t.when_used);
end;
$$;

comment on function app.create_workspace_defaults(uuid) is
  'Adds the default stages and message templates to a workspace and keeps the Verification stage in step with the workspace switch. Safe to run again.';

create or replace function app.tg_workspaces_defaults() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.create_workspace_defaults(new.id);
  return null;
end;
$$;

create trigger workspaces_defaults after insert or update of is_verification_required on public.workspaces
  for each row execute function app.tg_workspaces_defaults();

create or replace function app.create_tenant_defaults(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.transport_options (tenant_id, name, needs_driver, is_external, sort_order)
  select p_tenant_id, t.name, t.needs_driver, t.is_external, t.sort_order
  from (values
    ('Own bike',          false, false, 10),
    ('Company vehicle',   true,  false, 20),
    ('Cab',               false, false, 30),
    ('Public transport',  false, false, 40),
    ('External driver',   false, true,  50)
  ) as t(name, needs_driver, is_external, sort_order)
  on conflict do nothing;
end;
$$;

comment on function app.create_tenant_defaults(uuid) is 'Default transport options for a tenant. Safe to run again. Server-side only.';

create or replace function app.tg_tenants_defaults() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.create_tenant_defaults(new.id);
  return null;
end;
$$;

create trigger tenants_defaults after insert on public.tenants
  for each row execute function app.tg_tenants_defaults();

-- Tenants and workspaces that already exist get their defaults now.
select app.create_tenant_defaults(id) from public.tenants;
select app.create_workspace_defaults(id) from public.workspaces;

-- Atomic re-order: the given own stages (not New, Verification, Completed, Cancelled) get places 10, 20, 30 ... in the order given.
-- Runs as the signed-in user, so the same permission and tenant checks apply as to any update.
create or replace function public.reorder_workspace_stages(p_workspace_id uuid, p_stage_ids uuid[])
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_expected int;
  v_updated  int;
begin
  select count(*) into v_expected from public.workspace_stages
  where workspace_id = p_workspace_id and tag not in ('new', 'verification', 'completed', 'cancelled');
  if coalesce(cardinality(p_stage_ids), 0) <> v_expected
     or (select count(distinct x) from unnest(p_stage_ids) x) <> v_expected then
    raise exception 'Give every own stage of the workspace exactly once.' using errcode = '22023';
  end if;
  update public.workspace_stages s
  set sort_order = o.ord * 10
  from unnest(p_stage_ids) with ordinality as o(id, ord)
  where s.id = o.id and s.workspace_id = p_workspace_id and s.tag not in ('new', 'verification', 'completed', 'cancelled');
  get diagnostics v_updated = row_count;
  if v_updated <> v_expected then
    raise exception 'Some stages do not belong to this workspace.' using errcode = '22023';
  end if;
end;
$$;

revoke execute on function public.reorder_workspace_stages(uuid, uuid[]) from public, anon;
grant execute on function public.reorder_workspace_stages(uuid, uuid[]) to authenticated;

-- New app functions are not for signed-out visitors or signed-in users to call directly
-- (Postgres lets everyone run new functions by default). Server code may run them.
revoke execute on all functions in schema app from public, anon;
revoke execute on function
  app.create_workspace_defaults(uuid), app.create_tenant_defaults(uuid), app.tg_workspaces_defaults(),
  app.tg_tenants_defaults(), app.tg_custom_fields_limit(), app.tg_quick_entry_limit(),
  app.tg_quick_entry_default_branches(), app.tg_quick_entry_branch_check(), app.tg_message_templates_validate(),
  app.tg_workspace_stages_guard(), app.tg_normalise_vehicle_number(), app.tg_custom_fields_stage_check()
from authenticated;
grant execute on all functions in schema app to service_role;
