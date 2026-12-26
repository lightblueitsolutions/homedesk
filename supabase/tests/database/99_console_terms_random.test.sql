-- The end date of a company, proven in one place (DL-5610, DL-5612). 100 made-up companies each get 30
-- steps drawn from fixed seeds: terms added, changed and cancelled, payments recorded and reversed,
-- the old /platform page's own steps, plan changes and the hourly run. After every step the rules below
-- are checked against what was there before it. A new rule about the end date belongs here.
--
--  end   = tenant_subscriptions.paid_until, empty: the company runs without an end
--  old   = tenant_subscriptions.end_before_terms, the end from before the first term
--  terms = the terms that are not cancelled
--
--  R1  No two terms share a day.
--  R2  With terms, the end is the last day of the last term, or the old day while that is later.
--  R3  The old day is never later than the end, and is kept only while there are terms.
--  R4  A step that is refused changes nothing.
--  R5  Adding a term or recording a payment never makes the end earlier, and never gives a company
--      that runs without an end a day that has passed.
--  R6  Changing a term changes the end by R2 only. The old day moves only when the term had taken it
--      over and is made shorter to a day still to come. So a correction to a day that has passed never
--      takes a later old day away.
--  R7  Cancelling a term never makes the end later. The end becomes empty only for a company that had
--      none before its first term; one that began with a term keeps at least one.
--  R8  A term added and cancelled again leaves the end as it was.
--  R9  Reactivating with a day on the old page: the company ends on exactly that day.
--  R10 A reversal, a plan change and the hourly run never move the end or a term's days.
--  R11 The hourly run never stops a company before its end has passed.
begin;
\ir _fixtures.psql
select plan(8);

select pg_temp.login_as(:super_admin);
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb) returns text language sql as $$
  select public.platform_tenant_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '1.2.3.4', p_action, p_tenant,
    p_values || '{"reason": "Random test"}') ->> 'outcome' $$;
create function pg_temp.term(p_action text, p_tenant uuid, p_values jsonb) returns text language sql as $$
  select app.platform_term_action(p_action, p_tenant, p_values || '{"reason": "Random test"}') ->> 'outcome' $$;
-- What a company has now: its end, the old day, its status and its terms.
create type pg_temp.standing as (ends date, old date, status text, terms jsonb, last date, days text);
create function pg_temp.now_of(p_tenant uuid) returns pg_temp.standing language sql as $$
  select row(s.paid_until, s.end_before_terms, s.status, t.terms, t.last, t.days)::pg_temp.standing
  from public.tenant_subscriptions s,
       lateral (select coalesce(jsonb_agg(jsonb_build_array(x.id, x.term_start, x.term_end) order by x.term_start), '[]') as terms, max(x.term_end) as last,
                       string_agg(x.term_start || '..' || x.term_end, ' ' order by x.term_start) as days
                from public.subscription_terms x where x.tenant_id = s.tenant_id and x.status = 'active') t
  where s.tenant_id = p_tenant $$;

create temp table seen (company int, step int, what text, outcome text);
create temp table broken (company int, step int, rule text, what text);

-- Company n: 0 began with a term; 1 no end; 2 an end to come, no terms; 3 an end that has passed, no terms.
create function pg_temp.start_company(p_n int) returns uuid language plpgsql as $$
declare
  v_id    uuid;
  v_today date := app.tenant_today('d1000000-0000-4000-8000-000000000000');
  v_out   jsonb;
begin
  v_out := public.platform_onboard_tenant((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '1.2.3.4', jsonb_build_object(
    'request_key', gen_random_uuid(), 'legal_name', 'Random ' || p_n || ' Ltd', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata', 'phone_country_code', '+91',
    'plan_key', 'growth', 'allowed_branches', 2, 'paid_until', v_today + 1 + floor(random() * 400)::int,
    'owner_name', 'Owner ' || p_n, 'owner_mobile', '98765' || (10000 + p_n), 'owner_email', 'owner' || p_n || '@test.invalid',
  'location_address_line1', '1 Test Road', 'location_city', 'Kochi', 'location_state', 'IN-KL', 'location_postal_code', '682016'));
  v_id := (v_out ->> 'tenant_id')::uuid;
  if v_id is null then raise exception 'company % was not made: %', p_n, v_out; end if;
  -- It was made some time ago, in another moment than the steps that follow.
  set local session_replication_role = replica;
  update public.tenants set created_at = now() - interval '400 days' where id = v_id;
  update public.subscription_terms set created_at = now() - interval '400 days' where tenant_id = v_id;
  if p_n % 4 <> 0 then
    -- Companies from before terms existed.
    delete from public.subscription_terms where tenant_id = v_id;
    update public.tenant_subscriptions set paid_until = v_today + case p_n % 4 when 2 then 1 + floor(random() * 400)::int when 3 then -1 - floor(random() * 90)::int end
    where tenant_id = v_id;
  end if;
  set local session_replication_role = origin;
  return v_id;
end;
$$;

create function pg_temp.play(p_n int, p_steps int) returns void language plpgsql as $$
declare
  v_id    uuid;
  v_today date := app.tenant_today('d1000000-0000-4000-8000-000000000000');
  a       pg_temp.standing;   -- before
  b       pg_temp.standing;   -- after
  m       pg_temp.standing;   -- in the middle of "add, then cancel"
  v_do    text;
  v_what  text;
  v_out   text;
  v_t     jsonb;
  v_from  date;
  v_to    date;
  v_pay   uuid;
  v_bad   text[];
begin
  perform setseed(p_n / 10000.0);
  v_id := pg_temp.start_company(p_n);
  for v_step in 1..p_steps loop
    a := pg_temp.now_of(v_id);
    v_do := (array['add', 'add', 'add', 'change', 'change', 'change', 'change', 'cancel', 'cancel', 'undo', 'pay', 'pay', 'reverse', 'reverse', 'typed', 'state',
                   'state', 'plan', 'hour'])[1 + floor(random() * 19)::int];
    -- A day: often one that matters (the end, the old day, today or yesterday), else any within two years.
    v_from := case when random() < 0.5 and a.last is not null then a.last + 1 else v_today - 700 + floor(random() * 1100)::int end;
    v_to := case floor(random() * 8)::int when 0 then a.ends when 1 then a.old when 2 then v_today when 3 then v_today - 1 end;
    v_to := coalesce(v_to, v_from + floor(random() * 400)::int);
    v_t := a.terms -> floor(random() * jsonb_array_length(a.terms))::int;
    v_out := 'nothing to do';
    if v_do = 'change' and v_t is not null then
      v_from := case when random() < 0.7 then (v_t ->> 1)::date else v_from end;
      v_out := pg_temp.term('change_term', v_id, jsonb_build_object('term_id', v_t ->> 0, 'term_start', v_from, 'term_end', v_to));
      v_what := format('change %s..%s to %s..%s', v_t ->> 1, v_t ->> 2, v_from, v_to);
    elsif v_do = 'cancel' and v_t is not null then
      v_out := pg_temp.term('cancel_term', v_id, jsonb_build_object('term_id', v_t ->> 0));
      v_what := format('cancel %s..%s', v_t ->> 1, v_t ->> 2);
    elsif v_do in ('add', 'undo') then
      v_out := pg_temp.term('add_term', v_id, jsonb_build_object('term_start', v_from, 'term_end', v_to));
      v_what := format('%s %s..%s', v_do, v_from, v_to);
      if v_do = 'undo' and v_out = 'ok' then
        m := pg_temp.now_of(v_id);
        v_out := pg_temp.term('cancel_term', v_id, jsonb_build_object('term_id',
          (select x.id from public.subscription_terms x where x.tenant_id = v_id and x.status = 'active' and x.term_start = v_from)));
        if v_out <> 'ok' then a := m; end if;
      end if;
    elsif v_do = 'pay' then
      v_out := pg_temp.act('record_payment', v_id, jsonb_build_object('amount', '100', 'paid_on', v_today, 'method', 'Bank transfer', 'period_from', v_from,
        'period_to', v_to, 'request_key', gen_random_uuid()));
      v_what := format('pay %s..%s', v_from, v_to);
    elsif v_do = 'reverse' then
      select p.id into v_pay from public.subscription_payments p where p.tenant_id = v_id and p.entry_kind = 'payment'
        and not exists (select 1 from public.subscription_payments r where r.reverses_payment_id = p.id) order by p.period_from, p.period_to limit 1;
      if found then v_out := pg_temp.act('reverse_payment', v_id, jsonb_build_object('payment_id', v_pay, 'request_key', gen_random_uuid())); end if;
      v_what := 'reverse';
    elsif v_do = 'typed' then
      v_out := pg_temp.act('set_paid_until', v_id, jsonb_build_object('paid_until', case when random() < 0.8 then v_to end));
      v_what := format('typed end %s', v_to);
    elsif v_do = 'state' then
      v_out := pg_temp.act('set_state', v_id, jsonb_build_object('status', 'active', 'paid_until', v_to));
      v_what := format('reactivate to %s', v_to);
    elsif v_do = 'plan' then
      v_out := pg_temp.act('change_plan', v_id, jsonb_build_object('plan_key', (array['core', 'growth', 'full'])[1 + floor(random() * 3)::int]));
      v_what := 'plan';
    elsif v_do = 'hour' then
      perform app.run_subscription_states();
      v_out := 'ok'; v_what := 'hourly run';
    end if;
    continue when v_out = 'nothing to do';
    insert into seen values (p_n, v_step, v_do, v_out);
    b := pg_temp.now_of(v_id);

    v_bad := '{}';
    if exists (select 1 from jsonb_array_elements(b.terms) x, jsonb_array_elements(b.terms) y
               where x ->> 0 < y ->> 0 and (x ->> 1)::date <= (y ->> 2)::date and (x ->> 2)::date >= (y ->> 1)::date) then v_bad := v_bad || text 'R1'; end if;
    if b.last is not null and b.ends is distinct from greatest(b.last, b.old) then v_bad := v_bad || text 'R2'; end if;
    if b.old > b.ends or (b.last is null and b.old is not null) then v_bad := v_bad || text 'R3'; end if;
    if v_out <> 'ok' then
      if (a.ends, a.old, a.status, a.terms) is distinct from (b.ends, b.old, b.status, b.terms) then v_bad := v_bad || text 'R4'; end if;
    elsif v_do in ('add', 'pay') then
      if b.ends is null or b.ends < greatest(a.ends, v_to) or (a.ends is null and b.ends < v_today) then v_bad := v_bad || text 'R5'; end if;
    elsif v_do = 'change' then
      if b.old is distinct from (case when a.old between (v_t ->> 1)::date and (v_t ->> 2)::date and v_to >= v_today then least(a.old, v_to) else a.old end) then
        v_bad := v_bad || text 'R6'; end if;
    elsif v_do = 'cancel' then
      if b.ends > a.ends or (b.last is null and b.ends is distinct from a.old) or (b.ends is null and p_n % 4 = 0) then v_bad := v_bad || text 'R7'; end if;
    elsif v_do = 'undo' then
      if b.ends is distinct from a.ends then v_bad := v_bad || text 'R8'; end if;
    elsif v_do = 'state' then
      if b.ends is distinct from v_to then v_bad := v_bad || text 'R9'; end if;
    elsif v_do in ('reverse', 'plan', 'hour') then
      if (a.ends, a.old, a.terms) is distinct from (b.ends, b.old, b.terms) then v_bad := v_bad || text 'R10'; end if;
      if a.status = 'active' and b.status <> 'active' and (b.ends is null or b.ends >= v_today) then v_bad := v_bad || text 'R11'; end if;
    end if;
    insert into broken select p_n, v_step, r, format('%s = %s | before: end %s, old %s, %s, %s | after: end %s, old %s, %s, %s', v_what, v_out,
      coalesce(a.ends::text, 'none'), coalesce(a.old::text, 'none'), a.status, coalesce(a.days, 'no terms'),
      coalesce(b.ends::text, 'none'), coalesce(b.old::text, 'none'), b.status, coalesce(b.days, 'no terms')) from unnest(v_bad) r;
  end loop;
end;
$$;

select pg_temp.play(n, 30) from generate_series(1, 100) n;

-- The first three breaks are printed, each with what was there before and after.
select is((select string_agg(format('company %s step %s breaks %s: %s', x.company, x.step, x.rule, x.what), E'\n') from (select * from broken order by company, step limit coalesce(nullif(current_setting('x.n', true), ''), '3')::int) x),
          null, 'every rule about the end date holds after every step');
select is((select count(*)::int from broken), 0, 'none is broken anywhere');

-- The draw really does all of it: enough steps of each kind go through, and each refusal is met.
select ok((select count(*) >= 2500 from seen), 'at least 2,500 steps were taken');
select is((select string_agg(k, ', ') from unnest(array['add', 'change', 'cancel', 'undo', 'pay', 'reverse', 'typed', 'state', 'plan', 'hour']) k
           where (select count(*) from seen s where s.what = k and s.outcome = 'ok') < 10), null, 'every kind of step went through at least 10 times');
select is((select string_agg(k, ', ') from unnest(array['overlap', 'invalid', 'term_paid', 'later_term', 'first_term', 'running_first', 'paid_until_past']) k
           where not exists (select 1 from seen s where s.outcome = k)), null, 'every refusal was met');
select is((select string_agg(distinct s.outcome, ', ') from seen s where s.outcome not in ('ok', 'overlap', 'invalid', 'term_paid', 'later_term', 'first_term',
           'running_first', 'paid_until_past')), null, 'and no other answer was given');
select ok((select count(*) >= 20 from public.tenants t join public.tenant_subscriptions s on s.tenant_id = t.id where t.legal_name like 'Random %' and s.end_before_terms is not null),
          'many companies had an old day to keep');
select ok((select count(distinct company) = 100 from seen), 'every company took part');

select * from finish();
rollback;
