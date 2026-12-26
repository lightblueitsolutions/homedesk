-- Audit FEAT-01 (DL-5380, card TC-P17M1-07): messages, alerts, slot times and customer pages use
-- the formats the company chose, a branch's own first. The first cases match
-- src/core/regional/bound.test.tsx, so the database and the screens write the same text.
begin;
\ir _fixtures.psql

select plan(37);

-- ---------------------------------------------------------------- one text for every format
create function pg_temp.d(p_format text) returns text language sql as
  $$ select app.fmt_date('2026-02-03', jsonb_build_object('date_format', p_format)) $$;
create function pg_temp.n(p_format text, p numeric, p_decimals int default 2) returns text language sql as
  $$ select app.fmt_number(p, jsonb_build_object('number_format', p_format), p_decimals) $$;

select is(pg_temp.d('DD/MM/YYYY'), '03/02/2026', 'day/month/year');
select is(pg_temp.d('MM/DD/YYYY'), '02/03/2026', 'month/day/year');
select is(pg_temp.d('YYYY-MM-DD'), '2026-02-03', 'year-month-day');
select is(pg_temp.d('DD-MM-YYYY'), '03-02-2026', 'day-month-year');
select is(pg_temp.d('DD.MM.YYYY'), '03.02.2026', 'day.month.year');
select is(pg_temp.d('D MMM YYYY'), '3 Feb 2026', 'a named month');

select is(app.fmt_time('00:05', '{"time_format":"12h"}'), '12:05 AM', 'just after midnight, 12-hour');
select is(app.fmt_time('16:05', '{"time_format":"12h"}'), '4:05 PM', 'afternoon, 12-hour');
select is(app.fmt_time('09:05', '{"time_format":"24h"}'), '09:05', '24-hour');

select is(pg_temp.n('indian', 12345678.5), '1,23,45,678.50', 'Indian grouping');
select is(pg_temp.n('comma_dot', 12345678.5), '12,345,678.50', 'comma and dot');
select is(pg_temp.n('dot_comma', 12345678.5), '12.345.678,50', 'dot and comma');
select is(pg_temp.n('space_comma', 1234.5), '1 234,50', 'space and comma');
select is(pg_temp.n('apostrophe_dot', 1234.5), '1''234.50', 'apostrophe and dot');
select is(pg_temp.n('indian', 999, 0), '999', 'three digits stay together');
select is(pg_temp.n('indian', 100000, 0), '1,00,000', 'a whole number has no decimals');
select is(pg_temp.n('indian', -0.001), '0.00', 'no minus sign on zero');
select is(app.fmt_money(-1500, '{"number_format":"indian","currency_code":"INR"}'), '-₹1,500.00', 'minus before the sign');
select is(app.fmt_money(1500, '{"number_format":"comma_dot","currency_code":"AED"}'), 'AED 1,500.00',
          'a currency without a known sign shows its code');

-- ---------------------------------------------------------------- whose settings
update public.tenant_settings set date_format = 'DD.MM.YYYY', time_format = '24h', number_format = 'dot_comma'
where tenant_id = :tenant_a;
select is(app.regional_for(:tenant_a) ->> 'date_format', 'DD.MM.YYYY', 'the company''s own');
select is(app.regional_for(:tenant_a, :a_branch_parent), app.regional_for(:tenant_a), 'a branch without its own uses the company''s');
update public.branches set uses_own_format = true, override_date_format = 'YYYY-MM-DD'
where id = :a_branch_parent;
select is(app.regional_for(:tenant_a, :a_branch_parent) ->> 'date_format', 'YYYY-MM-DD', 'a branch''s own comes first');
select is(app.regional_for(:tenant_a, :a_branch_parent) ->> 'time_format', '24h', 'what it leaves open stays the company''s');
select is(app.regional_for(:tenant_b, :a_branch_parent), app.regional_for(:tenant_b),
          'another company''s branch changes nothing');

-- ---------------------------------------------------------------- the texts
create temp table jb as select j from public.jobs j where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent limit 1;
select is((select app.msg_values(j) ->> 'date' from jb), (select to_char((j).requested_on, 'YYYY-MM-DD') from jb),
          'a message writes the date the branch''s way');
select is(app.booking_slot_label(:tenant_a, ('2026-12-01 14:00'::timestamp at time zone 'Asia/Kolkata'),
                                 ('2026-12-01 15:30'::timestamp at time zone 'Asia/Kolkata')),
          '14:00 to 15:30', 'slot times follow the clock');
update public.tenant_settings set time_format = '12h' where tenant_id = :tenant_a;
select is(app.booking_slot_label(:tenant_a, ('2026-12-01 14:00'::timestamp at time zone 'Asia/Kolkata'),
                                 ('2026-12-01 15:30'::timestamp at time zone 'Asia/Kolkata')),
          '2:00 PM to 3:30 PM', 'and change with it');

-- ---------------------------------------------------------------- pages nobody signs in to
insert into public.wallet_share_links (tenant_id, customer_id, token_hash, expires_at, request_key, created_by)
select :tenant_a, c.id, app.auth_hash_token(repeat('w', 43)), now() + interval '1 day', gen_random_uuid(), :a_owner
from public.customers c where c.tenant_id = :tenant_a and c.status = 'active' limit 1;
insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, (j).id, :a_branch_parent, extensions.digest(repeat('r', 43), 'sha256'), now() + interval '1 day' from jb;
insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, (j).id, :a_branch_parent, extensions.digest(repeat('t', 43), 'sha256'), now() + interval '1 hour' from jb;
insert into public.booking_links (tenant_id, branch_id, link_code_hash)
values (:tenant_a, :a_branch_parent, extensions.digest(repeat('b', 43), 'sha256'))
on conflict (tenant_id, branch_id) do update set link_code_hash = excluded.link_code_hash;
insert into app_auth.one_time_links (tenant_id, staff_id, purpose, token_hash, issued_by_kind, expires_at)
values (:tenant_b, :b_owner, 'password_reset', app.auth_hash_token(repeat('s', 43)), 'staff', now() + interval '1 hour');

select is(public.link_regional('wallet', repeat('w', 43)), app.regional_for(:tenant_a), 'a wallet page gets its company''s formats');
select is(public.link_regional('rating', repeat('r', 43)) ->> 'date_format', 'YYYY-MM-DD', 'a rating page gets its branch''s');
select is(public.link_regional('tracking', repeat('t', 43)) ->> 'date_format', 'YYYY-MM-DD', 'so does a tracking page');
select is(public.link_regional('booking', repeat('b', 43)), app.regional_for(:tenant_a), 'a booking page gets the company''s, as its slot times do');
select is(public.link_regional('sign_in', repeat('s', 43)), app.regional_for(:tenant_b), 'a sign-in link gets its own company''s');
select is(public.link_regional('rating', repeat('w', 43)), null, 'a code of another kind gives nothing');
select is(public.link_regional('wallet', repeat('x', 43)), null, 'an unknown code gives nothing');
select is(public.link_regional('wallet', 'x'' or 1=1'), null, 'nor does a malformed one');

select ok(not has_function_privilege('anon', 'public.link_regional(text, text)', 'execute')
          and not has_function_privilege('authenticated', 'public.link_regional(text, text)', 'execute'),
          'only the app''s server may ask');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname in ('regional_for', 'fmt_date', 'fmt_time', 'fmt_number', 'fmt_money')
             and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), 0,
          'and no signed-in person can call the helpers');

select * from finish();
rollback;
