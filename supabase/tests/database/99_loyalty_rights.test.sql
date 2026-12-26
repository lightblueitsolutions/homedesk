-- Points, prepaid balance, free delivery and the offers settings open only with the right to them
-- (DL-6220): a role without any right, each right alone, and every role that a company starts with.
begin;
\ir _fixtures.psql

select plan(37);

create function pg_temp.may(p_user uuid) returns text language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return format('points %s, prepaid %s', coalesce(app.can_read_loyalty()::text, 'unknown'), coalesce(app.can_read_wallets()::text, 'unknown'));
end;
$$;
-- The link, made as the server makes it for this person: 'made', or the rule that refused it.
create function pg_temp.share(p_user uuid) returns text language plpgsql as $$
declare
  v_session uuid;
  v_hint text;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.memberships_action(v_session, '198.51.100.94'::inet, 'share_wallet', jsonb_build_object(
      'customer_id', (select customer from pg_temp.whose), 'request_key', gen_random_uuid()));
    v_hint := 'made';
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v_hint;
end;
$$;
create temp table whose as select id as customer from public.customers where tenant_id = :tenant_a and anonymised_at is null order by created_at, id limit 1;
grant select on whose to service_role;

-- One person with a role of their own, whose rights are given one at a time.
\set r_own '''d1e00000-0000-4000-8000-0000000007c1'''
insert into public.roles (id, tenant_id, name) values (:r_own, :tenant_a, 'One right at a time');
set local session_replication_role = replica;
update public.staff_profiles set role_id = :r_own where id = :a_verifier;
set local session_replication_role = origin;
create function pg_temp.only(p_key text, p_scope text default 'full') returns void language sql as $$
  delete from public.role_permissions where role_id = 'd1e00000-0000-4000-8000-0000000007c1';
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select 'd1000000-0000-4000-8000-000000000000', 'd1e00000-0000-4000-8000-0000000007c1', p_key, p_scope where p_key is not null;
$$;

create temp table links as select count(*) as n from public.wallet_share_links;
select pg_temp.only(null);
select is(pg_temp.may(:a_verifier), 'points false, prepaid false', 'without any right the answer is no');
select is(pg_temp.share(:a_verifier), 'not_allowed', 'and no link is made');
select is((select count(*) from public.wallet_share_links), (select n from links), 'nothing is written');

select pg_temp.only('customers.view');
select is(pg_temp.may(:a_verifier), 'points true, prepaid true', 'the right to see customers opens both');
select is(pg_temp.share(:a_verifier), 'made', 'and makes the link');
select pg_temp.only('customers.view', 'own');
select is(pg_temp.may(:a_verifier), 'points false, prepaid false', 'seeing only the customers of the own orders does not');
select is(pg_temp.share(:a_verifier), 'not_allowed', 'nor does it make the link');
select pg_temp.only('loyalty.redeem_points');
select is(pg_temp.may(:a_verifier), 'points true, prepaid false', 'the right to use points opens the points');
select pg_temp.only('loyalty.sell_membership');
select is(pg_temp.may(:a_verifier), 'points true, prepaid false', 'so does the right to sell a membership');
select pg_temp.only('money.view_all_cash');
select is(pg_temp.may(:a_verifier), 'points false, prepaid true', 'the right to see all cash opens the prepaid balance only');
select is(pg_temp.share(:a_verifier), 'not_allowed', 'and makes no link');
select pg_temp.only('jobs.view_queue');
select is(pg_temp.may(:a_verifier), 'points false, prepaid false', 'a right for something else opens neither');

-- The prepaid balance on the customer's page, and the link, follow the same rule as the points.
create function pg_temp.balance_shown(p_user uuid) returns text language plpgsql as $$
declare
  v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.customer_memberships_read((select customer from pg_temp.whose));
  perform set_config('role', 'none', true);
  return case when v ? 'prepaid_balance' then 'shown' else 'not shown' end;
end;
$$;
grant select on whose to authenticated;
create temp table opens (key text primary key, shown text, link text);
do $$
declare
  k text;
begin
  for k in select unnest(array['customers.view', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_settings', 'loyalty.manage_vouchers',
    'settings.loyalty.view', 'settings.vouchers.view', 'settings.memberships.view', 'settings.referrals.view', 'settings.delivery_offers.view',
    'money.view_all_cash', 'money.set_pay_later_limits', 'customers.edit', 'jobs.view_queue']) loop
    perform pg_temp.only(k);
    insert into pg_temp.opens select k, pg_temp.balance_shown('d1c00000-0000-4000-8000-000000000005'), pg_temp.share('d1c00000-0000-4000-8000-000000000005');
  end loop;
end;
$$;
select is((select string_agg(key, ', ' order by key) from opens where shown = 'shown'),
          'customers.view, loyalty.manage_settings, loyalty.manage_vouchers, loyalty.redeem_points, loyalty.sell_membership, settings.delivery_offers.view, '
          || 'settings.loyalty.view, settings.memberships.view, settings.referrals.view, settings.vouchers.view',
          'these rights, and no other of the fourteen, show the balance on the customer''s page');
select is((select string_agg(key, ', ' order by key) from opens where link = 'made'), (select string_agg(key, ', ' order by key) from opens where shown = 'shown'),
          'and the same rights make the link');
select pg_temp.only(null);
select is(pg_temp.balance_shown(:a_verifier), 'not shown', 'without any right the page shows no balance');

-- The roles that a company starts with keep what their screens show.
select is(pg_temp.may(:a_owner), 'points true, prepaid true', 'Super Admin: both');
select is(pg_temp.may(:a_manager), 'points true, prepaid true', 'Branch Manager: both');
select is(pg_temp.may(:a_reception), 'points true, prepaid true', 'Reception: both');
select is(pg_temp.share(:a_reception), 'made', 'Reception makes the link');
select is(pg_temp.may(:a_field1), 'points false, prepaid false', 'field staff: neither');
select is(pg_temp.share(:a_field1), 'not_allowed', 'and no link');

-- ======================================================================== free delivery, an order's parts, offers settings
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare
  v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
-- The five lists, for every customer and order of the company.
create temp table asks as
select 'free delivery' as list, 'offers_customer' as f, format('(%L)', c.id) as args, null::uuid as job from public.customers c where c.tenant_id = :tenant_a
union all select x.list, x.f, format('(%L)', j.id), j.id from public.jobs j
  cross join (values ('points', 'points_for_job'), ('vouchers', 'vouchers_for_job'), ('memberships', 'memberships_for_job')) x(list, f) where j.tenant_id = :tenant_a
union all select 'offers settings', 'offers_settings', '()', null;
create function pg_temp.opened(p_user uuid, p_job uuid default null) returns text language sql as $$
  select coalesce(string_agg(distinct list, ', ' order by list) filter (where pg_temp.read_as(p_user, 'select public.' || f || args) is not null), 'nothing')
  from asks where p_job is null or job = p_job
$$;
select ok((select count(*) from asks where job is not null) >= 6, 'there are orders to ask for');

select pg_temp.only(null);
select is(pg_temp.opened(:a_verifier), 'nothing', 'without any right none of the lists opens');
select pg_temp.only('customers.view');
select is(pg_temp.opened(:a_verifier), 'free delivery', 'the right to see customers opens their free delivery');
select pg_temp.only('customers.manage_free_delivery');
select is(pg_temp.opened(:a_verifier), 'free delivery', 'so does the right to give it');
select pg_temp.only('customers.view', 'own');
select is(pg_temp.opened(:a_verifier), 'nothing', 'seeing only the customers of the own orders does not');
select pg_temp.only('jobs.view_queue');
select is(pg_temp.opened(:a_verifier), 'memberships, points, vouchers', 'the right to see orders opens the three parts of an order');
select pg_temp.only('settings.delivery_offers.view');
select is(pg_temp.opened(:a_verifier), 'offers settings', 'the right to view the offers settings opens them');
select is(pg_temp.read_as(:a_verifier, 'select public.offers_settings()') -> 'can_edit', 'false'::jsonb, 'read-only');
select pg_temp.only('settings.delivery_offers.manage');
select is(pg_temp.read_as(:a_verifier, 'select public.offers_settings()') -> 'can_edit', 'true'::jsonb, 'the right to change them opens them to edit');

-- Who does an order sees its parts without the right to see every order.
select pg_temp.only(null);
select job as own_job from asks where list = 'memberships' and pg_temp.read_as(:a_owner, 'select public.' || f || args) is not null order by job limit 1 \gset
set local session_replication_role = replica;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, :'own_job', :a_verifier, 'accompanying', :a_owner);
set local session_replication_role = origin;
select is(pg_temp.opened(:a_verifier, :'own_job'), 'memberships, points, vouchers', 'who does an order sees its parts');
select is(pg_temp.opened(:a_verifier, id), 'nothing', 'and not those of another order')
from public.jobs where tenant_id = :tenant_a and id <> :'own_job' and trip_id is distinct from (select trip_id from public.jobs where id = :'own_job') order by id limit 1;

-- Every role that a company starts with, as it was before and as it is now: each list, for each customer
-- and order. The old text is the text of today without the added lines.
create function pg_temp.old_text(p_f regprocedure) returns void language plpgsql as $$
declare
  v text := pg_get_functiondef(p_f);
begin
  v := replace(v, 'FUNCTION public.', 'FUNCTION pg_temp.old_');
  v := regexp_replace(v, 'not coalesce\(app\.has_permission\(''jobs\.view_queue''\) or v_job\.id = any \(app\.my_job_ids_for\(''loyalty''\)\), false\)\s+or ', '');
  v := replace(v, ' or not coalesce(app.may_setting(''delivery_offers'', ''view''), false)', '');
  v := replace(v, ' is not distinct from ''full''', ' = ''full''');
  if v = pg_get_functiondef(p_f) or v ~ 'view_queue|may_setting\(''delivery_offers'', ''view''|is not distinct from ''full''' then
    raise exception 'the text of % changed: bring this comparison up to date', p_f;
  end if;
  execute v;
end;
$$;
select count(pg_temp.old_text(f)) as copies from unnest(array['public.points_for_job(uuid)', 'public.vouchers_for_job(uuid)', 'public.memberships_for_job(uuid)',
  'public.offers_customer(uuid)', 'public.offers_settings()']::regprocedure[]) f \gset
create temp table compared (role text, list text, old jsonb, new jsonb, can_open boolean);
do $$
declare
  r record;
  c_person constant uuid := 'd1c00000-0000-4000-8000-000000000005';
begin
  for r in select id, name from public.roles where tenant_id = 'd1000000-0000-4000-8000-000000000000' and is_built_in loop
    set local session_replication_role = replica;
    update public.staff_profiles set role_id = r.id where id = c_person;
    set local session_replication_role = origin;
    insert into pg_temp.compared
    select r.name, a.list, pg_temp.read_as(c_person, 'select pg_temp.old_' || a.f || a.args), pg_temp.read_as(c_person, 'select public.' || a.f || a.args),
           a.job is null or pg_temp.read_as(c_person, format('select to_jsonb(count(*)) from public.jobs where id = %L', a.job)) = '1'::jsonb
    from pg_temp.asks a;
  end loop;
end;
$$;
select is((select string_agg(distinct role, ', ' order by role) from compared), 'Branch Manager, Cashier, Field Staff, Owner, Receptionist, Verifier',
          'all six starting roles are compared');
select cmp_ok((select count(distinct role) from compared where old is not null and list <> 'offers settings'), '>=', 5::bigint, 'and at least five of them read these lists before');
select is((select string_agg(distinct role || ': ' || list, ', ' order by role || ': ' || list) from compared
           where can_open and new is distinct from old and list <> 'offers settings'), null,
          'every customer and order that they can open shows the same as before');
select is((select string_agg(distinct role, ', ' order by role) from compared where list = 'offers settings' and new is not null), 'Owner',
          'the offers settings answer who may open their screen');
select is((select string_agg(distinct role, ', ' order by role) from compared where new is not null and old is null), null, 'and nobody sees more than before');

select * from finish();
rollback;
