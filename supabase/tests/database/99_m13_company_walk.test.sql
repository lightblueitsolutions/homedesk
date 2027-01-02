-- The separation of two companies, walked (M13). Every action of every door into the database is asked
-- twice by a Super Admin: with the own company's records, which must work, and with one record at a
-- time taken from the other company, which must not. Then every function a signed-in person can call is
-- given the other company's records and the answer is searched for that company's ids. The lists of
-- doors and functions come from the database itself: a new one that is not in the list, or that this
-- walk can say nothing about, makes this test fail.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(17);

create temp table sides as
select case t.val when :tenant_a then 'first' else 'second' end as who, t.tenant, o.tenant as other, w.val::uuid as owner
from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant join world w on w.tenant = t.tenant and w.name = 'owner'
where t.name = 'tenant';
do $$ declare r record; begin for r in select s.tenant, d.args from sides s, doors d loop perform pg_temp.fill(r.tenant, r.args); end loop; end; $$;
select pg_temp.take_ids();

-- ================================================================================ 1. every action
-- Every action a door knows (read from its own text) is in the list, and the list has nothing else.
create temp table there as
select distinct p.proname::text as door, y[1] as action
from pg_proc p, regexp_matches(pg_get_functiondef(p.oid), $r$(?:when|p_action =|p_action <>|p_action in \(|p_action not in \() ((?:'[a-z_]+'(?:, )?)+)$r$, 'g') x,
     regexp_matches(x[1], $r$'([a-z_]+)'$r$, 'g') y
where p.pronamespace = 'public'::regnamespace and p.proname like '%\_action' and p.proname not like 'platform\_%'
  and p.proname not in ('keyed_action', 'console_action'); -- HomeDesk's own console has doors and a sign-in of its own (99_console_doors)
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from (select * from there except select door, action from doors) x), null,
          'every action of every door is walked');
select is((select string_agg(action, ', ' order by action) from (select p.proname::text as action from pg_proc p where p.pronamespace = 'public'::regnamespace and p.provolatile = 'v'
             and has_function_privilege('authenticated', p.oid, 'execute') except select action from doors where door = 'direct') x),
          -- keyed_rpc opens the ones in the list. The AI functions belong to the AI door; the rest take no record of a company.
          'ai_activity_exported, ai_connection_open, ai_disconnect, ai_tool_begin, ai_tool_log, field_count_job_map, keyed_rpc, keyed_write, my_session_touch',
          'and every function that changes something and needs no door (keyed_write is walked in part 3)');

create temp table own as
select s.who, d.door, d.action, pg_temp.try_it(s.owner, case when d.door = 'direct' then 'authenticated' else 'service_role' end, pg_temp.door_sql(d.door, d.action, d.args, s.tenant)) as a from sides s, doors d;
select is((select string_agg(door || ' ' || action || ' ' || split_part(a, ' ', 3), ', ' order by door, action) from (select distinct door, action, split_part(a, '|', 1) as a from own where a not like 'did %') x),
          -- Two of an order's rules that cannot be on together with the plain cancel, and a handover that waits for somebody else.
          -- All of them find the record first: with the other company's it is "not found" (checked below).
          'jobs_action restore_recycle_bin_item not_found, locate_action attach not_allowed, owner_handover_action confirm_to not_allowed, owner_handover_action send_to not_allowed, sms_options_action cancel_send_code '
          || 'cancel_code_not_needed, sms_options_action cancel_with_code cancel_code_not_needed, sms_options_action mobile_send_code mobile_code_not_needed',
          'with the own company''s records every action works, so a refusal below says something');
select is((select string_agg(door || ' ' || action || ': ' || a, e'\n') from own where a ~ '^did [^|]* OTHERS '), null,
          'and writes no id of the other company');
select is((select string_agg(o.door || ' ' || o.action || ': ' || pg_temp.others_in(s.tenant, o.a), e'\n') from own o join sides s using (who)
           where pg_temp.others_in(s.tenant, o.a) is not null), null, 'and answers with no id of the other company');

create temp table tokens as
select s.who, d.door, d.action, x[1] as token, pg_temp.fill(s.other, '@' || x[1]) as sent
from sides s, doors d, lateral (select distinct x from regexp_matches(d.args, '(?<![a-z0-9])@([a-z_0-9]+)', 'g') x) k;
create temp table swapped as
select k.*, pg_temp.try_it(s.owner, case when d.door = 'direct' then 'authenticated' else 'service_role' end, pg_temp.door_sql_with(d.door, d.action, d.args, s.tenant, s.other, k.token)) as a
from tokens k join sides s using (who) join doors d using (door, action) where k.sent in (select id from ids);
select cmp_ok((select count(*)::int from swapped), '>', 500, 'the other company''s records are tried one at a time');
select is((select string_agg(door || ' ' || action || ' ' || token || ': ' || a, e'\n') from swapped s join sides x using (who)
           where a like 'did %' and split_part(split_part(a, '|', 1), ' OTHERS ', 1) ~ ('(did| )' || left(x.other::text, 2) || ':')), null,
          'no action touches a row of the other company');
select is((select string_agg(door || ' ' || action || ' ' || token || ': ' || a, e'\n') from swapped where a ~ '^did [^|]* OTHERS '), null,
          'no action writes an id of the other company into a row of the own');
select is((select string_agg(w.door || ' ' || w.action || ' ' || w.token || ': ' || w.a, e'\n') from swapped w join sides s using (who)
           where pg_temp.others_in(s.tenant, replace(w.a, w.sent, '')) is not null), null, 'no answer shows an id of the other company that was not sent');
select is((select string_agg(distinct door || ' ' || action || ' ' || token, ', ') from swapped where a like 'did %'),
          'complaints_action create_complaint branch, direct reopen_late_file_removals customer, field_action location job_road, field_extras_action log_outside_area job, jobs_action create_first_entry customer, '
          || 'locate_action new_link branch, memberships_action return_visit member, recurring_action call item_remind',
          'where the other company''s record is passed over, the action went on without it');
select is((select string_agg(distinct w.door || ' ' || w.action || ' ' || w.token, ', ') from swapped w join own o using (who, door, action) where o.a not like 'did %' and w.a = o.a), 'jobs_action restore_recycle_bin_item recycle_bin',
          'records about which this walk says nothing: the second company has nothing it can put back (the first has)');

-- ================================================================================ 2. every function
\ir _reads.psql
create temp table answers as
select c.n, c.f, c.arg, c.q, c.tenant, s.tenant as by_tenant, pg_temp.answer(s.owner, c.q) as a from calls c, sides s;
create temp table shown as
select a.f, a.arg, a.by_tenant = a.tenant as is_own, a.n, array_agg(distinct i.t || ' ' || i.id) as what
from answers a cross join lateral pg_temp.words(a.a) u join ids i on i.id = u and i.tenant = a.tenant
where position(u in a.q) = 0 group by 1, 2, 3, 4;
select is((select string_agg(distinct f || ' (' || arg || '): ' || array_to_string(what, ' '), e'\n') from shown where not is_own), null,
          'no function answers with an id, order number, bill number, mobile or name of the other company, whatever is asked');
-- offers_job_panel and points_for_job name somebody only when the order they are asked about has a reward for being late or used points. Which orders
-- are asked about differs from run to run, so these two may stand on either side.
select is((select string_agg(f, ' ' order by f) from (select f from calls where f not in ('offers_job_panel', 'points_for_job') group by f except select f from shown where is_own) x), 'access_role_two_factor access_two_factor access_username_check activity_chain_status ai_activity ai_assistant_settings appointment_free_slots '
          || 'customer_gifts customer_list_extras dashboard_more driver_pay_mine driver_pay_preview earnings_leavers earnings_preview find_orders '
          || 'incentive_calculator incentive_calculator_options leaderboard merge_customers_preview money_job_payment my_ai_menu my_company_plan my_landing_choices my_landing_path my_organisation_id '
          || 'my_password_recovery my_session my_sign_ins my_suspended_company my_two_factor offers_free_delivery_for own_report_preview pay_later_settings pincode_check '
          || 'platform_tenant_list platform_tenant_modules platform_users_list reconciliation_may_download report_list report_run report_run balance_due report_run busiest_hours '
          || 'report_run collections report_run collections_by_day report_run customers_new_returning report_run driver_cash report_run driver_payouts report_run '
          || 'driver_payouts_by_order report_run jobs_by_stage report_run jobs_by_workspace report_run jobs_cancelled report_run jobs_late report_run leads report_run leads_by_person '
          || 'report_run leads_by_workspace report_run recurring report_run recurring_list report_run redo_complaints report_run refunds_corrections report_run win_back route_batch_candidates '
          || 'sign_in_rules sms_options sms_status staff_photo voucher_coupon_codes',
          'answers without an id or a name, for the own company too: totals and settings, proved in part 4');

-- ================================================================================ 3. every table written directly
-- The app writes some tables itself, through keyed_write. The own row is given each record of the other
-- company in turn, a row of the other company is changed, and a copy of it is made in both companies.
create temp table writes (t text, what text, a text);
do $$
declare
  r record;
  c record;
  v_mine jsonb;
  v_theirs jsonb;
  v_owner uuid := (select owner from sides where who = 'first');
  v_t uuid := 'd1000000-0000-4000-8000-000000000000';
  v_o uuid := 'e2000000-0000-4000-8000-000000000000';
begin
  for r in select t from unnest(app.request_key_write_tables()) t order by 1 loop
    execute format('select to_jsonb(x) from public.%I x where tenant_id = $1 order by x.created_at desc, x.id limit 1', r.t) into v_mine using v_t;
    execute format('select to_jsonb(x) from public.%I x where tenant_id = $1 order by x.created_at desc, x.id limit 1', r.t) into v_theirs using v_o;
    if v_mine is null or v_theirs is null then
      insert into writes values (r.t, 'nothing there', case when v_mine is null then 'first' else 'second' end);
      continue;
    end if;
    -- The other company's row, changed by its id.
    for c in select k.key, k.value from jsonb_each(v_theirs) k where k.key in ('is_active', 'sort_order', 'name', 'note', 'label', 'is_visible_to_field', 'line1', 'address_line1', 'file_name', 'deleted_at') limit 1 loop
      insert into writes values (r.t, 'change theirs', pg_temp.try_it(v_owner, 'authenticated', format('select public.keyed_write(%L, ''update'', %L, %L, gen_random_uuid()::text)::text', r.t, v_theirs ->> 'id', jsonb_build_object(c.key, c.value))));
    end loop;
    -- A copy of it, in their company and in the own.
    insert into writes values (r.t, 'add to theirs', pg_temp.try_it(v_owner, 'authenticated', format('select public.keyed_write(%L, ''insert'', null, %L, gen_random_uuid()::text)::text', r.t,
      v_theirs - array['id', 'created_at', 'created_by', 'updated_at'])));
    -- Every link of the own row to another record, pointed at theirs.
    for c in select k.key, k.value from jsonb_each(v_theirs) k
             where k.key like '%\_id' and k.key not in ('id', 'tenant_id') and k.value #>> '{}' in (select id from ids where tenant = v_o) loop
      insert into writes values (r.t, 'link ' || c.key, pg_temp.try_it(v_owner, 'authenticated', format('select public.keyed_write(%L, ''update'', %L, %L, gen_random_uuid()::text)::text', r.t, v_mine ->> 'id', jsonb_build_object(c.key, c.value))));
      insert into writes values (r.t, 'add with ' || c.key, pg_temp.try_it(v_owner, 'authenticated', format('select public.keyed_write(%L, ''insert'', null, %L, gen_random_uuid()::text)::text', r.t,
        (v_mine - array['id', 'created_at', 'created_by', 'updated_at']) || jsonb_build_object(c.key, c.value))));
    end loop;
  end loop;
end;
$$;
select is((select string_agg(t || ' ' || what || ': ' || a, e'\n') from writes where a like 'did %'
             -- The one-time key of the press is the person's own row; it keeps the id that was sent and nothing was changed.
             and split_part(split_part(a, '|', 1), ' OTHERS ', 1) <> 'did d1:request_keys:insert'), null,
          'no table takes a link to the other company, or a change of its rows');
select is((select string_agg(t || ' ' || what || ' ' || a, ', ' order by t) from writes where what = 'nothing there'), null, 'every one of those tables is tried');

-- ================================================================================ 4. every total
-- Totals show no id, so they are proved another way: with everything of the second company gone, the
-- first gets the same answer to every question, about its own records and about the other's.
-- The whole walk is one moment, so records made or finished in it share their time, and a list by time may
-- show them in any order. An answer is compared by everything it says, not by that order.
create function pg_temp.said(p text) returns text language sql immutable as
$$ select string_agg(x, ',' order by x collate "C") from regexp_split_to_table(p, '[][{},]') x $$;
-- A person's list shows their last 30 sign-ins, and this walk makes thousands in that one moment. Whether the one
-- in use is among the 30 is chance, so its mark is left out of the comparison; the rest of the list is compared.
create function pg_temp.any_sign_in(p_f text, p text) returns text language sql immutable as
$$ select case when p_f = 'my_sign_ins' then replace(p, ',t,f)', ',f,f)') else p end $$;
create temp table alone (n integer, a text);
set local session_replication_role = replica;
do $$
declare r record;
begin
  for r in select c.oid::regclass as t from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped
           where c.relkind = 'r' and c.relnamespace in ('public'::regnamespace, 'app'::regnamespace) and c.relname <> 'tenants' loop
    execute format('delete from %s where tenant_id = $1', r.t) using 'e2000000-0000-4000-8000-000000000000'::uuid;
  end loop;
end;
$$;
set local session_replication_role = origin;
insert into alone select c.n, pg_temp.answer((select owner from sides where who = 'first'), c.q) from calls c;
select is((select string_agg(distinct a.f || ' (' || a.arg || ')', ', ') from answers a join alone b using (n) where a.by_tenant = :tenant_a and pg_temp.said(pg_temp.any_sign_in(a.f, a.a)) <> pg_temp.said(pg_temp.any_sign_in(a.f, b.a))
             and a.f not in ('access_sessions', 'my_sessions', 'access_sign_in_overview')), null, -- every question of this walk is a new sign-in, and these three show it
         
          'and every answer, totals too, is the same when the other company has nothing at all');
select is((select string_agg(distinct a.f, ' ' order by a.f) from (select f from answers where by_tenant = :tenant_a and tenant = :tenant_a group by f having bool_and(a like 'refused:%')) a), 'driver_pay_preview earnings_preview incentive_calculator',
          'functions that refuse every question of this walk');

select * from finish();
rollback;
