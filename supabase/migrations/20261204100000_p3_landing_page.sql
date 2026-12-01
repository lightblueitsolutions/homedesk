-- Landing page per person (Ibrahim, 1 Dec 2026; DL-1930 to DL-1935, cards TC-P3M41-01 to 03).
--
-- Each person may choose the screen the logo and the sign-in take them to. The choice is a name
-- from a fixed list (never a free address), is stored on the person's own profile, and is checked
-- against what their role may open both when it is saved and every time it is used.
--
-- 1. public.landing_pages: the fixed list (reference data, the same for every company).
-- 2. staff_profiles.landing_page: the person's own choice (empty = the usual home).
-- 3. set_my_landing_page(): a person changes only their own choice, only to a permitted screen.
-- 4. my_landing_path(): the address of the choice, or empty when it is not set or no longer allowed.

-- ---------------------------------------------------------------------------
-- 1. The fixed list of landing pages
-- ---------------------------------------------------------------------------

create table public.landing_pages (
  key            text primary key check (key ~ '^[a-z][a-z0-9-]{1,40}$'),
  portal         text not null check (portal in ('staff', 'field')),
  path           text not null check (path ~ '^/[a-z0-9/-]*$' and path not like '%//%'),
  permission_key text,
  sort_order     integer not null default 100
);

comment on table public.landing_pages is
  'The screens a person may choose as their landing page. Reference data, the same for every company; a screen needs its permission key (empty = anyone in that portal).';

alter table public.landing_pages enable row level security;
revoke all on public.landing_pages from public, anon, authenticated;
grant select on public.landing_pages to authenticated;
grant all on public.landing_pages to service_role;
create policy landing_pages_select on public.landing_pages for select to authenticated using (true);

insert into public.landing_pages (key, portal, path, permission_key, sort_order) values
  ('home',                'staff', '/',                  null,                         10),
  ('jobs-new',            'staff', '/jobs/new',          'jobs.create_first_entry',    20),
  ('jobs-home',           'staff', '/jobs',              'jobs.view_queue',            30),
  ('today-sheet',         'staff', '/today/sheet',       'jobs.view_queue',            40),
  ('appointments',        'staff', '/appointments',      'jobs.view_queue',            50),
  ('leads-mine',          'staff', '/leads',             'leads.work_own',             60),
  ('leads-follow-ups',    'staff', '/follow-ups',        'leads.work_own',             70),
  ('customers-directory', 'staff', '/customers',         'customers.view',             80),
  ('complaints-list',     'staff', '/complaints',        'jobs.manage_complaints',     90),
  ('messaging-ratings',   'staff', '/ratings',           'messaging.view_ratings',    100),
  ('money-receive',       'staff', '/money/receive',     'money.receive_handover',    110),
  ('money-statement',     'staff', '/money/statement',   'money.receive_handover',    120),
  ('money-overview',      'staff', '/money/cash',        'money.view_all_cash',       130),
  ('money-close',         'staff', '/money/close',       'money.close_day',           140),
  ('earnings-mine',       'staff', '/earnings/mine',     'earnings.view_own',         150),
  ('dashboard',           'staff', '/dashboard',         'insights.view_dashboard',   160),
  ('announcements',       'staff', '/announcements',     null,                        170),
  ('field-home',          'field', '/field',             null,                         10),
  ('field-cash',          'field', '/field/cash',        null,                         20),
  ('field-earnings',      'field', '/field/earnings',    'earnings.view_own',          30),
  ('field-announcements', 'field', '/field/announcements', null,                       40);

-- ---------------------------------------------------------------------------
-- 2. The person's own choice
-- ---------------------------------------------------------------------------

alter table public.staff_profiles add column landing_page text references public.landing_pages (key);
comment on column public.staff_profiles.landing_page is
  'The person''s own landing page (a key of landing_pages), or empty for the usual home. Used by the logo and after sign-in.';

-- ---------------------------------------------------------------------------
-- 3. Saving it: only my own, only a screen my role may open
-- ---------------------------------------------------------------------------

create or replace function public.set_my_landing_page(p_key text) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff  uuid := app.current_staff_id();
  v_portal text;
  v_row    public.landing_pages%rowtype;
begin
  if v_staff is null then
    raise exception 'Sign in first.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_key is null or btrim(p_key) = '' then
    update public.staff_profiles set landing_page = null
    where tenant_id = app.current_tenant_id() and id = v_staff;
    return;
  end if;
  select * into v_row from public.landing_pages where key = p_key;
  if not found then
    raise exception 'Choose one of the listed screens.' using errcode = '22023', hint = 'value_invalid';
  end if;
  v_portal := app.auth_landing(v_staff);
  if v_row.portal <> v_portal
     or (v_row.permission_key is not null and not app.has_permission(v_row.permission_key)) then
    raise exception 'Your role cannot open that screen.' using errcode = '42501', hint = 'not_permitted';
  end if;
  update public.staff_profiles set landing_page = v_row.key
  where tenant_id = app.current_tenant_id() and id = v_staff;
end;
$$;

revoke execute on function public.set_my_landing_page(text) from public, anon;
grant execute on function public.set_my_landing_page(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Reading it back: the address, only while it is still allowed
-- ---------------------------------------------------------------------------

create or replace function public.my_landing_path() returns text
language sql stable security definer
set search_path = ''
as $$
  select lp.path
  from public.staff_profiles sp
  join public.landing_pages lp on lp.key = sp.landing_page
  where sp.id = app.current_staff_id()
    and sp.tenant_id = app.current_tenant_id()
    and lp.portal = app.auth_landing(sp.id)
    and (lp.permission_key is null or app.has_permission(lp.permission_key))
$$;

revoke execute on function public.my_landing_path() from public, anon;
grant execute on function public.my_landing_path() to authenticated, service_role;

-- The screens this person may choose from (own role only), in the order shown.
create or replace function public.my_landing_choices() returns table (key text, path text)
language sql stable security definer
set search_path = ''
as $$
  select lp.key, lp.path
  from public.landing_pages lp
  where app.current_staff_id() is not null
    and lp.portal = app.auth_landing(app.current_staff_id())
    and (lp.permission_key is null or app.has_permission(lp.permission_key))
  order by lp.sort_order
$$;

revoke execute on function public.my_landing_choices() from public, anon;
grant execute on function public.my_landing_choices() to authenticated, service_role;
