-- P1 messaging 1/2: tables, rights and row level security (Phase 1 section 11; build step 10).
-- Tier C (schema, tenant separation, compliance: ratings are customer feedback).
--
-- Owned by the messaging module: message_log, rating_links, ratings, rating_viewers.
-- Shared tables used here, made by the core migrations: notifications, push_subscriptions,
-- message_templates (settings module), tenant_settings rating switches, branches.google_review_link.
--
-- Reading:
--   message_log  follows its job (whoever can see the job sees what was opened on it).
--   ratings      only people allowed to view ratings (company setting: by role or named people)
--                for branches they can see. Customers never read tables: the public rating page
--                goes through a server-only function.
--   rating_links follow their job (sent, used, replaced, expired), never the hash of the code.
--   rating_viewers the Owner (who manages them) and each named person their own row.
-- Writing: signed-in users have NO direct insert, update or delete right on these tables. Every
-- change goes through the reviewed functions (migration 2/2), called only by the HomeDesk server.

-- ---------------------------------------------------------------------------
-- message_log: every wa.me message opened from a job (section 11.1). Append-only.
-- HomeDesk cannot know whether the message was really sent, so the row says "opened".
-- The message text itself is not kept (it holds the customer's details; the template is enough).
-- ---------------------------------------------------------------------------

create table public.message_log (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  job_id         uuid not null,
  branch_id      uuid not null,
  -- template: a message template button; rating_link: "Send rating link"; google_review: the prompt.
  kind           text not null check (kind in ('template', 'rating_link', 'google_review')),
  template_id    uuid,
  -- The template's event and name when it was opened (a later rename does not rewrite history).
  when_used      text check (when_used in ('job_received', 'dispatched_tracking', 'completed_rating',
                                           'verification_needed', 'cancelled', 'custom')),
  template_name  text check (char_length(template_name) <= 80),
  created_by     uuid not null,
  created_at     timestamptz not null default now(),
  unique (tenant_id, id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, template_id) references public.message_templates (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (kind <> 'template' or template_id is not null),
  check (kind <> 'google_review' or (template_id is null and when_used is null))
);

create index message_log_job_idx on public.message_log (tenant_id, job_id, created_at desc);
create index message_log_branch_idx on public.message_log (tenant_id, branch_id, created_at desc);
create index message_log_template_idx on public.message_log (tenant_id, template_id);
create index message_log_created_by_idx on public.message_log (tenant_id, created_by);

comment on table public.message_log is
  'Every wa.me message opened from a job: what, by whom, when. HomeDesk cannot know if it was sent. Never changed or deleted.';

create trigger message_log_refuse_update before update or delete on public.message_log
  for each row execute function app.tg_refuse_change();
create trigger message_log_refuse_truncate before truncate on public.message_log
  for each statement execute function app.tg_refuse_change();
create trigger message_log_activity after insert on public.message_log
  for each row execute function app.tg_activity_log('messaging.message_opened');

-- ---------------------------------------------------------------------------
-- rating_links: the customer's one-time rating link for one completed job (section 11.2).
-- Only a SHA-256 hash of the random code is kept; the code is shown once, inside the message.
-- ---------------------------------------------------------------------------

create table public.rating_links (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  job_id        uuid not null,
  branch_id     uuid not null,
  token_hash    bytea not null check (octet_length(token_hash) = 32),
  expires_at    timestamptz not null,
  -- Set once, when the customer submits (one submission per link).
  used_at       timestamptz,
  -- A newer link for the same job replaces this one.
  revoked_at    timestamptz,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (token_hash),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (expires_at > created_at)
);

-- One working link per job at a time.
create unique index rating_links_live_uq on public.rating_links (tenant_id, job_id)
  where used_at is null and revoked_at is null;
create index rating_links_job_idx on public.rating_links (tenant_id, job_id, created_at desc);
create index rating_links_branch_idx on public.rating_links (tenant_id, branch_id);
create index rating_links_created_by_idx on public.rating_links (tenant_id, created_by);

comment on table public.rating_links is
  'One-time customer rating link of a completed job: valid 7 days, one submission. Only a hash of the code is kept.';

create trigger rating_links_row_defaults before insert or update on public.rating_links
  for each row execute function app.tg_row_defaults();
-- Once used or replaced, a link stays that way; nothing else about it ever changes.
create trigger rating_links_freeze before update on public.rating_links
  for each row execute function app.tg_freeze_columns('job_id', 'branch_id', 'token_hash', 'expires_at');
create or replace function app.tg_rating_links_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.used_at is not null and new.used_at is distinct from old.used_at then
    raise exception 'A used rating link stays used.' using errcode = '42501';
  end if;
  if old.revoked_at is not null and new.revoked_at is distinct from old.revoked_at then
    raise exception 'A replaced rating link stays replaced.' using errcode = '42501';
  end if;
  return new;
end;
$$;
create trigger rating_links_guard before update on public.rating_links
  for each row execute function app.tg_rating_links_guard();
create trigger rating_links_activity after insert or update on public.rating_links
  for each row execute function app.tg_activity_log('messaging.rating_link', 'token_hash');

-- ---------------------------------------------------------------------------
-- ratings: what the customer gave (section 11.2). One per job. Append-only.
-- Product workspace: Product and Driver rows. Service workspace: Service quality only.
-- ---------------------------------------------------------------------------

create table public.ratings (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  job_id          uuid not null,
  branch_id       uuid not null,
  rating_link_id  uuid not null,
  workspace_type  text not null check (workspace_type in ('product_delivery', 'service')),
  product_stars   smallint check (product_stars between 1 and 5),
  driver_stars    smallint check (driver_stars between 1 and 5),
  service_stars   smallint check (service_stars between 1 and 5),
  -- The lowest star row given: what the Google prompt and the low-rating alert look at.
  lowest_stars    smallint generated always as (least(product_stars, driver_stars, service_stars)) stored,
  comment         text check (char_length(btrim(comment)) between 1 and 1000),
  created_at      timestamptz not null default now(),
  created_by      uuid,
  unique (tenant_id, id),
  unique (tenant_id, job_id),
  unique (tenant_id, rating_link_id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, rating_link_id) references public.rating_links (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (
    (workspace_type = 'product_delivery' and product_stars is not null and driver_stars is not null and service_stars is null)
    or (workspace_type = 'service' and service_stars is not null and product_stars is null and driver_stars is null))
);

create index ratings_branch_idx on public.ratings (tenant_id, branch_id, created_at desc);
create index ratings_created_by_idx on public.ratings (tenant_id, created_by);

comment on table public.ratings is
  'Customer star ratings, one per job, from the public rating page. Never changed or deleted.';

create trigger ratings_refuse_update before update or delete on public.ratings
  for each row execute function app.tg_refuse_change();
create trigger ratings_refuse_truncate before truncate on public.ratings
  for each statement execute function app.tg_refuse_change();
create trigger ratings_activity after insert on public.ratings
  for each row execute function app.tg_activity_log('messaging.rating');

-- ---------------------------------------------------------------------------
-- rating_viewers: the named people who may view ratings when the company setting is
-- "Named people" (tenant_settings.rating_visibility = 'by_named_users'). The Owner always may.
-- ---------------------------------------------------------------------------

create table public.rating_viewers (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  staff_id    uuid not null,
  is_enabled  boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, staff_id),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index rating_viewers_created_by_idx on public.rating_viewers (tenant_id, created_by);

comment on table public.rating_viewers is
  'Named people who may view ratings when the company shows ratings to named people only.';

create trigger rating_viewers_row_defaults before insert or update on public.rating_viewers
  for each row execute function app.tg_row_defaults();
create trigger rating_viewers_freeze before update on public.rating_viewers
  for each row execute function app.tg_freeze_columns('staff_id');
create trigger rating_viewers_activity after insert or update on public.rating_viewers
  for each row execute function app.tg_activity_log('messaging.rating_viewer');

-- Push delivery looks for notifications not pushed yet; keep that cheap as the table grows.
create index notifications_push_due_idx on public.notifications (tenant_id, created_at) where pushed_at is null;

-- ---------------------------------------------------------------------------
-- Who may view ratings (Phase 1 section 4.6 "View ratings: per tenant rating visibility setting").
-- ---------------------------------------------------------------------------

create or replace function app.can_view_ratings() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (select app.is_owner())
    or case (select ts.rating_visibility from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id()))
         when 'by_role' then (select app.has_permission('messaging.view_ratings'))
         when 'by_named_users' then exists (
           select 1 from public.rating_viewers v
           where v.tenant_id = (select app.current_tenant_id()) and v.staff_id = (select app.current_staff_id())
             and v.is_enabled)
         else false
       end,
    false)
$$;

comment on function app.can_view_ratings() is
  'True when the signed-in person may view ratings: the Owner, or by the company setting (role permission or named people).';

revoke execute on function app.can_view_ratings() from public, anon;
grant execute on function app.can_view_ratings() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Rights and policies
-- ---------------------------------------------------------------------------

alter table public.message_log    enable row level security;
alter table public.rating_links   enable row level security;
alter table public.ratings        enable row level security;
alter table public.rating_viewers enable row level security;

revoke all on public.message_log, public.rating_links, public.ratings, public.rating_viewers
from anon, authenticated, public;

grant select on public.message_log, public.ratings, public.rating_viewers to authenticated;
-- Everything about a rating link except the hash of its code.
grant select (id, tenant_id, job_id, branch_id, expires_at, used_at, revoked_at, created_at, created_by, updated_at)
  on public.rating_links to authenticated;
grant select, insert on public.message_log, public.ratings to service_role;
grant all on public.rating_links, public.rating_viewers to service_role;

-- What was opened on a job follows the job (the jobs policy decides who sees the job).
create policy message_log_select on public.message_log for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.jobs j where j.tenant_id = message_log.tenant_id and j.id = message_log.job_id))
         or (select app.is_super_admin()));

create policy ratings_select on public.ratings for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (select app.can_view_ratings())
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

create policy rating_viewers_select on public.rating_viewers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((select app.is_owner()) or staff_id = (select app.current_staff_id())))
         or (select app.is_super_admin()));

create policy rating_links_select on public.rating_links for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.jobs j where j.tenant_id = rating_links.tenant_id and j.id = rating_links.job_id))
         or (select app.is_super_admin()));
