-- P1 field 1/3: tables for field work and live tracking (Phase 1 section 8, step 7).
-- Tier C (schema; compliance data: location). See docs/tier-c/p1-m3-field.md.
--
-- Owned by the field module: location_points, tracking_links, map_usage.
--
-- What the structure guarantees (Phase 1 sections 8.3, 8.4; Playbook 10.5 item 4):
--   location is stored only for a job, only for the person doing it, and only by the reviewed
--   function in migration 2/3 (which checks "Start job" happened and the job is still open);
--   with history off each job has exactly ONE location row (the latest point, overwritten);
--   history rows exist only when the company keeps 30-day history AND the person switched consent on;
--   every location row is deleted 30 days after it was recorded (migration 3/3);
--   coordinates never enter the activity log (it is kept forever);
--   a tracking link stores only a fingerprint (hash) of its random code, never the code itself.
-- Users have no direct insert, update or delete right on these tables.

-- ---------------------------------------------------------------------------
-- location_points
-- ---------------------------------------------------------------------------

create table public.location_points (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  job_id       uuid not null,
  branch_id    uuid not null,
  -- The person whose phone sent the point (the job's driver, else its assigned staff).
  staff_id     uuid not null,
  -- True for the single "latest point" row of the job; false for 30-day history rows.
  is_latest    boolean not null default true,
  latitude     numeric(9, 6) not null check (latitude between -90 and 90),
  longitude    numeric(9, 6) not null check (longitude between -180 and 180),
  -- How precise the phone says the point is, in metres.
  accuracy_m   integer check (accuracy_m between 0 and 100000),
  recorded_at  timestamptz not null,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

-- Exactly one latest point per job.
create unique index location_points_latest_uq on public.location_points (tenant_id, job_id) where is_latest;
create index location_points_job_idx on public.location_points (tenant_id, job_id, recorded_at desc);
create index location_points_branch_idx on public.location_points (tenant_id, branch_id, recorded_at desc);
create index location_points_staff_idx on public.location_points (tenant_id, staff_id, recorded_at desc);
create index location_points_created_by_idx on public.location_points (tenant_id, created_by);
-- The daily 30-day clean-up.
create index location_points_recorded_idx on public.location_points (recorded_at);

comment on table public.location_points is
  'Where the field person was while a job was in progress. One latest point per job; history only with '
  'company setting plus staff consent. Deleted 30 days after recording. Never in the activity log.';

-- ---------------------------------------------------------------------------
-- tracking_links: the customer's link for one order (Phase 1 section 8.3).
-- ---------------------------------------------------------------------------

create table public.tracking_links (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  job_id       uuid not null,
  branch_id    uuid not null,
  -- SHA-256 of the random code in the link. The code itself is shown once and never stored.
  token_hash   bytea not null check (octet_length(token_hash) = 32),
  -- A newer link for the same job (or the end of the job) replaces this one.
  revoked_at   timestamptz,
  revoked_by   uuid,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  unique (token_hash),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, revoked_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

-- One working link per job at a time.
create unique index tracking_links_live_uq on public.tracking_links (tenant_id, job_id) where revoked_at is null;
create index tracking_links_job_idx on public.tracking_links (tenant_id, job_id, created_at desc);
create index tracking_links_branch_idx on public.tracking_links (tenant_id, branch_id);
create index tracking_links_revoked_by_idx on public.tracking_links (tenant_id, revoked_by);
create index tracking_links_created_by_idx on public.tracking_links (tenant_id, created_by);

comment on table public.tracking_links is
  'Customer tracking link of one order. Only a hash of the random code is kept. Stops showing the order '
  'when the job is Completed or Cancelled, or when a newer link replaces it.';

-- ---------------------------------------------------------------------------
-- map_usage: map loads counted per company per day (Phase 1 section 8.4; assumption 01-11).
-- ---------------------------------------------------------------------------

create table public.map_usage (
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  used_on     date not null,
  kind        text not null check (kind in ('tracking_page', 'job_map')),
  loads       integer not null default 0 check (loads >= 0),
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  primary key (tenant_id, used_on, kind),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index map_usage_created_by_idx on public.map_usage (tenant_id, created_by);

comment on table public.map_usage is 'How many maps each company loaded per day, so the free map tier can be watched.';

-- ---------------------------------------------------------------------------
-- Row defaults and the activity log. Location points are deliberately NOT logged: the activity
-- log is kept forever and would defeat the 30-day limit. Tracking links are logged without the
-- hash; map usage counters are not logged (they change on every map load).
-- ---------------------------------------------------------------------------

create trigger location_points_row_defaults before insert or update on public.location_points
  for each row execute function app.tg_row_defaults();
create trigger tracking_links_row_defaults before insert or update on public.tracking_links
  for each row execute function app.tg_row_defaults();
create trigger map_usage_row_defaults before insert or update on public.map_usage
  for each row execute function app.tg_row_defaults();

create trigger tracking_links_activity after insert or update on public.tracking_links
  for each row execute function app.tg_activity_log('field.tracking_link', 'token_hash');

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------

alter table public.location_points enable row level security;
alter table public.tracking_links  enable row level security;
alter table public.map_usage       enable row level security;

revoke all on public.location_points, public.tracking_links, public.map_usage from anon, authenticated, public;

grant select on public.location_points, public.map_usage to authenticated;
-- The hash is never readable by signed-in users.
grant select (id, tenant_id, job_id, branch_id, revoked_at, revoked_by, created_at, created_by, updated_at)
  on public.tracking_links to authenticated;
grant all on public.location_points, public.tracking_links, public.map_usage to service_role;

-- Location (Phase 1 section 8.4 "Shown"): the person themselves; dispatchers and branch managers of
-- a branch they can see (job sheet map, "Out now"); the Owner. Super admin: accepted risk.
create policy location_points_select on public.location_points for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or (app.can_see_branch(branch_id)
                   and ((select app.has_permission('jobs.dispatch')) or app.manages_branch(branch_id)))))
         or (select app.is_super_admin()));

-- Whether a link exists (never the code): dispatchers of the branch and the job's own people.
create policy tracking_links_select on public.tracking_links for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((app.can_see_branch(branch_id) and (select app.has_permission('jobs.dispatch')))
               or app.is_assigned_to_job(job_id)))
         or (select app.is_super_admin()));

-- Map usage: the Owner and people who manage settings.
create policy map_usage_select on public.map_usage for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
         or (select app.is_super_admin()));
