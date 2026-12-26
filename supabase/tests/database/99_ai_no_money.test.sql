-- An AI app never enters or changes money, and never merges or removes a customer, whatever the
-- person's role allows (DL-5257, card TC-P22M4-19).
begin;
\ir _fixtures.psql

select no_plan();

\set claude '''c1a00000-0000-4000-8000-000000000001'''

-- An AI app registered with Supabase's OAuth server.
insert into auth.oauth_clients (id, registration_type, redirect_uris, grant_types, client_name, client_type,
                                token_endpoint_auth_method, deleted_at) values
  (:claude, 'dynamic', 'https://claude.test.invalid/cb', 'authorization_code,refresh_token', 'Claude', 'public', 'none', null);


-- 'ok', or the rule key the database refused with (HINT), else the error code.
create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

-- Runs one statement as a person in their browser (a live HomeDesk session); returns its answer.
create function pg_temp.browser(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- Same, returning 'ok' or the refusal.
create function pg_temp.browser_try(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := pg_temp.try(p_sql);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- Connects an AI app for a person as the connect page and Supabase do: the page records the
-- connection, then Supabase approves (consent) and issues the app its own session.
create temp table ai_session (who text primary key, user_id uuid, client_id uuid, session_id uuid);
create function pg_temp.connect(p_who text, p_user uuid, p_client uuid) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  v := pg_temp.browser(p_user, format('select public.ai_connection_open(%L::uuid, true)', p_client));
  if (v ->> 'ok')::boolean then
    insert into auth.oauth_consents (id, user_id, client_id, scopes) values (gen_random_uuid(), p_user, p_client, 'email')
      on conflict (user_id, client_id) do update set revoked_at = null, granted_at = now();
    insert into auth.sessions (id, user_id, oauth_client_id, created_at) values (v_session, p_user, p_client, now());
    insert into ai_session values (p_who, p_user, p_client, v_session)
      on conflict (who) do update set session_id = excluded.session_id, client_id = excluded.client_id;
  end if;
  return v;
end;
$$;

-- Runs one statement through an AI app's token (sub, session_id, client_id), as authenticated.
create function pg_temp.ai(p_who text, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb; s record;
begin
  select * into s from ai_session where who = p_who;
  perform set_config('request.jwt.claims',
    json_build_object('sub', s.user_id, 'role', 'authenticated', 'session_id', s.session_id, 'client_id', s.client_id)::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create function pg_temp.ai_try(p_who text, p_sql text) returns text
language plpgsql as $$
declare v text; s record;
begin
  select * into s from ai_session where who = p_who;
  perform set_config('request.jwt.claims',
    json_build_object('sub', s.user_id, 'role', 'authenticated', 'session_id', s.session_id, 'client_id', s.client_id)::text, true);
  perform set_config('role', 'authenticated', true);
  v := pg_temp.try(p_sql);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;


-- The Super Admin's own AI app: the person with every right.
select is(pg_temp.browser(:a_owner, 'select public.set_ai_assistant_access(true)') ->> 'ok', 'true', 'the company allows AI apps');
select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'ok', 'true', 'the Super Admin connects one');

-- What an insert of an empty row is refused with: by the lock, or later by the table's own rules.
create function pg_temp.empty_row(p_ai boolean, p_user uuid, p_table text) returns text
language plpgsql as $$
declare v text; s record;
begin
  if p_ai then
    select * into s from ai_session where who = 'owner';
    perform set_config('request.jwt.claims',
      json_build_object('sub', s.user_id, 'role', 'authenticated', 'session_id', s.session_id, 'client_id', s.client_id)::text, true);
  else
    perform pg_temp.login_as(p_user);
  end if;
  v := pg_temp.try(format('insert into public.%I default values', p_table));
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create temp table money_tables as
select c.relname::text as name
from pg_trigger t join pg_class c on c.oid = t.tgrelid
where t.tgname = 'a0_no_ai_money' and t.tgenabled = 'O';

select is((select string_agg(name, ' ' order by name) from money_tables),
  'bill_photo_checks cash_handover_attempts cash_handovers cash_limit_overrides compensations customer_memberships '
  || 'day_closes delivery_fees driver_payouts free_delivery_entitlements incentive_disputes incentive_job_shares '
  || 'incentive_lines invoice_rows job_payment_choices membership_entries payment_modes payments point_entries '
  || 'promoter_pay_lines reconciliation_rows reconciliation_uploads recurring_incentive_overrides referrals '
  || 'short_payments urgent_surcharges voucher_codes voucher_uses vouchers wallet_entries wallets',
  'the lock is on every table that records money or what stands for it');
select is(pg_temp.empty_row(true, :a_owner, m.name), 'ai_no_money', format('%s: an AI app is refused, even the Super Admin''s', m.name))
from money_tables m order by m.name;
select isnt(pg_temp.empty_row(false, :a_owner, m.name), 'ai_no_money', format('%s: the same person on the screen is not', m.name))
from money_tables m order by m.name;

-- A table that gets such a column later is caught here: give it the lock, or name it below with the
-- reason. A table that holds money under another name has to be added by hand.
--  * rules and price lists: nobody signed in writes them directly, only the server's own functions do;
--  * tenant_settings, workspaces: company settings, which a role may give (DL-3904);
--    workspace_team_rule_changes keeps the old ones, written by a trigger only;
--  * plans, subscription and SMS prices: the product's own; recurring_plans holds what is expected.
select is((
  select string_agg(distinct c.table_name::text, ', ' order by c.table_name::text)
  from information_schema.columns c
  join information_schema.tables t using (table_schema, table_name)
  where c.table_schema = 'public' and t.table_type = 'BASE TABLE'
    and c.column_name ~ '(^|_)(amount|points|payout|fee|price|balance|credits?|percent)(_|$)'
    and c.table_name not in (select name from money_tables)
    and c.table_name not in (
      'compensation_settings', 'incentive_rules', 'incentive_rule_tiers', 'loyalty_settings', 'membership_packages',
      'payment_profile_rules', 'tenant_settings', 'vip_settings', 'recurring_plans',
      'scorecard_settings', 'workspaces', 'sms_credit_entries', 'sms_log', 'sms_price', 'sms_price_defaults',
      'sms_settings', 'subscription_payments', 'plans', 'workspace_team_rule_changes')), null,
  'no other table holds amounts');

-- An update and a removal are refused as well.
select is((select count(*)::int from pg_trigger t where t.tgname = 'a0_no_ai_money' and (t.tgtype & 28) <> 28), 0,
  'the lock covers a new row, a change and a removal');

-- The one money table a signed-in person can write to directly: the ways to pay.
select is(pg_temp.ai_try('owner', format('insert into public.payment_modes (tenant_id, name) values (%L, %L)', :tenant_a, 'AI lock mode')),
  'ai_no_money', 'an AI app adds no way to pay');
select is(pg_temp.browser_try(:a_owner, format('insert into public.payment_modes (tenant_id, name) values (%L, %L)', :tenant_a, 'AI lock mode')),
  'ok', 'the same person adds one on the screen');

-- Customers: no merge and no removal by an AI app; an ordinary change still goes through.
insert into public.customers (id, tenant_id, name, mobile) values
  ('d1e50000-0000-4000-8000-000000000001', :tenant_a, 'AI lock keep', '+919000005101'),
  ('d1e50000-0000-4000-8000-000000000002', :tenant_a, 'AI lock merge', '+919000005102');
select is(pg_temp.ai_try('owner', $$select public.merge_customers('d1e50000-0000-4000-8000-000000000001', 'd1e50000-0000-4000-8000-000000000002', 'Same person')$$),
  'ai_no_removal', 'an AI app cannot merge two customers');
select is(pg_temp.ai_try('owner', $$select public.anonymise_customer('d1e50000-0000-4000-8000-000000000002', 'Asked to be removed', 'REMOVE')$$),
  'ai_no_removal', 'nor remove a customer''s details');
select is(pg_temp.ai_try('owner', $$update public.customers set name = 'AI lock kept' where id = 'd1e50000-0000-4000-8000-000000000001'$$), 'ok',
  'an ordinary change of a customer still goes through');
select is((select name from public.customers where id = 'd1e50000-0000-4000-8000-000000000001'), 'AI lock kept', '... and is saved');
select is(pg_temp.browser_try(:a_owner, $$select public.merge_customers('d1e50000-0000-4000-8000-000000000001', 'd1e50000-0000-4000-8000-000000000002', 'Same person')$$),
  'ok', 'the same person merges them on the screen');

select * from finish();
rollback;
