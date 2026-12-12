-- Standard 6.1 §2.1, §2.2, §2.5 (thread C, DL-3340..3343, card TC-P9M613-03):
--  1. Organisation IDs never look chosen: no run of four equal digits, no four ascending or
--     descending digits in a row, no mirrored number (§2.1). Existing IDs never change.
--  2. Company names are 2 to 120 characters (§2.2), at onboarding and on every later save.
--  3. Onboarding makes the company, its Super Admin, its first location and its subscription in
--     one transaction (§2.5, §3.1).

-- 1. ------------------------------------------------------------------------------------------
create or replace function app.organisation_id_is_fancy(p_id text) returns boolean
language plpgsql immutable
set search_path = ''
as $$
declare
  i   int;
  d   int[];
  up  int := 1;
  dn  int := 1;
begin
  if p_id is null or p_id !~ '^[0-9]{10}$' then return true; end if;
  if p_id ~ '([0-9])\1{3}' then return true; end if;                 -- 4 or more equal digits
  if p_id = reverse(p_id) then return true; end if;                  -- mirrored
  d := array(select substr(p_id, n, 1)::int from generate_series(1, 10) n);
  for i in 2..10 loop
    up := case when d[i] = d[i - 1] + 1 then up + 1 else 1 end;
    dn := case when d[i] = d[i - 1] - 1 then dn + 1 else 1 end;
    if up >= 4 or dn >= 4 then return true; end if;                  -- 1234, 9876 and the like
  end loop;
  return false;
end;
$$;

comment on function app.organisation_id_is_fancy(text) is
  'Standard 6.1 §2.1: true for an organisation ID that looks chosen (4+ equal digits, 4+ digits in a run up or down, mirrored).';

-- Same as 20261122190000, plus: a fancy number is thrown away and drawn again.
create or replace function app.generate_organisation_id() returns text
language plpgsql volatile
security definer
set search_path = ''
as $$
declare
  v_bytes bytea;
  v_num   numeric := 0;
  v_id    text;
  i       int;
begin
  loop
    v_bytes := extensions.gen_random_bytes(8);
    v_num := 0;
    for i in 0..7 loop
      v_num := v_num * 256 + get_byte(v_bytes, i);
    end loop;
    -- 1000000000 .. 9999999999
    v_id := (1000000000 + mod(v_num, 9000000000))::bigint::text;
    exit when not app.organisation_id_is_fancy(v_id)
          and not exists (select 1 from public.tenants t where t.organisation_id = v_id);
  end loop;
  return v_id;
end;
$$;

comment on function app.generate_organisation_id() is
  'Returns an unused random 10-digit organisation ID that does not look chosen (standard 6.1 §2.1).';

revoke execute on function app.organisation_id_is_fancy(text) from public, anon;

-- 2. ------------------------------------------------------------------------------------------
-- Names longer than 120 characters are not cut: the new rule is checked for every later save, and
-- for the rows already there only when none is longer (none is on 12 Dec 2026).
alter table public.tenants drop constraint if exists tenants_legal_name_120;
alter table public.tenants drop constraint if exists tenants_display_name_120;
alter table public.tenants
  add constraint tenants_legal_name_120 check (char_length(btrim(legal_name)) between 2 and 120) not valid,
  add constraint tenants_display_name_120 check (char_length(btrim(display_name)) between 2 and 120) not valid;
do $$
begin
  if not exists (select 1 from public.tenants
                 where char_length(btrim(legal_name)) > 120 or char_length(btrim(display_name)) > 120) then
    alter table public.tenants validate constraint tenants_legal_name_120;
    alter table public.tenants validate constraint tenants_display_name_120;
  end if;
end;
$$;

-- 3. ------------------------------------------------------------------------------------------
-- Same as 20261211100000, plus (marked DL-3341, DL-3342): names 2 to 120, and the first location
-- made in the same step from the form's first-location fields; its phone and contact email are the
-- Super Admin's unless the form gives others.
create or replace function public.platform_onboard_tenant(p_session_id uuid, p_ip inet, p_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me        uuid;
  v_req       uuid;
  v_tenant    uuid;
  v_legal     text := btrim(coalesce(p_values ->> 'legal_name', ''));
  v_display   text := nullif(btrim(coalesce(p_values ->> 'display_name', '')), '');
  v_currency  text := upper(btrim(coalesce(p_values ->> 'currency_code', '')));
  v_tz        text := btrim(coalesce(p_values ->> 'time_zone', ''));
  v_phone     text := btrim(coalesce(p_values ->> 'phone_country_code', ''));
  v_cycle     text := coalesce(p_values ->> 'billing_cycle', 'monthly');
  v_owner     text := btrim(coalesce(p_values ->> 'owner_name', ''));
  v_mobile    text := btrim(coalesce(p_values ->> 'owner_mobile', ''));
  v_email     text := lower(btrim(coalesce(p_values ->> 'owner_email', '')));
  v_plan      public.plans%rowtype;
  v_branches  integer;
  v_paid      date;
  v_addon     boolean;
  v_role      uuid;
  v_staff     uuid;
  v_token     text := app.auth_new_token();
  v_expires   timestamptz := now() + interval '24 hours';
  -- DL-3342: the first location.
  v_loc_name  text := btrim(coalesce(p_values ->> 'location_name', ''));
  v_loc_line1 text := btrim(coalesce(p_values ->> 'location_address_line1', ''));
  v_loc_line2 text := nullif(btrim(coalesce(p_values ->> 'location_address_line2', '')), '');
  v_loc_line3 text := nullif(btrim(coalesce(p_values ->> 'location_address_line3', '')), '');
  v_loc_city  text := btrim(coalesce(p_values ->> 'location_city', ''));
  v_loc_post  text := nullif(btrim(coalesce(p_values ->> 'location_postal_code', '')), '');
  v_loc_phone text := btrim(coalesce(p_values ->> 'location_phone', ''));
  v_loc_email text := lower(btrim(coalesce(p_values ->> 'location_email', '')));
  v_loc_state text := nullif(btrim(coalesce(p_values ->> 'location_state', '')), '');
  v_country   text;
  v_problem   text;
begin
  v_me := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can onboard a company.' using errcode = '42501';
  end if;

  begin
    v_req := (p_values ->> 'request_key')::uuid;
    v_branches := (p_values ->> 'allowed_branches')::integer;
    v_paid := (p_values ->> 'paid_until')::date;
    v_addon := coalesce((p_values ->> 'appointments')::boolean, false);
  exception when others then
    return jsonb_build_object('outcome', 'invalid');
  end;
  if v_req is null then return jsonb_build_object('outcome', 'invalid'); end if;
  -- A double tap: the same company, and no second link (the first one was shown).
  select o.tenant_id into v_tenant from app.p4_onboardings o where o.request_key = v_req;
  if found then return jsonb_build_object('outcome', 'ok', 'tenant_id', v_tenant, 'repeat', true); end if;

  select * into v_plan from public.plans where plan_key = coalesce(p_values ->> 'plan_key', 'core');
  if not found or not v_plan.is_active then return jsonb_build_object('outcome', 'plan'); end if;
  v_branches := coalesce(v_branches, v_plan.branches_included);
  if char_length(v_legal) not between 2 and 120 or char_length(coalesce(v_display, v_legal)) not between 2 and 120 then
    return jsonb_build_object('outcome', 'name');
  end if;
  if v_currency !~ '^[A-Z]{3}$' or v_phone !~ '^\+[0-9]{1,4}$'
     or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = v_tz) then
    return jsonb_build_object('outcome', 'region');
  end if;
  if v_cycle not in ('monthly', 'yearly') then return jsonb_build_object('outcome', 'invalid'); end if;
  if v_branches is null or v_branches < 1 or v_branches > 1000 then return jsonb_build_object('outcome', 'branches'); end if;
  -- Never in the past in the company's own time zone, or the hourly run would make it read-only at
  -- once (review nit).
  if v_paid is null or v_paid < (now() at time zone v_tz)::date then
    return jsonb_build_object('outcome', 'paid_until');
  end if;
  if char_length(v_owner) not between 2 and 120 then return jsonb_build_object('outcome', 'owner_name'); end if;
  v_mobile := app.normalise_phone(v_mobile, v_phone);
  if v_mobile is null or not app.phone_is_valid(v_mobile, v_phone) then return jsonb_build_object('outcome', 'owner_mobile'); end if;
  if char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('outcome', 'owner_email');
  end if;
  -- DL-3342: the first location's name, address and city; phone and email default to the Super Admin's.
  if v_loc_name = '' then v_loc_name := left(coalesce(v_display, v_legal), 80); end if;
  if char_length(v_loc_name) not between 2 and 80 then return jsonb_build_object('outcome', 'location_name'); end if;
  v_loc_phone := case when v_loc_phone = '' then v_mobile else app.normalise_phone(v_loc_phone, v_phone) end;
  if v_loc_phone is null or not app.phone_is_valid(v_loc_phone, v_phone) then
    return jsonb_build_object('outcome', 'location_phone');
  end if;
  -- The company's country comes from its phone code, as app.tg_tenant_settings_region chooses it;
  -- the first location's address follows the one address rule (standard 12.5).
  select c.code into v_country from public.region_countries c
  where c.phone_code = v_phone order by c.sort_order, c.code limit 1;
  v_problem := app.address_problem(v_loc_line1, v_loc_line2, v_loc_line3, v_loc_city, v_loc_state, v_country, v_loc_post);
  if v_problem is not null then
    return jsonb_build_object('outcome', 'location_address', 'problem', v_problem);
  end if;
  if v_loc_email = '' then v_loc_email := v_email; end if;
  if char_length(v_loc_email) > 254 or v_loc_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('outcome', 'location_email');
  end if;

  v_tenant := gen_random_uuid();
  perform app.create_tenant(v_tenant, v_legal, coalesce(v_display, v_legal), v_currency, v_tz, v_phone);
  insert into app.p4_onboardings (request_key, tenant_id) values (v_req, v_tenant);

  -- The tenant triggers gave it the sandbox defaults (Full, 1000 branches); set what was chosen.
  update public.tenant_subscriptions set plan_id = v_plan.id, billing_cycle = v_cycle,
    allowed_branches = v_branches, paid_until = v_paid, has_appointments_addon = v_addon,
    updated_by_user_id = v_me, updated_at = now()
  where tenant_id = v_tenant;
  insert into public.tenant_setup (tenant_id) values (v_tenant)
  on conflict (tenant_id) do update set finished_at = null, done_steps = '{}', skipped_steps = '{}';

  select r.id into v_role from public.roles r where r.tenant_id = v_tenant and r.base_key = 'owner' and r.is_built_in;
  insert into public.staff_profiles (tenant_id, full_name, username, mobile, email, role_id)
  values (v_tenant, v_owner, 'owner-' || substr(replace(v_tenant::text, '-', ''), 1, 12), v_mobile, v_email, v_role)
  returning id into v_staff;

  insert into app_auth.one_time_links
    (tenant_id, staff_id, purpose, token_hash, issued_by_user_id, issued_by_kind, expires_at, login_email)
  values
    (v_tenant, v_staff, 'owner_setup', app.auth_hash_token(v_token), v_me, 'super_admin', v_expires,
     app.auth_new_login_email('staff'));

  -- DL-3342 (standard 6.1 §2.5, §3.1): the first location, in the same step. Its ID fills itself.
  select ts.country_code into v_country from public.tenant_settings ts where ts.tenant_id = v_tenant;
  insert into public.branches (tenant_id, name, trade_name, address, address_line1, address_line2,
                               address_line3, city, state_code,
                               pin_code, country_code, phone, contact_email)
  values (v_tenant, v_loc_name, left(coalesce(v_display, v_legal), 120),
          app.address_compose(v_loc_line1, v_loc_line2, v_loc_line3, v_loc_city,
                              app.address_state_label(v_country, v_loc_state)),
          v_loc_line1, v_loc_line2, v_loc_line3, v_loc_city, v_loc_state, app.address_postal_normal(v_loc_post, v_country), v_country,
          v_loc_phone, v_loc_email);
  update public.tenant_setup set done_steps = array(select distinct unnest(done_steps || array['branch']))
  where tenant_id = v_tenant;
  -- DL-3341 (standard 6.1 §2.3): the support contact is required, so a new company starts with its
  -- Super Admin as the contact; the setup wizard's company step lets them change it.
  update public.tenant_settings
     set support_name = left(v_owner, 120), support_email = v_email, support_phone = v_mobile
   where tenant_id = v_tenant and support_name is null;

  perform app.log_platform_activity('platform.tenant.onboarded', 'tenants', v_tenant, null,
    jsonb_build_object('legal_name', v_legal, 'plan_key', v_plan.plan_key, 'billing_cycle', v_cycle,
                       'allowed_branches', v_branches, 'paid_until', v_paid, 'appointments', v_addon,
                       'owner_name', v_owner, 'first_location', v_loc_name));
  return jsonb_build_object('outcome', 'ok', 'tenant_id', v_tenant, 'token', v_token, 'expires_at', v_expires,
                            'owner_name', v_owner, 'owner_mobile', v_mobile, 'owner_email', v_email,
                            'company', coalesce(v_display, v_legal), 'phone_country_code', v_phone);
end;
$function$;

-- DL-3343 (standard 6.1 §2.5): until the setup wizard is finished, a new company's Super Admin's
-- landing page is the wizard. The staff frame already reads this, so the wizard gate costs no
-- extra database trip; sign-in also lands them there. Otherwise unchanged from 20261204100000.
create or replace function public.my_landing_path() returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when app.is_owner() and exists (
           select 1 from public.tenant_setup ts
           where ts.tenant_id = app.current_tenant_id() and ts.finished_at is null)
      then '/setup'
    else (
      select lp.path
      from public.staff_profiles sp
      join public.landing_pages lp on lp.key = sp.landing_page
      where sp.id = app.current_staff_id()
        and sp.tenant_id = app.current_tenant_id()
        and lp.portal = app.auth_landing(sp.id)
        and (lp.permission_key is null or app.has_permission(lp.permission_key))
        and (lp.module_key is null or app.module_on(sp.tenant_id, lp.module_key)))
  end
$$;
revoke execute on function public.my_landing_path() from public, anon;
grant execute on function public.my_landing_path() to authenticated, service_role;
