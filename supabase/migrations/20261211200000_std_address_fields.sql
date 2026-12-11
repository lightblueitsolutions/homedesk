-- Standard v4.1 step 6: structured addresses (§12.5).
-- Approved for build by Ibrahim on 10 Dec 2026 (message cmsg_018iPxArNKZrka8CPzWioQG16EUNhKEdn85EpoA1mTbaPg,
-- "okay" to steps 3-18). Tier C cards TC-P9M6-01..04 (docs/tier-c/p9-m6-address-fields.md). Decisions DL-2700..DL-2716.
--
-- Every address (company, branch, customer) is now: line 1 (required), line 2, line 3, city (required),
-- state (required where the country has states; ISO 3166-2 list where we have one, else text), country
-- (ISO 3166-1 alpha-2, required) and postal code (required where the country uses one, checked against
-- that country's pattern).
--
--   1. region_countries learns each country's postal code word, pattern and example, and whether it has
--      states; region_states gets the lists for US, CA, AU and MY (IN and AE came with step 4).
--   2. Shared checks: app.address_problem() (one rule for every address), app.address_state_label(),
--      app.address_compose() (the one-line text old screens, slips and messages still read).
--   3. branches and customer_addresses get the new columns. The old one-line column (branches.address,
--      customer_addresses.address_text) stays and is now written by the database from the parts, so
--      every existing reader keeps working. pin_code stays as the postal code column (its database name
--      is kept, like tenant_id and branch: audit section C) and now takes any country's postal code.
--   4. Existing rows: the old line moves into line 1 word for word, nothing is lost; country is the
--      company's country; postal code is the old pin code. City stays empty until the next edit, when it
--      is asked for (DL-2703).
--   5. A writer that still sends only the old one line (the public booking page, the AI connector, the
--      customer import, seeds) keeps working: the line becomes line 1 and the company's country is used
--      (DL-2704). Screens that use the shared address form send the parts.
--   6. tenant_settings gets the company's registered address (§2.3), optional until first given.
--   7. The branch save, company settings save, create_customer and the first entry's new address take
--      the parts.
--
-- Not changed here: branch country/state overrides and formats (step 7, other columns), phone columns
-- (step 5). Database names stay tenant_id and branch.

-- ===========================================================================
-- 1. Reference lists: postal codes and states
-- ===========================================================================

alter table public.region_countries
  -- The word the form uses for the postal code. Null pattern: the country does not use postal codes.
  add column postal_label   text not null default 'postal_code'
                            check (postal_label in ('pin_code', 'zip_code', 'postcode', 'postal_code', 'eircode')),
  add column postal_pattern text check (char_length(postal_pattern) between 3 and 200),
  add column postal_example text check (char_length(postal_example) between 2 and 12),
  -- The country is divided into states or regions that belong in an address: the state is required.
  add column has_states     boolean not null default false,
  add constraint region_countries_postal_together check ((postal_pattern is null) = (postal_example is null));

comment on column public.region_countries.postal_label is
  'What the postal code is called in this country (PIN code, ZIP code, Postcode, Eircode, Postal code).';
comment on column public.region_countries.postal_pattern is
  'Postal code pattern after trimming, upper case and single spaces. Null: the country uses none and the field is hidden.';
comment on column public.region_countries.has_states is
  'Addresses here need a state or region: from region_states when the country has a list, else typed.';

update public.region_countries c
set postal_label = v.label, postal_pattern = v.pattern, postal_example = v.example, has_states = v.states
from (values
  ('IN', 'pin_code',    '^[1-9][0-9]{5}$',                                          '682001',   true),
  ('AE', 'postal_code', null,                                                       null,       true),
  ('SA', 'postal_code', '^[0-9]{5}(-[0-9]{4})?$',                                   '11564',    false),
  ('QA', 'postal_code', null,                                                       null,       false),
  ('OM', 'postal_code', '^[0-9]{3}$',                                               '112',      false),
  ('KW', 'postal_code', '^[0-9]{5}$',                                               '13001',    false),
  ('BH', 'postal_code', '^[0-9]{3,4}$',                                             '317',      false),
  ('LK', 'postal_code', '^[0-9]{5}$',                                               '00100',    false),
  ('BD', 'postal_code', '^[0-9]{4}$',                                               '1212',     false),
  ('NP', 'postal_code', '^[0-9]{5}$',                                               '44600',    false),
  ('PK', 'postal_code', '^[0-9]{5}$',                                               '44000',    false),
  ('MV', 'postal_code', '^[0-9]{5}$',                                               '20026',    false),
  ('SG', 'postal_code', '^[0-9]{6}$',                                               '238859',   false),
  ('MY', 'postcode',    '^[0-9]{5}$',                                               '50450',    true),
  ('ID', 'postal_code', '^[0-9]{5}$',                                               '10110',    false),
  ('PH', 'postal_code', '^[0-9]{4}$',                                               '1000',     false),
  ('TH', 'postal_code', '^[0-9]{5}$',                                               '10110',    false),
  ('GB', 'postcode',    '^[A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2}$',                 'SW1A 1AA', false),
  ('IE', 'eircode',     '^[A-Z][0-9][0-9W] ?[0-9A-Z]{4}$',                           'D02 X285', false),
  ('DE', 'postal_code', '^[0-9]{5}$',                                               '10115',    false),
  ('FR', 'postal_code', '^[0-9]{5}$',                                               '75001',    false),
  ('NL', 'postcode',    '^[1-9][0-9]{3} ?[A-Z]{2}$',                                 '1012 JS',  false),
  ('CH', 'postal_code', '^[0-9]{4}$',                                               '8001',     false),
  ('US', 'zip_code',    '^[0-9]{5}(-[0-9]{4})?$',                                   '10001',    true),
  ('CA', 'postal_code', '^[ABCEGHJ-NPRSTVXY][0-9][ABCEGHJ-NPRSTV-Z] ?[0-9][ABCEGHJ-NPRSTV-Z][0-9]$', 'K1A 0B1', true),
  ('AU', 'postcode',    '^[0-9]{4}$',                                               '2000',     true),
  ('NZ', 'postcode',    '^[0-9]{4}$',                                               '6011',     false),
  ('ZA', 'postal_code', '^[0-9]{4}$',                                               '2001',     false),
  ('KE', 'postal_code', '^[0-9]{5}$',                                               '00100',    false),
  ('NG', 'postal_code', '^[0-9]{6}$',                                               '100001',   false),
  ('EG', 'postal_code', '^[0-9]{5}$',                                               '11511',    false)
) as v(code, label, pattern, example, states)
where c.code = v.code;

-- ISO 3166-2 lists for the countries above that have states in an address.
insert into public.region_states (code, country_code, name) values
  ('US-AL', 'US', 'Alabama'), ('US-AK', 'US', 'Alaska'), ('US-AZ', 'US', 'Arizona'), ('US-AR', 'US', 'Arkansas'),
  ('US-CA', 'US', 'California'), ('US-CO', 'US', 'Colorado'), ('US-CT', 'US', 'Connecticut'),
  ('US-DE', 'US', 'Delaware'), ('US-DC', 'US', 'District of Columbia'), ('US-FL', 'US', 'Florida'),
  ('US-GA', 'US', 'Georgia'), ('US-HI', 'US', 'Hawaii'), ('US-ID', 'US', 'Idaho'), ('US-IL', 'US', 'Illinois'),
  ('US-IN', 'US', 'Indiana'), ('US-IA', 'US', 'Iowa'), ('US-KS', 'US', 'Kansas'), ('US-KY', 'US', 'Kentucky'),
  ('US-LA', 'US', 'Louisiana'), ('US-ME', 'US', 'Maine'), ('US-MD', 'US', 'Maryland'),
  ('US-MA', 'US', 'Massachusetts'), ('US-MI', 'US', 'Michigan'), ('US-MN', 'US', 'Minnesota'),
  ('US-MS', 'US', 'Mississippi'), ('US-MO', 'US', 'Missouri'), ('US-MT', 'US', 'Montana'),
  ('US-NE', 'US', 'Nebraska'), ('US-NV', 'US', 'Nevada'), ('US-NH', 'US', 'New Hampshire'),
  ('US-NJ', 'US', 'New Jersey'), ('US-NM', 'US', 'New Mexico'), ('US-NY', 'US', 'New York'),
  ('US-NC', 'US', 'North Carolina'), ('US-ND', 'US', 'North Dakota'), ('US-OH', 'US', 'Ohio'),
  ('US-OK', 'US', 'Oklahoma'), ('US-OR', 'US', 'Oregon'), ('US-PA', 'US', 'Pennsylvania'),
  ('US-RI', 'US', 'Rhode Island'), ('US-SC', 'US', 'South Carolina'), ('US-SD', 'US', 'South Dakota'),
  ('US-TN', 'US', 'Tennessee'), ('US-TX', 'US', 'Texas'), ('US-UT', 'US', 'Utah'), ('US-VT', 'US', 'Vermont'),
  ('US-VA', 'US', 'Virginia'), ('US-WA', 'US', 'Washington'), ('US-WV', 'US', 'West Virginia'),
  ('US-WI', 'US', 'Wisconsin'), ('US-WY', 'US', 'Wyoming'),
  ('CA-AB', 'CA', 'Alberta'), ('CA-BC', 'CA', 'British Columbia'), ('CA-MB', 'CA', 'Manitoba'),
  ('CA-NB', 'CA', 'New Brunswick'), ('CA-NL', 'CA', 'Newfoundland and Labrador'),
  ('CA-NS', 'CA', 'Nova Scotia'), ('CA-NT', 'CA', 'Northwest Territories'), ('CA-NU', 'CA', 'Nunavut'),
  ('CA-ON', 'CA', 'Ontario'), ('CA-PE', 'CA', 'Prince Edward Island'), ('CA-QC', 'CA', 'Quebec'),
  ('CA-SK', 'CA', 'Saskatchewan'), ('CA-YT', 'CA', 'Yukon'),
  ('AU-ACT', 'AU', 'Australian Capital Territory'), ('AU-NSW', 'AU', 'New South Wales'),
  ('AU-NT', 'AU', 'Northern Territory'), ('AU-QLD', 'AU', 'Queensland'), ('AU-SA', 'AU', 'South Australia'),
  ('AU-TAS', 'AU', 'Tasmania'), ('AU-VIC', 'AU', 'Victoria'), ('AU-WA', 'AU', 'Western Australia'),
  ('MY-01', 'MY', 'Johor'), ('MY-02', 'MY', 'Kedah'), ('MY-03', 'MY', 'Kelantan'), ('MY-04', 'MY', 'Melaka'),
  ('MY-05', 'MY', 'Negeri Sembilan'), ('MY-06', 'MY', 'Pahang'), ('MY-07', 'MY', 'Pulau Pinang'),
  ('MY-08', 'MY', 'Perak'), ('MY-09', 'MY', 'Perlis'), ('MY-10', 'MY', 'Selangor'), ('MY-11', 'MY', 'Terengganu'),
  ('MY-12', 'MY', 'Sabah'), ('MY-13', 'MY', 'Sarawak'), ('MY-14', 'MY', 'Wilayah Persekutuan Kuala Lumpur'),
  ('MY-15', 'MY', 'Wilayah Persekutuan Labuan'), ('MY-16', 'MY', 'Wilayah Persekutuan Putrajaya');

-- A company in one of these four countries whose state was typed before the list existed: the typed
-- text becomes the list's code when it matches a name ("Texas"), a short code ("TX") or a full code
-- ("US-TX"); anything else is emptied (the Owner picks it again). DL-2702, DL-2714.
-- These backfills switch the tables' own triggers off, so they write no activity rows and leave
-- updated_at alone (DL-2711).
alter table public.tenant_settings disable trigger user;
update public.tenant_settings ts set state_code = (
    select s.code from public.region_states s
    where s.country_code = ts.country_code
      and (lower(s.name) = lower(btrim(ts.state_code)) or s.code = upper(btrim(ts.state_code))
           or s.code = ts.country_code || '-' || upper(btrim(ts.state_code)))
    order by s.code limit 1)
where ts.country_code in ('US', 'CA', 'AU', 'MY') and ts.state_code is not null
  and not exists (select 1 from public.region_states s where s.country_code = ts.country_code and s.code = ts.state_code);
alter table public.tenant_settings enable trigger user;

-- ===========================================================================
-- 2. Shared rules
-- ===========================================================================

-- Postal code as stored: trimmed, upper case, single spaces; empty is null. Where the country's form
-- has no space (PIN code, ZIP code), spaces are taken out, so "682 016" is stored as 682016.
create or replace function app.address_postal_normal(p text, p_country text default null) returns text
language sql stable
set search_path = ''
as $$
  select case
    when nullif(btrim(coalesce(p, '')), '') is null then null
    when exists (select 1 from public.region_countries c where c.code = p_country
                 and c.postal_pattern is not null and position(' ' in c.postal_pattern) = 0)
      then upper(regexp_replace(p, '\s+', '', 'g'))
    else upper(regexp_replace(btrim(p), '\s+', ' ', 'g')) end;
$$;

-- The one rule for every address (standard 12.5). Returns the problem's key, or null when the address
-- is fine. Keys: address_line1_invalid, address_line_invalid, address_city_invalid,
-- address_country_invalid, address_state_invalid, address_postal_invalid.
create or replace function app.address_problem(p_line1 text, p_line2 text, p_line3 text, p_city text,
                                               p_state text, p_country text, p_postal text) returns text
language plpgsql stable
set search_path = ''
as $$
declare
  v_country public.region_countries%rowtype;
  v_postal  text := app.address_postal_normal(p_postal, upper(btrim(p_country)));
begin
  if nullif(btrim(p_line1), '') is null or char_length(btrim(p_line1)) > 120 then
    return 'address_line1_invalid';
  end if;
  if char_length(btrim(coalesce(p_line2, ''))) > 120 or char_length(btrim(coalesce(p_line3, ''))) > 120 then
    return 'address_line_invalid';
  end if;
  if nullif(btrim(p_city), '') is null or char_length(btrim(p_city)) > 80 then
    return 'address_city_invalid';
  end if;
  select * into v_country from public.region_countries c where c.code = upper(btrim(p_country));
  if not found then
    return 'address_country_invalid';
  end if;
  if nullif(btrim(p_state), '') is null then
    if v_country.has_states then
      return 'address_state_invalid';
    end if;
  elsif char_length(btrim(p_state)) not between 2 and 80
     or (exists (select 1 from public.region_states s where s.country_code = v_country.code)
         and not exists (select 1 from public.region_states s where s.country_code = v_country.code and s.code = btrim(p_state))) then
    return 'address_state_invalid';
  end if;
  if v_country.postal_pattern is null then
    if v_postal is not null then
      return 'address_postal_invalid';
    end if;
  elsif v_postal is null or v_postal !~ v_country.postal_pattern then
    return 'address_postal_invalid';
  end if;
  return null;
end;
$$;

comment on function app.address_problem(text, text, text, text, text, text, text) is
  'Standard 12.5 check for any address; returns a problem key or null. Used by the address triggers and the saves.';

-- Plain-language message for a problem key (the screens show their own language-file text).
create or replace function app.address_problem_message(p_key text) returns text
language sql immutable
set search_path = ''
as $$
  select case p_key
    when 'address_line1_invalid' then 'Give address line 1, up to 120 characters.'
    when 'address_line_invalid' then 'Address lines 2 and 3 are up to 120 characters.'
    when 'address_city_invalid' then 'Give the city, up to 80 characters.'
    when 'address_country_invalid' then 'Choose a country.'
    when 'address_state_invalid' then 'Choose the state for this country.'
    when 'address_postal_invalid' then 'Give a postal code in this country''s form.'
    else 'Check the address.' end;
$$;

-- The state as people read it: the list name, else the typed text.
create or replace function app.address_state_label(p_country text, p_state text) returns text
language sql stable
set search_path = ''
as $$
  select coalesce((select s.name from public.region_states s where s.country_code = p_country and s.code = p_state),
                  nullif(btrim(p_state), ''));
$$;

-- The one-line address that slips, field screens, messages and older readers show. The postal code
-- is not in it: those readers show pin_code beside it, as before.
create or replace function app.address_compose(p_line1 text, p_line2 text, p_line3 text, p_city text,
                                               p_state_label text) returns text
language sql immutable
set search_path = ''
as $$
  select concat_ws(', ', nullif(btrim(p_line1), ''), nullif(btrim(p_line2), ''), nullif(btrim(p_line3), ''),
                   nullif(btrim(p_city), ''), nullif(btrim(p_state_label), ''));
$$;

-- ===========================================================================
-- 3. Branches
-- ===========================================================================

alter table public.branches
  add column address_line1 text check (char_length(btrim(address_line1)) between 1 and 500),
  add column address_line2 text check (char_length(btrim(address_line2)) between 1 and 120),
  add column address_line3 text check (char_length(btrim(address_line3)) between 1 and 120),
  add column city          text check (char_length(btrim(city)) between 1 and 80),
  add column state_code    text check (char_length(btrim(state_code)) between 2 and 80),
  add column country_code  text references public.region_countries (code) on delete restrict;

create index branches_country_idx on public.branches (country_code);

comment on column public.branches.address is
  'One-line address written by the database from the address parts (line 1 to 3, city, state). Read-only for writers that send the parts.';
comment on column public.branches.address_line1 is 'Address line 1 (standard 12.5). Older rows hold the whole old address here.';
comment on column public.branches.city is 'City. Empty only on branches saved before 11 Dec 2026, until their next edit.';
comment on column public.branches.state_code is
  'The address''s state: ISO 3166-2 code when the country has a list in region_states, else text.';
comment on column public.branches.country_code is 'The address''s country (ISO 3166-1 alpha-2).';
comment on column public.branches.pin_code is
  'Postal code of the address (any country; the name is kept). Empty when the country uses none.';

-- Postal code of any country (checked per country by the trigger below).
alter table public.branches drop constraint branches_pin_code_check;
alter table public.branches alter column pin_code drop not null;
alter table public.branches add constraint branches_pin_code_check check (pin_code ~ '^[0-9A-Z][0-9A-Z -]{1,9}$');

-- Existing branches: the old line becomes line 1, word for word; the company's country.
-- Triggers off: no activity rows, updated_at unchanged (DL-2711).
alter table public.branches disable trigger user;
update public.branches b
set address_line1 = b.address,
    country_code = (select ts.country_code from public.tenant_settings ts where ts.tenant_id = b.tenant_id);
alter table public.branches enable trigger user;

-- The one-line address is built from up to five parts, so it may be longer than one line was (DL-2713).
alter table public.branches drop constraint branches_address_check;
alter table public.branches add constraint branches_address_check
  check (char_length(btrim(address)) between 5 and 1000);

-- A writer that sends the parts gets them checked and the one-line address written from them. A writer
-- that sends only the old line (seeds, older tests) gets it as line 1 and the company's country.
create or replace function app.tg_branches_address() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_parts_changed boolean;
  v_problem text;
begin
  -- Insert: no one-line text means the parts are the address. Both given: the parts count, unless
  -- they are an older row's shape (whole text in line 1, no city), e.g. a copied row.
  v_parts_changed := case when tg_op = 'INSERT' then new.address_line1 is not null
      and (new.address is null or new.city is not null or new.address_line1 is distinct from new.address)
    else new.address_line1 is distinct from old.address_line1 or new.address_line2 is distinct from old.address_line2
      or new.address_line3 is distinct from old.address_line3 or new.city is distinct from old.city
      or new.state_code is distinct from old.state_code or new.country_code is distinct from old.country_code end;
  if not v_parts_changed and (tg_op = 'INSERT' or new.address is distinct from old.address) then
    -- Old one-line writer (or a copied older row, whose line 1 already is the text).
    -- An address already in parts cannot be replaced by one line: that would lose its parts (DL-2712).
    if tg_op = 'UPDATE' and old.city is not null then
      raise exception '%', app.address_problem_message('address_line1_invalid')
        using errcode = '23514', hint = 'address_line1_invalid';
    end if;
    new.address_line1 := btrim(new.address);
    new.address_line2 := null;
    new.address_line3 := null;
    new.city := null;
    new.state_code := null;
    new.country_code := coalesce(new.country_code,
      (select ts.country_code from public.tenant_settings ts where ts.tenant_id = new.tenant_id));
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
    -- A missing postal code is refused where the country uses one, as the old "pin code always given"
    -- rule did (re-review NS1, DL-2715).
    if new.pin_code is null and exists (select 1 from public.region_countries c where c.code = new.country_code
         and c.postal_pattern is not null) then
      raise exception '%', app.address_problem_message('address_postal_invalid')
        using errcode = '23514', hint = 'address_postal_invalid';
    end if;
    -- A postal code that does not fit the country is kept in the text, not refused: one-line writers
    -- (the public booking page) cannot show a field error. The next edit asks for it (DL-2715).
    if new.pin_code is not null and exists (select 1 from public.region_countries c where c.code = new.country_code
         and (c.postal_pattern is null or new.pin_code !~ c.postal_pattern)) then
      new.address_line1 := left(new.address_line1 || ', ' || new.pin_code, 500);
      new.address := left(btrim(new.address) || ', ' || new.pin_code, 1000);
      new.pin_code := null;
    end if;
    return new;
  elsif v_parts_changed then
    new.address_line1 := nullif(btrim(new.address_line1), '');
    new.address_line2 := nullif(btrim(new.address_line2), '');
    new.address_line3 := nullif(btrim(new.address_line3), '');
    new.city := nullif(btrim(new.city), '');
    new.state_code := nullif(btrim(new.state_code), '');
    new.country_code := upper(btrim(new.country_code));
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
    v_problem := app.address_problem(new.address_line1, new.address_line2, new.address_line3, new.city,
                                     new.state_code, new.country_code, new.pin_code);
    if v_problem is not null then
      raise exception '%', app.address_problem_message(v_problem) using errcode = '23514', hint = v_problem;
    end if;
    new.address := app.address_compose(new.address_line1, new.address_line2, new.address_line3, new.city,
                                       app.address_state_label(new.country_code, new.state_code));
    return new;
  else
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
  end if;
  -- The postal code on its own (old writers, or unchanged parts): checked against the country.
  if tg_op = 'INSERT' or new.pin_code is distinct from old.pin_code then
    if exists (select 1 from public.region_countries c where c.code = new.country_code
               and ((c.postal_pattern is null and new.pin_code is not null)
                    or (c.postal_pattern is not null and (new.pin_code is null or new.pin_code !~ c.postal_pattern)))) then
      raise exception '%', app.address_problem_message('address_postal_invalid')
        using errcode = '23514', hint = 'address_postal_invalid';
    end if;
  end if;
  return new;
end;
$$;

comment on function app.tg_branches_address() is
  'Standard 12.5: checks a branch address''s parts and writes the one-line address from them; an old one-line writer gets line 1.';

create trigger branches_aa_address before insert or update on public.branches
  for each row execute function app.tg_branches_address();

alter table public.branches alter column address_line1 set not null;
alter table public.branches alter column country_code set not null;

-- ===========================================================================
-- 4. Customer addresses
-- ===========================================================================

alter table public.customer_addresses
  add column address_line1 text check (char_length(btrim(address_line1)) between 1 and 500),
  add column address_line2 text check (char_length(btrim(address_line2)) between 1 and 120),
  add column address_line3 text check (char_length(btrim(address_line3)) between 1 and 120),
  add column city          text check (char_length(btrim(city)) between 1 and 80),
  add column state_code    text check (char_length(btrim(state_code)) between 2 and 80),
  add column country_code  text references public.region_countries (code) on delete restrict;

create index customer_addresses_country_idx on public.customer_addresses (country_code);

comment on column public.customer_addresses.address_text is
  'One-line address written by the database from the address parts. Erased text reads Removed.';
comment on column public.customer_addresses.address_line1 is 'Address line 1 (standard 12.5). Older rows hold the whole old address here.';
comment on column public.customer_addresses.city is 'City. Empty on addresses saved before 11 Dec 2026 or by one-line writers, until the next edit.';
comment on column public.customer_addresses.pin_code is
  'Postal code of the address (any country; the name is kept). Empty when the country uses none.';

-- Postal code of any country; the "pin code always given" rule becomes the per-country rule below.
alter table public.customer_addresses drop constraint customer_addresses_pin_code_check;
alter table public.customer_addresses add constraint customer_addresses_pin_code_check
  check (pin_code ~ '^[0-9A-Z][0-9A-Z -]{1,9}$');
alter table public.customer_addresses drop constraint customer_addresses_check;

-- Existing addresses: the old line becomes line 1, word for word; the company's country. Erased ones
-- keep nothing.
-- Triggers off: the old activity trigger does not hide the new columns yet, and the backfill must not
-- write every address into the activity log or touch updated_at (review B1, DL-2711).
alter table public.customer_addresses disable trigger user;
update public.customer_addresses a
set address_line1 = case when a.erased_at is null then a.address_text end,
    country_code = case when a.erased_at is null then
      (select ts.country_code from public.tenant_settings ts where ts.tenant_id = a.tenant_id) end;
alter table public.customer_addresses enable trigger user;

alter table public.customer_addresses drop constraint customer_addresses_address_text_check;
alter table public.customer_addresses add constraint customer_addresses_address_text_check
  check (char_length(btrim(address_text)) between 1 and 1000);

alter table public.customer_addresses
  add constraint customer_addresses_parts_check check (erased_at is not null or (address_line1 is not null and country_code is not null));

create or replace function app.tg_customer_addresses_parts() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_parts_changed boolean;
  v_problem text;
begin
  if new.erased_at is not null then
    -- Anonymised: nothing of the address is kept.
    new.address_line1 := null;
    new.address_line2 := null;
    new.address_line3 := null;
    new.city := null;
    new.state_code := null;
    new.country_code := null;
    return new;
  end if;
  -- Insert: no one-line text means the parts are the address. Both given: the parts count, unless
  -- they are an older row's shape (whole text in line 1, no city), e.g. a copied row.
  v_parts_changed := case when tg_op = 'INSERT' then new.address_line1 is not null
      and (new.address_text is null or new.city is not null or new.address_line1 is distinct from new.address_text)
    else new.address_line1 is distinct from old.address_line1 or new.address_line2 is distinct from old.address_line2
      or new.address_line3 is distinct from old.address_line3 or new.city is distinct from old.city
      or new.state_code is distinct from old.state_code or new.country_code is distinct from old.country_code end;
  if not v_parts_changed and (tg_op = 'INSERT' or new.address_text is distinct from old.address_text) then
    -- Old one-line writer (booking page, AI connector, import): the line is line 1.
    -- An address already in parts cannot be replaced by one line: that would lose its parts (DL-2712).
    if tg_op = 'UPDATE' and old.city is not null then
      raise exception '%', app.address_problem_message('address_line1_invalid')
        using errcode = '23514', hint = 'address_line1_invalid';
    end if;
    new.address_line1 := btrim(new.address_text);
    new.address_line2 := null;
    new.address_line3 := null;
    new.city := null;
    new.state_code := null;
    new.country_code := coalesce(new.country_code,
      (select ts.country_code from public.tenant_settings ts where ts.tenant_id = new.tenant_id));
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
    -- A missing postal code is refused where the country uses one, as the old "pin code always given"
    -- rule did (re-review NS1, DL-2715).
    if new.pin_code is null and exists (select 1 from public.region_countries c where c.code = new.country_code
         and c.postal_pattern is not null) then
      raise exception '%', app.address_problem_message('address_postal_invalid')
        using errcode = '23514', hint = 'address_postal_invalid';
    end if;
    -- A postal code that does not fit the country is kept in the text, not refused: one-line writers
    -- (the public booking page) cannot show a field error. The next edit asks for it (DL-2715).
    if new.pin_code is not null and exists (select 1 from public.region_countries c where c.code = new.country_code
         and (c.postal_pattern is null or new.pin_code !~ c.postal_pattern)) then
      new.address_line1 := left(new.address_line1 || ', ' || new.pin_code, 500);
      new.address_text := left(btrim(new.address_text) || ', ' || new.pin_code, 1000);
      new.pin_code := null;
    end if;
    return new;
  elsif v_parts_changed then
    new.address_line1 := nullif(btrim(new.address_line1), '');
    new.address_line2 := nullif(btrim(new.address_line2), '');
    new.address_line3 := nullif(btrim(new.address_line3), '');
    new.city := nullif(btrim(new.city), '');
    new.state_code := nullif(btrim(new.state_code), '');
    new.country_code := upper(btrim(new.country_code));
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
    v_problem := app.address_problem(new.address_line1, new.address_line2, new.address_line3, new.city,
                                     new.state_code, new.country_code, new.pin_code);
    if v_problem is not null then
      raise exception '%', app.address_problem_message(v_problem) using errcode = '23514', hint = v_problem;
    end if;
    new.address_text := app.address_compose(new.address_line1, new.address_line2, new.address_line3, new.city,
                                            app.address_state_label(new.country_code, new.state_code));
    return new;
  else
    new.pin_code := app.address_postal_normal(new.pin_code, new.country_code);
  end if;
  if tg_op = 'INSERT' or new.pin_code is distinct from old.pin_code or new.country_code is distinct from old.country_code then
    if exists (select 1 from public.region_countries c where c.code = new.country_code
               and ((c.postal_pattern is null and new.pin_code is not null)
                    or (c.postal_pattern is not null and (new.pin_code is null or new.pin_code !~ c.postal_pattern)))) then
      raise exception '%', app.address_problem_message('address_postal_invalid')
        using errcode = '23514', hint = 'address_postal_invalid';
    end if;
  end if;
  return new;
end;
$$;

comment on function app.tg_customer_addresses_parts() is
  'Standard 12.5: checks a customer address''s parts and writes the one-line text from them; an old one-line '
  'writer gets line 1 and the company''s country; anonymising empties every part.';

-- Runs first among the before triggers (names sort), so the location trigger sees the final pin code.
create trigger customer_addresses_aa_parts before insert or update on public.customer_addresses
  for each row execute function app.tg_customer_addresses_parts();

-- The activity log keeps hiding what the address says (as it hid address_text and pin_code).
drop trigger customer_addresses_activity on public.customer_addresses;
create trigger customer_addresses_activity after insert or update on public.customer_addresses
  for each row execute function app.tg_activity_log('customers.address',
    'address_text,map_link,landmark,label_text,pin_code,latitude,longitude,address_line1,address_line2,address_line3,city,state_code,country_code');

-- One insert for a new customer address from a form's parts (create_customer, first entry).
-- Parts present: the shared address form. Only address_text: an older caller (kept working).
create or replace function app.customer_address_insert(p_tenant_id uuid, p_customer_id uuid, p jsonb,
                                                       p_is_default boolean, p_created_by uuid,
                                                       p_latitude numeric default null,
                                                       p_longitude numeric default null) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
  v_line1 text := nullif(btrim(p ->> 'address_line1'), '');
begin
  insert into public.customer_addresses
    (tenant_id, customer_id, label, label_text, address_text, address_line1, address_line2, address_line3, city,
     state_code, country_code, map_link, landmark, pin_code, latitude, longitude, is_default, created_by)
  values
    (p_tenant_id, p_customer_id, coalesce(nullif(p ->> 'label', ''), 'home'), nullif(btrim(p ->> 'label_text'), ''),
     -- With parts, the trigger writes the one-line text from them.
     case when v_line1 is null then btrim(p ->> 'address_text') end,
     v_line1, nullif(btrim(p ->> 'address_line2'), ''), nullif(btrim(p ->> 'address_line3'), ''),
     nullif(btrim(p ->> 'city'), ''), nullif(btrim(p ->> 'state_code'), ''),
     case when v_line1 is null then null else nullif(upper(btrim(p ->> 'country_code')), '') end,
     nullif(btrim(p ->> 'map_link'), ''), nullif(btrim(p ->> 'landmark'), ''), nullif(btrim(p ->> 'pin_code'), ''),
     p_latitude, p_longitude, p_is_default, p_created_by)
  returning id into v_id;
  return v_id;
end;
$$;

comment on function app.customer_address_insert(uuid, uuid, jsonb, boolean, uuid, numeric, numeric) is
  'Adds a customer address from a form: the parts (standard 12.5), or only address_text from older callers.';

-- create_customer (DL-2705: only the first-address branch changes): the first address goes through the helper.
create or replace function public.create_customer(
  p_mobile              text,
  p_name                text,
  p_source              text default 'phone',
  p_preferred_branch_id uuid default null,
  p_alternate_phone     text default null,
  p_gender              text default 'not_given',
  p_date_of_birth       date default null,
  p_address             jsonb default null
) returns table (customer_id uuid, is_existing boolean)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_mobile text;
  v_id     uuid;
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  v_mobile := app.normalise_phone(p_mobile, app.tenant_phone_country_code(v_tenant));
  if v_mobile is not null then
    select c.id into v_id from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
    if v_id is not null then
      customer_id := app.resolve_merged_customer(v_tenant, v_id);
      is_existing := true;
      return next;
      return;
    end if;
  end if;

  insert into public.customers (tenant_id, mobile, name, source, preferred_branch_id, alternate_phone, gender, date_of_birth)
  values (v_tenant, v_mobile, p_name, coalesce(p_source, 'phone'), p_preferred_branch_id, p_alternate_phone,
          coalesce(p_gender, 'not_given'), p_date_of_birth)
  returning id into v_id;

  -- Standard 12.5 (step 6): the address parts, or the older one line.
  if p_address is not null and (nullif(btrim(p_address ->> 'address_line1'), '') is not null
                                or nullif(btrim(p_address ->> 'address_text'), '') is not null) then
    perform app.customer_address_insert(v_tenant, v_id, p_address, true, null);
  end if;

  customer_id := v_id;
  is_existing := false;
  return next;
end;
$$;

-- The first entry's address: an existing one of the customer, or a new one from the form's parts.
create or replace function app.jobs_address_for_entry(p_tenant_id uuid, p_customer_id uuid, p_address_id uuid,
                                                      p_new jsonb) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_address_id is not null then
    select a.id into v_id from public.customer_addresses a
    where a.tenant_id = p_tenant_id and a.id = p_address_id
      and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null;
    if v_id is null then
      perform app.jobs_fail('address_invalid', 'Choose one of this customer''s addresses.');
    end if;
    return v_id;
  end if;
  if p_new is null or (nullif(btrim(p_new ->> 'address_line1'), '') is null
                       and nullif(btrim(p_new ->> 'address_text'), '') is null) then
    return null;
  end if;
  return app.customer_address_insert(
    p_tenant_id, p_customer_id, p_new,
    not exists (select 1 from public.customer_addresses x
                where x.tenant_id = p_tenant_id and x.customer_id = p_customer_id and x.is_default),
    app.current_staff_id(),
    nullif(p_new ->> 'latitude', '')::numeric, nullif(p_new ->> 'longitude', '')::numeric);
end;
$$;

-- ===========================================================================
-- 5. Company registered address (standard 2.3)
-- ===========================================================================

alter table public.tenant_settings
  add column address_line1        text check (char_length(btrim(address_line1)) between 1 and 120),
  add column address_line2        text check (char_length(btrim(address_line2)) between 1 and 120),
  add column address_line3        text check (char_length(btrim(address_line3)) between 1 and 120),
  add column address_city         text check (char_length(btrim(address_city)) between 1 and 80),
  add column address_state_code   text check (char_length(btrim(address_state_code)) between 2 and 80),
  add column address_country_code text references public.region_countries (code) on delete restrict,
  add column address_postal_code  text check (address_postal_code ~ '^[0-9A-Z][0-9A-Z -]{1,9}$'),
  -- Line 1, city and country come together, or the company has no registered address yet.
  add constraint tenant_settings_address_together check (
    (address_line1 is null) = (address_city is null) and (address_line1 is null) = (address_country_code is null));

create index tenant_settings_address_country_idx on public.tenant_settings (address_country_code);

comment on column public.tenant_settings.address_line1 is
  'Registered address (standard 2.3, 12.5): line 1. Empty until the Owner first gives it; then it can be changed but not removed.';
comment on column public.tenant_settings.address_country_code is 'Registered address country (ISO 3166-1 alpha-2).';
comment on column public.tenant_settings.address_state_code is
  'Registered address state: ISO 3166-2 code when the country has a list, else text.';

create or replace function app.tg_tenant_settings_address() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_problem text;
begin
  new.address_line1 := nullif(btrim(new.address_line1), '');
  new.address_line2 := nullif(btrim(new.address_line2), '');
  new.address_line3 := nullif(btrim(new.address_line3), '');
  new.address_city := nullif(btrim(new.address_city), '');
  new.address_state_code := nullif(btrim(new.address_state_code), '');
  new.address_country_code := nullif(upper(btrim(new.address_country_code)), '');
  new.address_postal_code := app.address_postal_normal(new.address_postal_code, new.address_country_code);
  if tg_op = 'UPDATE' and old.address_line1 is not null and new.address_line1 is null then
    raise exception 'The registered address can be changed but not removed.' using errcode = '23514',
      hint = 'address_line1_invalid';
  end if;
  if new.address_line1 is null and new.address_line2 is null and new.address_line3 is null
     and new.address_city is null and new.address_state_code is null and new.address_country_code is null
     and new.address_postal_code is null then
    return new;
  end if;
  if tg_op = 'INSERT'
     or new.address_line1 is distinct from old.address_line1 or new.address_line2 is distinct from old.address_line2
     or new.address_line3 is distinct from old.address_line3 or new.address_city is distinct from old.address_city
     or new.address_state_code is distinct from old.address_state_code
     or new.address_country_code is distinct from old.address_country_code
     or new.address_postal_code is distinct from old.address_postal_code then
    v_problem := app.address_problem(new.address_line1, new.address_line2, new.address_line3, new.address_city,
                                     new.address_state_code, new.address_country_code, new.address_postal_code);
    if v_problem is not null then
      raise exception '%', app.address_problem_message(v_problem) using errcode = '23514', hint = v_problem;
    end if;
  end if;
  return new;
end;
$$;

create trigger tenant_settings_address before insert or update on public.tenant_settings
  for each row execute function app.tg_tenant_settings_address();

-- ===========================================================================
-- 6. Saves that take the parts
-- ===========================================================================

-- Reads the address parts of a save (admin doors), checks them, fails with the problem's key.
create or replace function app.admin_address_parts(p jsonb, p_prefix text default '')
returns table (line1 text, line2 text, line3 text, city text, state_code text, country_code text, postal_code text)
language plpgsql stable
set search_path = ''
as $$
declare
  v_problem text;
begin
  line1 := app.admin_text(p, p_prefix || 'address_line1');
  line2 := app.admin_text(p, p_prefix || 'address_line2');
  line3 := app.admin_text(p, p_prefix || 'address_line3');
  city := app.admin_text(p, p_prefix || 'city');
  state_code := app.admin_text(p, p_prefix || 'state_code');
  country_code := upper(app.admin_text(p, p_prefix || 'country_code'));
  postal_code := app.address_postal_normal(p ->> (p_prefix || 'postal_code'), country_code);
  v_problem := app.address_problem(line1, line2, line3, city, state_code, country_code, postal_code);
  if v_problem is not null then
    perform app.admin_fail(v_problem, app.address_problem_message(v_problem));
  end if;
  return next;
end;
$$;

-- The branch save (step 5 phone version of 20261211100000, otherwise unchanged): the address parts in place of one line and a
-- 6-digit pin code. The insert sends no one-line address: the trigger writes it from the parts.
create or replace function app.admin_save_branch(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant     uuid := app.current_tenant_id();
  v_is_owner   boolean := app.is_owner();
  v_old        public.branches%rowtype;
  v_id         uuid;
  v_is_new     boolean := p ->> 'branch_id' is null;
  v_parent     uuid;
  v_addr       record;
  v_map        text := app.admin_text(p, 'map_link');
  v_phone      text := btrim(coalesce(p ->> 'phone', ''));
  v_review     text := app.admin_text(p, 'google_review_link');
  v_in_charge  uuid := nullif(p ->> 'in_charge_staff_id', '')::uuid;
  v_ws         uuid[] := app.admin_uuid_list(p -> 'workspace_ids');
  v_managers   uuid[] := app.admin_uuid_list(p -> 'manager_ids');
  v_compare    uuid[] := app.admin_uuid_list(p -> 'comparison_manager_ids');
  v_can        text[];
  v_point      record;
  v_active     boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_parent_mgr boolean;
begin
  if app.current_staff_id() is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not v_is_new then
    v_id := (p ->> 'branch_id')::uuid;
    select * into v_old from public.branches where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.manages_branch(v_id)) then
      perform app.admin_fail('not_allowed', 'You cannot edit this branch.', '42501');
    end if;
  elsif not v_is_owner then
    perform app.admin_fail('not_allowed', 'Only the Owner adds branches.', '42501');
  end if;

  -- Fields every editor may change.
  -- Standard 12.5 (step 6): the address parts, checked by the one shared rule.
  select * into v_addr from app.admin_address_parts(p);
  -- Stored as +country number (standard 12.4, DL-2641; step 5, migration 20261211100000). A landline
  -- is allowed, so only the shape is checked.
  v_phone := app.normalise_phone(v_phone, app.tenant_phone_country_code(v_tenant));
  if v_phone is null or not app.is_e164(v_phone) then
    perform app.admin_fail('phone_invalid', 'Give a valid branch phone number.');
  end if;
  if (v_map is not null and (v_map !~ '^https://' or char_length(v_map) > 500))
     or (v_review is not null and (v_review !~ '^https://' or char_length(v_review) > 500)) then
    perform app.admin_fail('link_invalid', 'Links must start with https://.');
  end if;
  select * into v_point from app.admin_point_from_link(v_map);

  if not v_is_owner then
    -- Branch manager: only their fields; the in-charge only as the parent branch's manager.
    if not (p ? 'in_charge_staff_id') then
      v_in_charge := v_old.in_charge_staff_id;
    end if;
    v_parent_mgr := v_old.parent_branch_id is not null and app.manages_branch(v_old.parent_branch_id);
    if v_in_charge is distinct from v_old.in_charge_staff_id then
      if not v_parent_mgr then
        perform app.admin_fail('not_allowed', 'Only the Owner or the parent branch''s manager chooses the in-charge.', '42501');
      end if;
      if v_in_charge is not null and not exists (
           select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant
             and s.status <> 'disabled' and app.can_see_staff(s.id)) then
        perform app.admin_fail('in_charge_invalid', 'Choose an in-charge from your staff.');
      end if;
    end if;
    update public.branches
    set address_line1 = v_addr.line1, address_line2 = v_addr.line2, address_line3 = v_addr.line3,
        city = v_addr.city, state_code = v_addr.state_code, country_code = v_addr.country_code,
        map_link = v_map, pin_code = v_addr.postal_code, phone = v_phone, google_review_link = v_review,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        in_charge_staff_id = case when v_parent_mgr then v_in_charge else in_charge_staff_id end
    where id = v_id;
    return jsonb_build_object('branch_id', v_id);
  end if;

  -- Owner: everything.
  if app.admin_text(p, 'name') is null or char_length(app.admin_text(p, 'name')) not between 2 and 80 then
    perform app.admin_fail('name_invalid', 'Give a branch name of 2 to 80 characters.');
  end if;
  if app.admin_text(p, 'trade_name') is null or char_length(app.admin_text(p, 'trade_name')) not between 2 and 120 then
    perform app.admin_fail('trade_name_invalid', 'Give the trade name customers see.');
  end if;
  if app.admin_text(p, 'type_label') is null or char_length(app.admin_text(p, 'type_label')) not between 2 and 40 then
    perform app.admin_fail('type_invalid', 'Give a branch type of 2 to 40 characters.');
  end if;
  if exists (select 1 from public.branches b where b.tenant_id = v_tenant
             and lower(b.name) = lower(app.admin_text(p, 'name')) and b.id is distinct from v_id) then
    perform app.admin_fail('name_taken', 'Another branch has that name.');
  end if;

  v_parent := nullif(p ->> 'parent_branch_id', '')::uuid;
  if v_parent is not null and (v_parent = v_id or not exists (
       select 1 from public.branches b where b.id = v_parent and b.tenant_id = v_tenant
         and b.parent_branch_id is null and b.is_active)) then
    perform app.admin_fail('parent_invalid', 'A parent must be an active branch without a parent.');
  end if;
  if v_parent is not null and not v_is_new
     and exists (select 1 from public.branches c where c.parent_branch_id = v_id) then
    perform app.admin_fail('parent_invalid', 'A branch with child branches cannot get a parent.');
  end if;
  if v_parent is null then
    v_in_charge := null;
  end if;

  if exists (select 1 from unnest(v_ws) w(id) where not exists (
       select 1 from public.workspaces x where x.id = w.id and x.tenant_id = v_tenant)) then
    perform app.admin_fail('value_invalid', 'A workspace is not valid.', '22023');
  end if;
  if cardinality(v_ws) = 0 and v_active
     and exists (select 1 from public.workspaces x where x.tenant_id = v_tenant and x.is_active) then
    perform app.admin_fail('workspaces_required', 'Switch on at least one workspace.');
  end if;
  -- Branch managers: staff whose role is Branch Manager or a copy of it (section 4.5).
  if exists (select 1 from unnest(v_managers) m(id) where not exists (
       select 1 from public.staff_profiles s where s.id = m.id and s.tenant_id = v_tenant and s.status <> 'disabled'
         and app.is_branch_manager_role(s.role_id))) then
    perform app.admin_fail('managers_invalid', 'Branch managers must have the Branch Manager role.');
  end if;
  if exists (select 1 from unnest(v_compare) c(id) where not (c.id = any (v_managers))) then
    perform app.admin_fail('managers_invalid', 'Only this branch''s managers can see comparisons.');
  end if;
  if v_in_charge is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('in_charge_invalid', 'Choose an in-charge of this company.');
  end if;
  v_can := coalesce(array(select jsonb_array_elements_text(p -> 'in_charge_can')), '{}');
  if exists (select 1 from unnest(v_can) c where c not in ('cancel_approver', 'completed_editor', 'cash_receiver', 'day_closer')) then
    perform app.admin_fail('value_invalid', 'A branch in-charge permission is not valid.', '22023');
  end if;
  if v_parent is null then
    v_can := '{}';
  end if;

  if not v_is_new and not v_active and v_old.is_active then
    if exists (select 1 from public.branches c where c.parent_branch_id = v_id and c.is_active) then
      perform app.admin_fail('branch_has_children', 'Switch off its child branches first.');
    end if;
    if not exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.is_active and b.id <> v_id) then
      perform app.admin_fail('last_branch', 'A company needs at least one active branch.');
    end if;
  end if;

  if v_is_new then
    insert into public.branches
      (tenant_id, name, trade_name, type_label, parent_branch_id, address, address_line1, address_line2,
       address_line3, city, state_code, country_code, map_link, latitude, longitude, pin_code, phone, google_review_link, in_charge_staff_id, is_in_charge_cancel_approver,
       is_in_charge_completed_editor, is_in_charge_cash_receiver, is_in_charge_day_closer, is_active)
    values
      (v_tenant, app.admin_text(p, 'name'), app.admin_text(p, 'trade_name'), app.admin_text(p, 'type_label'),
       v_parent, null, v_addr.line1, v_addr.line2, v_addr.line3, v_addr.city, v_addr.state_code,
       v_addr.country_code, v_map, v_point.latitude, v_point.longitude, v_addr.postal_code, v_phone, v_review, v_in_charge,
       'cancel_approver' = any (v_can), 'completed_editor' = any (v_can), 'cash_receiver' = any (v_can),
       'day_closer' = any (v_can), v_active)
    returning id into v_id;
  else
    update public.branches
    set name = app.admin_text(p, 'name'), trade_name = app.admin_text(p, 'trade_name'),
        type_label = app.admin_text(p, 'type_label'), parent_branch_id = v_parent,
        address_line1 = v_addr.line1, address_line2 = v_addr.line2, address_line3 = v_addr.line3,
        city = v_addr.city, state_code = v_addr.state_code, country_code = v_addr.country_code,
        map_link = v_map,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        pin_code = v_addr.postal_code, phone = v_phone, google_review_link = v_review, in_charge_staff_id = v_in_charge,
        is_in_charge_cancel_approver = 'cancel_approver' = any (v_can),
        is_in_charge_completed_editor = 'completed_editor' = any (v_can),
        is_in_charge_cash_receiver = 'cash_receiver' = any (v_can),
        is_in_charge_day_closer = 'day_closer' = any (v_can),
        is_active = v_active
    where id = v_id;
  end if;

  -- Toggle lists: switched on or off, never deleted.
  insert into public.branch_workspaces (tenant_id, branch_id, workspace_id)
  select v_tenant, v_id, w from unnest(v_ws) w
  on conflict (branch_id, workspace_id) do update set is_enabled = true
    where public.branch_workspaces.is_enabled is distinct from true;
  update public.branch_workspaces set is_enabled = false
  where branch_id = v_id and is_enabled and not (workspace_id = any (v_ws));

  insert into public.branch_managers (tenant_id, branch_id, staff_id, may_see_comparisons)
  select v_tenant, v_id, m, m = any (v_compare) from unnest(v_managers) m
  on conflict (branch_id, staff_id) do update
    set is_active = true, may_see_comparisons = excluded.may_see_comparisons
    where public.branch_managers.is_active is distinct from true
       or public.branch_managers.may_see_comparisons is distinct from excluded.may_see_comparisons;
  update public.branch_managers set is_active = false
  where branch_id = v_id and is_active and not (staff_id = any (v_managers));

  return jsonb_build_object('branch_id', v_id);
end;
$$;

-- The Owner's company settings save (step 4 version, otherwise unchanged) also takes the registered
-- address, with keys registered_address_line1..3, registered_city, registered_state_code,
-- registered_country_code, registered_postal_code.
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
  v_addr record;
  v_has_addr boolean := coalesce(app.admin_text(p, 'registered_address_line1'), app.admin_text(p, 'registered_address_line2'),
                                 app.admin_text(p, 'registered_address_line3'), app.admin_text(p, 'registered_city'),
                                 app.admin_text(p, 'registered_postal_code')) is not null;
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
  -- Standard 2.3 / 12.5 (step 6): the registered address, optional until first given, then kept.
  if v_has_addr then
    select * into v_addr from app.admin_address_parts(p, 'registered_');
  elsif exists (select 1 from public.tenant_settings ts where ts.tenant_id = v_tenant and ts.address_line1 is not null) then
    perform app.admin_fail('address_line1_invalid', 'The registered address can be changed but not removed.');
  else
    select null::text as line1, null::text as line2, null::text as line3, null::text as city,
           null::text as state_code, null::text as country_code, null::text as postal_code into v_addr;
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
      number_format = v_number,
      address_line1 = v_addr.line1,
      address_line2 = v_addr.line2,
      address_line3 = v_addr.line3,
      address_city = v_addr.city,
      address_state_code = v_addr.state_code,
      address_country_code = v_addr.country_code,
      address_postal_code = v_addr.postal_code
  where tenant_id = v_tenant;
  return jsonb_build_object('ok', true);
end;
$$;

-- The customer import (P1 version, otherwise unchanged): the postal code is checked against the
-- company's country instead of the 6-digit Indian PIN rule (review B2, DL-2716). The address itself
-- stays one line (line 1) with the company's country: the file has no city or state columns.
create or replace function public.import_customers(p_rows jsonb, p_dry_run boolean default true) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_cc       text;
  v_row      jsonb;
  v_index    integer;
  v_line     integer;
  v_mobile   text;
  v_name     text;
  v_address  text;
  v_pin      text;
  v_country  text;
  v_pattern  text;
  v_postal   text;
  v_flags    text[];
  v_flag     text;
  v_flag_ids uuid[];
  v_flag_id  uuid;
  v_seen     text[] := '{}';
  v_existing public.customers;
  v_id       uuid;
  v_new      integer := 0;
  v_updated  integer := 0;
  v_errors   jsonb := '[]';
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  if not app.has_permission('customers.import') then
    raise exception 'You do not have permission to import customers.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'Rows must be a list.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'A file can have at most 5,000 rows.' using errcode = '22023';
  end if;
  v_cc := app.tenant_phone_country_code(v_tenant);
  -- The company's country decides the postal code's form (standard 12.5, review B2, DL-2716).
  select ts.country_code, c.postal_pattern, coalesce(c.postal_label, 'postal_code')
  into v_country, v_pattern, v_postal
  from public.tenant_settings ts left join public.region_countries c on c.code = ts.country_code
  where ts.tenant_id = v_tenant;
  v_postal := case v_postal when 'pin_code' then 'PIN code' when 'zip_code' then 'ZIP code'
                            when 'postcode' then 'postcode' when 'eircode' then 'Eircode' else 'postal code' end;

  begin
    for v_row, v_index in select r, i from jsonb_array_elements(p_rows) with ordinality as t(r, i) loop
      v_line := coalesce((v_row ->> 'line')::integer, v_index::integer + 1);
      begin
        v_mobile := app.normalise_phone(v_row ->> 'mobile', v_cc);
        v_name := nullif(btrim(v_row ->> 'name'), '');
        v_address := nullif(btrim(v_row ->> 'address'), '');
        v_pin := app.address_postal_normal(v_row ->> 'pin_code', v_country);
        if v_mobile is null or not app.phone_is_valid(v_mobile, v_cc) then
          raise exception 'Mobile is missing or not valid. %', app.phone_rule_text(v_cc) using errcode = 'HD001';
        end if;
        if v_mobile = any (v_seen) then
          raise exception 'This mobile appears earlier in the file.' using errcode = 'HD001';
        end if;
        if v_name is null then
          raise exception 'Name is missing.' using errcode = 'HD001';
        end if;
        if v_pattern is null and v_pin is not null then
          raise exception 'The company''s country does not use postal codes: leave pin_code empty.' using errcode = 'HD001';
        end if;
        if v_address is not null and v_pattern is not null and (v_pin is null or v_pin !~ v_pattern) then
          raise exception 'An address needs a valid %.', v_postal using errcode = 'HD001';
        end if;
        if v_address is null and v_pin is not null then
          raise exception 'A % needs an address.', v_postal using errcode = 'HD001';
        end if;
        v_flag_ids := '{}';
        v_flags := array_remove(array(select nullif(btrim(x), '')
                                      from unnest(string_to_array(coalesce(v_row ->> 'flags', ''), ';')) x), null);
        foreach v_flag in array v_flags loop
          select ft.id into v_flag_id from public.flag_types ft
          where ft.tenant_id = v_tenant and ft.is_active and lower(ft.name) = lower(v_flag);
          if v_flag_id is null then
            raise exception 'Unknown flag "%". Add it in flag settings first.', v_flag using errcode = 'HD001';
          end if;
          v_flag_ids := v_flag_ids || v_flag_id;
        end loop;
        v_seen := v_seen || v_mobile;

        select * into v_existing from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
        if v_existing.id is not null then
          v_id := app.resolve_merged_customer(v_tenant, v_existing.id);
          -- Fill only what is empty. Never overwrite.
          update public.customers c
          set alternate_phone = coalesce(c.alternate_phone, nullif(btrim(v_row ->> 'alternate_phone'), ''))
          where c.tenant_id = v_tenant and c.id = v_id and c.alternate_phone is null
            and nullif(btrim(v_row ->> 'alternate_phone'), '') is not null;
          if v_address is not null and not exists (
               select 1 from public.customer_addresses a
               where a.tenant_id = v_tenant and a.customer_id = v_id and a.deleted_at is null and a.erased_at is null) then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null and not exists (
               select 1 from public.customer_notes n
               where n.tenant_id = v_tenant and n.customer_id = v_id and n.deleted_at is null and n.erased_at is null) then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_updated := v_updated + 1;
        else
          insert into public.customers (tenant_id, mobile, name, alternate_phone, source)
          values (v_tenant, v_mobile, v_name, nullif(btrim(v_row ->> 'alternate_phone'), ''), 'import')
          returning id into v_id;
          if v_address is not null then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_new := v_new + 1;
        end if;
        foreach v_flag_id in array v_flag_ids loop
          insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
          select v_tenant, v_id, v_flag_id
          where not exists (select 1 from public.customer_flags f
                            where f.tenant_id = v_tenant and f.customer_id = v_id
                              and f.flag_type_id = v_flag_id and f.removed_at is null);
        end loop;
      exception when others then
        v_errors := v_errors || jsonb_build_array(jsonb_build_object(
          'line', v_line,
          'message', case when sqlstate = 'HD001' then sqlerrm else 'Could not save this row: ' || sqlerrm end));
      end;
    end loop;
    if p_dry_run then
      -- Undo everything this preview did; the counts above are kept.
      raise exception 'preview' using errcode = 'HD000';
    end if;
  exception when sqlstate 'HD000' then
    null;
  end;

  if not p_dry_run then
    perform app.log_customer_import(v_new, v_updated, jsonb_array_length(v_errors));
  end if;
  return jsonb_build_object('new', v_new, 'updated', v_updated, 'errors', v_errors, 'dry_run', p_dry_run);
end;
$$;

-- ===========================================================================
-- 7. Who may run what
-- ===========================================================================

-- The shared rules run inside triggers and saves of signed-in people.
revoke execute on function app.address_postal_normal(text, text) from public, anon;
revoke execute on function app.address_problem(text, text, text, text, text, text, text) from public, anon;
revoke execute on function app.address_problem_message(text) from public, anon;
revoke execute on function app.address_state_label(text, text) from public, anon;
revoke execute on function app.address_compose(text, text, text, text, text) from public, anon;
revoke execute on function app.customer_address_insert(uuid, uuid, jsonb, boolean, uuid, numeric, numeric) from public, anon;
grant execute on function app.address_postal_normal(text, text) to authenticated, service_role;
grant execute on function app.address_problem(text, text, text, text, text, text, text) to authenticated, service_role;
grant execute on function app.address_problem_message(text) to authenticated, service_role;
grant execute on function app.address_state_label(text, text) to authenticated, service_role;
grant execute on function app.address_compose(text, text, text, text, text) to authenticated, service_role;
grant execute on function app.customer_address_insert(uuid, uuid, jsonb, boolean, uuid, numeric, numeric) to authenticated, service_role;

revoke execute on function app.admin_address_parts(jsonb, text) from public, anon, authenticated;
grant execute on function app.admin_address_parts(jsonb, text) to service_role;
revoke execute on function app.admin_save_branch(jsonb) from public, anon, authenticated;
grant execute on function app.admin_save_branch(jsonb) to service_role;
revoke execute on function app.admin_save_company_settings(jsonb) from public, anon, authenticated;
grant execute on function app.admin_save_company_settings(jsonb) to service_role;

revoke execute on function app.tg_branches_address() from public, anon, authenticated;
revoke execute on function app.tg_customer_addresses_parts() from public, anon, authenticated;
revoke execute on function app.tg_tenant_settings_address() from public, anon, authenticated;
