-- Standard v4.1 step 4: company profile and regional settings (§2.3, §2.4, §3.5).
-- Approved for build by Ibrahim on 10 Dec 2026 (message cmsg_018iPxArNKZrka8CPzWioQG16EUNhKEdn85EpoA1mTbaPg).
-- Tier C cards TC-P4M54-01..03 (docs/tier-c/p4-m54-company-profile.md). Decisions DL-2340..DL-2348.
--
--   1. public.region_countries and public.region_states: reference lists, the same for every company
--      (like landing_pages and plans). Read by every signed-in person; written only by migrations.
--   2. tenant_settings gets the company's support contact (name, email, number) and regional formats
--      (country, state, time format, date format, number format).
--   3. A new company's country comes from its phone country code, and its formats from its country,
--      unless they are given. Existing companies are filled the same way here.
--   4. The Owner's company settings save also takes the support contact and formats; the support
--      contact is required on every save (§2.3), and a support contact once given cannot be emptied.
--   5. public.support_contact_for_user: the server (service key only) reads the support contact for
--      the footer of the emails it sends a person, before that person has a session.
--
-- Database names stay tenant_id and branch (Ibrahim, 10 Dec 2026, audit section C item 3).
-- Currency, time zone and phone country code stay with the HomeDesk super admin (DL-183); the Owner
-- sees them and changes the five new formats.

-- ===========================================================================
-- 1. Reference lists
-- ===========================================================================

create table public.region_countries (
  code           text primary key check (code ~ '^[A-Z]{2}$'),
  phone_code     text not null check (phone_code ~ '^\+[1-9][0-9]{0,3}$'),
  time_zone      text not null check (char_length(time_zone) between 1 and 64),
  currency_code  text not null check (currency_code ~ '^[A-Z]{3}$'),
  time_format    text not null check (time_format in ('12h', '24h')),
  date_format    text not null check (date_format in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD', 'DD-MM-YYYY',
                                                      'DD.MM.YYYY', 'D MMM YYYY')),
  number_format  text not null check (number_format in ('comma_dot', 'indian', 'dot_comma', 'space_comma',
                                                        'apostrophe_dot')),
  -- Where two countries share a phone code (+1), the lower number is the one a phone code alone gives.
  sort_order     integer not null default 100
);

comment on table public.region_countries is
  'Countries a company can choose (ISO 3166-1 alpha-2), with the usual phone code, time zone, currency and '
  'formats that choosing one fills in (standard 2.4). Reference data, the same for every company. Names '
  'are shown from the browser''s own country names, so none is stored.';

create table public.region_states (
  code          text primary key check (code ~ '^[A-Z]{2}-[A-Z0-9]{1,3}$'),
  country_code  text not null references public.region_countries (code) on delete restrict,
  name          text not null check (char_length(btrim(name)) between 2 and 80),
  check (left(code, 2) = country_code)
);
create index region_states_country_idx on public.region_states (country_code);

comment on table public.region_states is
  'States and regions (ISO 3166-2) for the countries that have a list here. A country without a list takes '
  'the state as plain text. Reference data, the same for every company.';

alter table public.region_countries enable row level security;
alter table public.region_states enable row level security;
revoke all on public.region_countries, public.region_states from public, anon, authenticated;
grant select on public.region_countries, public.region_states to authenticated;
grant all on public.region_countries, public.region_states to service_role;
create policy region_countries_select on public.region_countries for select to authenticated using (true);
create policy region_states_select on public.region_states for select to authenticated using (true);

insert into public.region_countries (code, phone_code, time_zone, currency_code, time_format, date_format, number_format, sort_order) values
  ('IN', '+91',  'Asia/Kolkata',        'INR', '12h', 'DD/MM/YYYY', 'indian',         10),
  ('AE', '+971', 'Asia/Dubai',          'AED', '12h', 'DD/MM/YYYY', 'comma_dot',      20),
  ('SA', '+966', 'Asia/Riyadh',         'SAR', '12h', 'DD/MM/YYYY', 'comma_dot',      30),
  ('QA', '+974', 'Asia/Qatar',          'QAR', '12h', 'DD/MM/YYYY', 'comma_dot',      40),
  ('OM', '+968', 'Asia/Muscat',         'OMR', '12h', 'DD/MM/YYYY', 'comma_dot',      50),
  ('KW', '+965', 'Asia/Kuwait',         'KWD', '12h', 'DD/MM/YYYY', 'comma_dot',      60),
  ('BH', '+973', 'Asia/Bahrain',        'BHD', '12h', 'DD/MM/YYYY', 'comma_dot',      70),
  ('LK', '+94',  'Asia/Colombo',        'LKR', '12h', 'DD/MM/YYYY', 'comma_dot',      80),
  ('BD', '+880', 'Asia/Dhaka',          'BDT', '12h', 'DD/MM/YYYY', 'indian',         90),
  ('NP', '+977', 'Asia/Kathmandu',      'NPR', '12h', 'YYYY-MM-DD', 'indian',        100),
  ('PK', '+92',  'Asia/Karachi',        'PKR', '12h', 'DD/MM/YYYY', 'comma_dot',     110),
  ('MV', '+960', 'Indian/Maldives',     'MVR', '24h', 'DD/MM/YYYY', 'comma_dot',     120),
  ('SG', '+65',  'Asia/Singapore',      'SGD', '12h', 'DD/MM/YYYY', 'comma_dot',     130),
  ('MY', '+60',  'Asia/Kuala_Lumpur',   'MYR', '12h', 'DD/MM/YYYY', 'comma_dot',     140),
  ('ID', '+62',  'Asia/Jakarta',        'IDR', '24h', 'DD/MM/YYYY', 'dot_comma',     150),
  ('PH', '+63',  'Asia/Manila',         'PHP', '12h', 'MM/DD/YYYY', 'comma_dot',     160),
  ('TH', '+66',  'Asia/Bangkok',        'THB', '24h', 'DD/MM/YYYY', 'comma_dot',     170),
  ('GB', '+44',  'Europe/London',       'GBP', '24h', 'DD/MM/YYYY', 'comma_dot',     180),
  ('IE', '+353', 'Europe/Dublin',       'EUR', '24h', 'DD/MM/YYYY', 'comma_dot',     190),
  ('DE', '+49',  'Europe/Berlin',       'EUR', '24h', 'DD.MM.YYYY', 'dot_comma',     200),
  ('FR', '+33',  'Europe/Paris',        'EUR', '24h', 'DD/MM/YYYY', 'space_comma',   210),
  ('NL', '+31',  'Europe/Amsterdam',    'EUR', '24h', 'DD-MM-YYYY', 'dot_comma',     220),
  ('CH', '+41',  'Europe/Zurich',       'CHF', '24h', 'DD.MM.YYYY', 'apostrophe_dot', 230),
  ('US', '+1',   'America/New_York',    'USD', '12h', 'MM/DD/YYYY', 'comma_dot',     240),
  ('CA', '+1',   'America/Toronto',     'CAD', '12h', 'YYYY-MM-DD', 'comma_dot',     250),
  ('AU', '+61',  'Australia/Sydney',    'AUD', '12h', 'DD/MM/YYYY', 'comma_dot',     260),
  ('NZ', '+64',  'Pacific/Auckland',    'NZD', '12h', 'DD/MM/YYYY', 'comma_dot',     270),
  ('ZA', '+27',  'Africa/Johannesburg', 'ZAR', '24h', 'YYYY-MM-DD', 'space_comma',   280),
  ('KE', '+254', 'Africa/Nairobi',      'KES', '12h', 'DD/MM/YYYY', 'comma_dot',     290),
  ('NG', '+234', 'Africa/Lagos',        'NGN', '12h', 'DD/MM/YYYY', 'comma_dot',     300),
  ('EG', '+20',  'Africa/Cairo',        'EGP', '12h', 'DD/MM/YYYY', 'comma_dot',     310);

-- ISO 3166-2:IN as changed on 23 Nov 2023 (IN-CG, IN-OD, IN-TS, IN-UK).
insert into public.region_states (code, country_code, name) values
  ('IN-AN', 'IN', 'Andaman and Nicobar Islands'), ('IN-AP', 'IN', 'Andhra Pradesh'),
  ('IN-AR', 'IN', 'Arunachal Pradesh'), ('IN-AS', 'IN', 'Assam'), ('IN-BR', 'IN', 'Bihar'),
  ('IN-CH', 'IN', 'Chandigarh'), ('IN-CG', 'IN', 'Chhattisgarh'),
  ('IN-DH', 'IN', 'Dadra and Nagar Haveli and Daman and Diu'), ('IN-DL', 'IN', 'Delhi'),
  ('IN-GA', 'IN', 'Goa'), ('IN-GJ', 'IN', 'Gujarat'), ('IN-HR', 'IN', 'Haryana'),
  ('IN-HP', 'IN', 'Himachal Pradesh'), ('IN-JK', 'IN', 'Jammu and Kashmir'), ('IN-JH', 'IN', 'Jharkhand'),
  ('IN-KA', 'IN', 'Karnataka'), ('IN-KL', 'IN', 'Kerala'), ('IN-LA', 'IN', 'Ladakh'),
  ('IN-LD', 'IN', 'Lakshadweep'), ('IN-MP', 'IN', 'Madhya Pradesh'), ('IN-MH', 'IN', 'Maharashtra'),
  ('IN-MN', 'IN', 'Manipur'), ('IN-ML', 'IN', 'Meghalaya'), ('IN-MZ', 'IN', 'Mizoram'),
  ('IN-NL', 'IN', 'Nagaland'), ('IN-OD', 'IN', 'Odisha'), ('IN-PY', 'IN', 'Puducherry'),
  ('IN-PB', 'IN', 'Punjab'), ('IN-RJ', 'IN', 'Rajasthan'), ('IN-SK', 'IN', 'Sikkim'),
  ('IN-TN', 'IN', 'Tamil Nadu'), ('IN-TS', 'IN', 'Telangana'), ('IN-TR', 'IN', 'Tripura'),
  ('IN-UP', 'IN', 'Uttar Pradesh'), ('IN-UK', 'IN', 'Uttarakhand'), ('IN-WB', 'IN', 'West Bengal'),
  ('AE-AZ', 'AE', 'Abu Dhabi'), ('AE-AJ', 'AE', 'Ajman'), ('AE-DU', 'AE', 'Dubai'),
  ('AE-FU', 'AE', 'Fujairah'), ('AE-RK', 'AE', 'Ras Al Khaimah'), ('AE-SH', 'AE', 'Sharjah'),
  ('AE-UQ', 'AE', 'Umm Al Quwain');

-- ===========================================================================
-- 2. Company profile and regional columns
-- ===========================================================================

alter table public.tenant_settings
  add column country_code   text references public.region_countries (code) on delete restrict,
  add column state_code     text check (char_length(btrim(state_code)) between 2 and 80),
  add column time_format    text check (time_format in ('12h', '24h')),
  add column date_format    text check (date_format in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD', 'DD-MM-YYYY',
                                                        'DD.MM.YYYY', 'D MMM YYYY')),
  add column number_format  text check (number_format in ('comma_dot', 'indian', 'dot_comma', 'space_comma',
                                                          'apostrophe_dot')),
  add column support_name   text check (char_length(btrim(support_name)) between 2 and 120),
  add column support_email  text check (char_length(support_email) <= 254
                                        and support_email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  -- Stored in international form (+ country code, then digits), ready for the standard's phone rule
  -- (§12.4, build step 5), so step 5 has nothing to convert here.
  add column support_phone  text check (support_phone ~ '^\+[1-9][0-9]{6,14}$'),
  -- The three are given together or not at all.
  add constraint tenant_settings_support_together check (
    (support_name is null) = (support_email is null) and (support_name is null) = (support_phone is null));

create index tenant_settings_country_idx on public.tenant_settings (country_code);

comment on column public.tenant_settings.country_code is
  'The company''s country (ISO 3166-1 alpha-2). Choosing it fills in the usual formats; each stays editable.';
comment on column public.tenant_settings.state_code is
  'State or region: an ISO 3166-2 code from region_states when the country has a list there, else plain text. Optional.';
comment on column public.tenant_settings.time_format is '12h or 24h clock in every screen of this company.';
comment on column public.tenant_settings.date_format is 'How dates are written, from a fixed list.';
comment on column public.tenant_settings.number_format is
  'How numbers and amounts are grouped: comma_dot 1,234,567.89 · indian 12,34,567.89 · dot_comma 1.234.567,89 · '
  'space_comma 1 234 567,89 · apostrophe_dot 1''234''567.89.';
comment on column public.tenant_settings.support_name is
  'Who this company''s staff and customers contact for help (standard 2.3). Shown in the help menu and email footers.';
comment on column public.tenant_settings.support_phone is 'Support number in international form, e.g. +919876543210.';

-- Country, then formats: fills what was not given (a new company, or a format emptied directly).
-- A country change that keeps the old state empties the state (review S2). Checks the state against
-- the country's list, and keeps the support contact from being emptied once given.
create or replace function app.tg_tenant_settings_region() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_country public.region_countries%rowtype;
begin
  if tg_op = 'INSERT' and new.country_code is null then
    select * into v_country from public.region_countries c
    where c.phone_code = new.phone_country_code order by c.sort_order, c.code limit 1;
    new.country_code := v_country.code;
  end if;
  if new.country_code is not null and (new.time_format is null or new.date_format is null or new.number_format is null) then
    select * into v_country from public.region_countries c where c.code = new.country_code;
    new.time_format := coalesce(new.time_format, v_country.time_format);
    new.date_format := coalesce(new.date_format, v_country.date_format);
    new.number_format := coalesce(new.number_format, v_country.number_format);
  end if;
  if tg_op = 'UPDATE' and new.country_code is distinct from old.country_code
     and new.state_code is not distinct from old.state_code then
    new.state_code := null;
  end if;
  new.state_code := nullif(btrim(new.state_code), '');
  if new.state_code is not null
     and exists (select 1 from public.region_states s where s.country_code = new.country_code)
     and not exists (select 1 from public.region_states s where s.country_code = new.country_code and s.code = new.state_code) then
    raise exception 'Choose a state from the list for this country.' using errcode = '23514';
  end if;
  new.support_name := nullif(btrim(new.support_name), '');
  new.support_email := nullif(lower(btrim(new.support_email)), '');
  if tg_op = 'UPDATE' and old.support_name is not null and new.support_name is null then
    raise exception 'The support contact can be changed but not removed.' using errcode = '23514';
  end if;
  return new;
end;
$$;

comment on function app.tg_tenant_settings_region() is
  'Fills a new company''s country from its phone code and its formats from its country; checks the state; '
  'keeps the support contact from being emptied once given (standard 2.3, 2.4).';

create trigger tenant_settings_region before insert or update on public.tenant_settings
  for each row execute function app.tg_tenant_settings_region();

-- Existing companies: the same rule as a new company.
update public.tenant_settings ts
set country_code = (select c.code from public.region_countries c where c.phone_code = ts.phone_country_code
                    order by c.sort_order, c.code limit 1)
where ts.country_code is null;
update public.tenant_settings ts
set time_format = c.time_format, date_format = c.date_format, number_format = c.number_format
from public.region_countries c
where c.code = ts.country_code and (ts.time_format is null or ts.date_format is null or ts.number_format is null);

-- Standard 2.4: no company without a country, time format and date format (number format too).
-- A company whose phone code is not on the list stops this migration here, rather than guessing.
alter table public.tenant_settings
  alter column country_code set not null,
  alter column time_format set not null,
  alter column date_format set not null,
  alter column number_format set not null;

-- ===========================================================================
-- 3. The Owner's company settings save (DL-1551 version, otherwise unchanged) now takes the support
--    contact and the formats. Currency, time zone and phone code stay with the super admin.
-- ===========================================================================

create or replace function app.admin_save_company_settings(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_display text := app.admin_text(p, 'display_name');
  v_sing text := app.admin_text(p, 'customer_label_singular');
  v_plur text := app.admin_text(p, 'customer_label_plural');
  v_desk text := app.admin_text(p, 'front_desk_label');
  v_idle integer := (p ->> 'idle_sign_out_minutes')::integer;
  v_overdue integer := (p ->> 'cash_overdue_after_hours')::integer;
  v_limit numeric := (p ->> 'external_driver_cash_limit_amount')::numeric;
  v_sup_name text := app.admin_text(p, 'support_name');
  v_sup_email text := lower(app.admin_text(p, 'support_email'));
  v_sup_phone text := app.admin_text(p, 'support_phone');
  v_country text := upper(app.admin_text(p, 'country_code'));
  v_state text := app.admin_text(p, 'state_code');
  v_time text := app.admin_text(p, 'time_format');
  v_date text := app.admin_text(p, 'date_format');
  v_number text := app.admin_text(p, 'number_format');
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if v_display is null or char_length(v_display) not between 2 and 120 then
    perform app.admin_fail('display_name_invalid', 'Give the company display name.');
  end if;
  if v_sing is null or v_plur is null or char_length(v_sing) > 40 or char_length(v_plur) > 40 then
    perform app.admin_fail('label_invalid', 'Give the customer word, one and many, up to 40 characters.');
  end if;
  if v_desk is null or char_length(v_desk) > 40 then
    perform app.admin_fail('desk_label_invalid', 'Give the front-desk label, up to 40 characters.');
  end if;
  if coalesce(p ->> 'sign_in_method', '') not in ('password', 'password_email_otp', 'email_otp') then
    perform app.admin_fail('value_invalid', 'Choose a sign-in method.', '22023');
  end if;
  if v_idle is null or v_idle not between 5 and 480 then
    perform app.admin_fail('idle_invalid', 'Idle sign-out is 5 to 480 minutes.');
  end if;
  if v_overdue is null or v_overdue not between 1 and 72 then
    perform app.admin_fail('overdue_invalid', 'Cash is overdue after 1 to 72 hours.');
  end if;
  if v_limit is null or v_limit < 0 or v_limit > 9999999 or v_limit <> round(v_limit, 2) then
    perform app.admin_fail('limit_invalid', 'Give a cash limit of 0 or more, with at most two decimals.');
  end if;
  if coalesce(p ->> 'cancellation_control', '') not in ('any_staff_with_reason', 'needs_approval', 'needs_customer_code') then
    perform app.admin_fail('value_invalid', 'Choose a cancellation control.', '22023');
  end if;
  -- Standard 2.3: the support contact is required.
  if v_sup_name is null or char_length(v_sup_name) not between 2 and 120 then
    perform app.admin_fail('support_name_invalid', 'Give the support name, 2 to 120 characters.');
  end if;
  if v_sup_email is null or char_length(v_sup_email) > 254
     or v_sup_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    perform app.admin_fail('support_email_invalid', 'Give a valid support email.');
  end if;
  if v_sup_phone is null or v_sup_phone !~ '^\+[1-9][0-9]{6,14}$' then
    perform app.admin_fail('support_phone_invalid', 'Give a valid support number.');
  end if;
  -- Standard 2.4: country and formats.
  if v_country is null or not exists (select 1 from public.region_countries c where c.code = v_country) then
    perform app.admin_fail('country_invalid', 'Choose a country.');
  end if;
  if v_state is not null and (char_length(v_state) not between 2 and 80
     or (exists (select 1 from public.region_states s where s.country_code = v_country)
         and not exists (select 1 from public.region_states s where s.country_code = v_country and s.code = v_state))) then
    perform app.admin_fail('state_invalid', 'Choose a state from the list.');
  end if;
  if coalesce(v_time, '') not in ('12h', '24h')
     or coalesce(v_date, '') not in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD', 'DD-MM-YYYY', 'DD.MM.YYYY', 'D MMM YYYY')
     or coalesce(v_number, '') not in ('comma_dot', 'indian', 'dot_comma', 'space_comma', 'apostrophe_dot') then
    perform app.admin_fail('format_invalid', 'Choose a time, date and number format.');
  end if;

  update public.tenants set display_name = v_display where id = v_tenant and display_name is distinct from v_display;
  update public.tenant_settings
  set customer_label_singular = v_sing,
      customer_label_plural = v_plur,
      front_desk_label = v_desk,
      sign_in_method = p ->> 'sign_in_method',
      is_own_password_change_allowed = coalesce((p ->> 'is_own_password_change_allowed')::boolean, false),
      idle_sign_out_minutes = v_idle,
      is_front_desk_hub_tenant_wide = coalesce((p ->> 'is_front_desk_hub_tenant_wide')::boolean, false),
      is_contact_sharing_on = coalesce((p ->> 'is_contact_sharing_on')::boolean, true),
      cash_overdue_after_hours = v_overdue,
      external_driver_cash_limit_amount = v_limit,
      cancellation_control = p ->> 'cancellation_control',
      support_name = v_sup_name,
      support_email = v_sup_email,
      support_phone = v_sup_phone,
      country_code = v_country,
      state_code = v_state,
      time_format = v_time,
      date_format = v_date,
      number_format = v_number
  where tenant_id = v_tenant;
  return jsonb_build_object('ok', true);
end;
$$;

revoke execute on function app.admin_save_company_settings(jsonb) from public, anon, authenticated;
grant execute on function app.admin_save_company_settings(jsonb) to service_role;

-- ===========================================================================
-- 4. Support contact for email footers (server only)
-- ===========================================================================

-- The support contact of the company a person works for, for the footer of an email the server sends
-- them (a sign-in code goes out before the person has a session). Nothing for a platform person or a
-- company that has not given one. Service key only.
create or replace function public.support_contact_for_user(p_user_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('name', ts.support_name, 'email', ts.support_email, 'phone', ts.support_phone)
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.user_id = p_user_id and ts.support_name is not null
  limit 1;
$$;

comment on function public.support_contact_for_user(uuid) is
  'Support contact of the person''s company, for email footers (standard 2.3). Service key only.';

revoke execute on function public.support_contact_for_user(uuid) from public, anon, authenticated;
grant execute on function public.support_contact_for_user(uuid) to service_role;

-- The same for the code-only sign-in email, where the server knows only the username typed (review
-- S3). Usernames are unique across HomeDesk. Called after the reply is sent, so it never changes the
-- answer time; nothing for an unknown username. Service key only.
create or replace function public.support_contact_for_username(p_username text) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('name', ts.support_name, 'email', ts.support_email, 'phone', ts.support_phone)
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.username = lower(btrim(p_username)) and ts.support_name is not null
  limit 1;
$$;

comment on function public.support_contact_for_username(text) is
  'Support contact of the company of the person with this username, for the code-only sign-in email footer. Service key only.';

revoke execute on function public.support_contact_for_username(text) from public, anon, authenticated;
grant execute on function public.support_contact_for_username(text) to service_role;

revoke execute on function app.tg_tenant_settings_region() from public, anon, authenticated;
