-- Standard 6.1 §2.6: the "Subscription suspended" page (card TC-P9M613-05, DL-3360..3363).
begin;
\ir _fixtures.psql

select plan(23);

-- What the page would show to this person, signed in with a fresh session.
create function pg_temp.page(p_user uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v := public.my_suspended_company();
  reset role;
  return v;
end;
$$;

-- The same, after changing the new session first (as the test runner).
create function pg_temp.page_with(p_user uuid, p_change text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  execute format('update app_auth.sessions set %s where session_id = %L', p_change,
                 (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid);
  set local role authenticated;
  v := public.my_suspended_company();
  reset role;
  return v;
end;
$$;

create function pg_temp.live_id(p_user uuid) returns uuid
language plpgsql as $$
declare v uuid;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v := app.session_user_id();
  reset role;
  return v;
end;
$$;

select app.p4_tenant_defaults(:tenant_a);
select app.p4_tenant_defaults(:tenant_b);
update public.tenant_subscriptions set paid_until = current_date - 40 where tenant_id = :tenant_a;

-- 1. A company in good standing: the page has nothing to show.
select is(pg_temp.page(:a_owner), null, 'an active company: no suspended page');
update public.tenant_subscriptions set status = 'read_only' where tenant_id = :tenant_a;
select is(pg_temp.page(:a_owner), null, 'a read-only company: no suspended page (it keeps its banner)');

-- 2. Suspended: everyone may see the page; only the Super Admin sees the subscription.
update public.tenant_subscriptions set status = 'suspended', suspended_at = now() - interval '5 days'
where tenant_id = :tenant_a;
select is(pg_temp.page(:a_owner) ->> 'company',
          (select display_name from public.tenants where id = :tenant_a), 'the Super Admin sees the company name');
select is((pg_temp.page(:a_owner) ->> 'is_super_admin')::boolean, true, 'the Super Admin is told so');
select isnt(pg_temp.page(:a_owner) ->> 'plan_name', null, 'the Super Admin sees the plan');
select is((pg_temp.page(:a_owner) ->> 'paid_until')::date, current_date - 40, 'the Super Admin sees paid until');
select is((pg_temp.page(:a_owner) ->> 'kept_until')::timestamptz,
          (select suspended_at + interval '90 days' from public.tenant_subscriptions where tenant_id = :tenant_a),
          'data is kept 90 days after suspension');
select is(pg_temp.page(:a_reception) ->> 'is_super_admin', 'false', 'other staff are not the Super Admin');
select ok(pg_temp.page(:a_reception) ->> 'plan_name' is null and pg_temp.page(:a_reception) ->> 'paid_until' is null,
          'other staff do not see the subscription');

-- 3. Nothing else opens: the session still reads no company rows.
select is(pg_temp.live_id(:a_reception), null, 'a suspended company''s session is still not live for row rules');

-- 4. Only a session in good standing gets the page.
select is(pg_temp.page_with(:a_owner, 'revoked_at = now(), revoked_reason = ''signed_out'''), null,
          'an ended session: no page');
select is(pg_temp.page_with(:a_owner, 'last_seen_at = now() - interval ''2 days'''), null, 'an idle session: no page');
select is(pg_temp.page_with(:a_owner, 'is_ai_connector = true'), null, 'an AI assistant''s connection: no page');
select is(pg_temp.page_with(:a_owner, 'ends_at = now() - interval ''1 minute'''), null,
  'a session past the company''s daily sign-out time: no page');
select is(pg_temp.page(:b_owner), null, 'another company''s Super Admin (company active): no page');

-- 4b. Two-step sign-in and a new password asked for (DL-3364).
create function pg_temp.state_with(p_user uuid, p_change text) returns text
language plpgsql as $$
declare v jsonb; v_live uuid; v_page jsonb;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  execute format('update app_auth.sessions set %s where session_id = %L', p_change,
                 (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid);
  set local role authenticated;
  v := public.my_session();
  v_live := app.session_user_id();
  v_page := public.my_suspended_company();
  reset role;
  return concat_ws(' ', v ->> 'status', coalesce(v ->> 'ended_reason', '-'),
                   case when v_live is null then 'closed' else 'OPEN' end,
                   case when v_page is null then 'no page' else 'page' end);
end;
$$;
select is(pg_temp.state_with(:a_owner, 'needs_code = true, code_verified_at = null'), 'needs_code - closed no page',
          'waiting for the second step: only that step, no page and no records yet');
select is(pg_temp.state_with(:a_owner, 'needs_code = true, code_verified_at = now()'), 'ended company_paused closed page',
          'the second step done: the page, and still no records');
select is(pg_temp.state_with(:a_owner, 'needs_password_change = true'), 'ended company_paused closed page',
          'a new password asked for: the page, and still no records');
select is(pg_temp.state_with(:a_owner, 'needs_code = true, code_verified_at = null, revoked_at = now(), revoked_reason = ''signed_out'''),
          'ended signed_out closed no page', 'an ended sign-in cannot go on to its second step');
update public.tenant_subscriptions set status = 'active' where tenant_id = :tenant_a;
select is(pg_temp.state_with(:a_owner, 'needs_password_change = true'), 'needs_password - closed no page',
          'active again: the new password is asked for as before');

-- 5. Scheduled for removal keeps its own download-only rule.
update public.tenant_subscriptions set status = 'scheduled_for_removal' where tenant_id = :tenant_a;
select is(pg_temp.page(:a_owner), null, 'a company scheduled for removal: no suspended page');

select is(pg_temp.state_with(:a_reception, 'needs_code = true, code_verified_at = null'), 'ended company_paused closed no page',
          'nor a second step for the people who may not download');

-- 6. Signed-out visitors cannot call it.
select ok(not has_function_privilege('anon', 'public.my_suspended_company()', 'execute'),
          'signed-out visitors cannot ask');

select * from finish();
rollback;
