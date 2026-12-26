-- Standard 6.4 (limits per person and location), the ways around a limit (DL-5244): work somebody gave
-- themselves, amounts that travel inside something else (a phone's payment that was refused, a message,
-- a voucher, a membership), somebody who became the Owner, and alerts when everyone is limited.
begin;
\ir _fixtures.psql
select plan(34);

\set r_all '''d1e00000-0000-4000-8000-0000000007b2'''
\set u_all '''d1c00000-0000-4000-8000-0000000007c3'''
insert into public.roles (id, tenant_id, name) values (:r_all, :tenant_a, 'Every right');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, :r_all, k.key, 'full' from public.permission_keys k where k.key <> 'access.all_branches';
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
values (:u_all, :tenant_a, 'Limited Person', 'demo.limited', '9000000793', :r_all);
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :u_all, :a_branch_parent), (:tenant_a, :u_all, :a_branch_child);
insert into auth.users (id, email) values (:u_all, 'limited@test.invalid');
update public.staff_profiles set user_id = id where id = :u_all;
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;

create temp table o as
select j.id, j.customer_id, j.workspace_id from public.jobs j
where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
  and j.trip_id is null
order by j.job_number limit 1;
grant select on o to authenticated;
set local session_replication_role = replica;
insert into public.invoice_rows (id, tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select gen_random_uuid(), :tenant_a, :a_branch_parent, id, id, 'invoice', 'OWN-1', 48613.17, app.tenant_today(:tenant_a), gen_random_uuid(), :a_owner from o;
set local session_replication_role = origin;

-- These areas off for this person at the clinic, everything else on.
create function pg_temp.limit_to(p_user uuid, variadic p_areas text[]) returns void language plpgsql as $$
begin
  update public.staff_module_exclusions set is_active = false where staff_id = p_user;
  insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
  select 'd1000000-0000-4000-8000-000000000000', p_user, 'd1b00000-0000-4000-8000-000000000001', a from unnest(p_areas) a where a <> ''
  on conflict (staff_id, branch_id, area) do update set is_active = true;
end;
$$;
-- One answer as this person in the app, or the name of the refusal.
create function pg_temp.ask(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v text; v_hint text; v_state text; v_msg text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_msg = message_text;
    v := 'refused: ' || case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || v_msg end;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v, '');
end;
$$;
-- A save as this person, through the server's door. It is always undone.
create function pg_temp.save(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v text; v_hint text; v_state text; v_msg text;
begin
  perform pg_temp.login_as(p_user);
  begin
    execute p_sql into v;
    raise exception using errcode = 'ZZ999', message = coalesce(v, '');
  exception when sqlstate 'ZZ999' then
    return 'saved';
  when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_msg = message_text;
    return 'refused: ' || case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || v_msg end;
  end;
end;
$$;

-- ================================================================================ a lead and a complaint
insert into public.leads (id, tenant_id, branch_id, name, mobile, owner_staff_id, created_by, source, status)
select 'd1f00000-0000-4000-8000-0000000008a1', tenant_id, branch_id, 'Own Lead', '+919811199999', :a_owner, :a_owner, source, 'new'
from public.leads where branch_id = :a_branch_parent limit 1;
select pg_temp.login_as(:a_owner);
create temp table complaint as
select (app.complaints_create(jsonb_build_object('request_key', gen_random_uuid(), 'job_id', (select id from o), 'description', 'OWN-COMPLAINT',
  'category_id', (select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'complaint_category' and is_active limit 1))) ->> 'id')::uuid as id;
grant select on complaint to authenticated;
-- The person gives both to themselves, through the same doors as the app.
select pg_temp.login_as(:u_all);
select app.leads_assign(jsonb_build_object('request_key', gen_random_uuid(), 'owner_staff_id', :u_all,
                                           'lead_ids', jsonb_build_array('d1f00000-0000-4000-8000-0000000008a1')));
select app.complaints_assign(jsonb_build_object('request_key', gen_random_uuid(), 'complaint_id', (select id from complaint), 'staff_id', :u_all));
\set q_lead '''select name from public.leads where id = ''''d1f00000-0000-4000-8000-0000000008a1'''''''
\set q_leads '''select (public.leads_list(''''{}'''')::text ~ ''''Own Lead'''')::text'''
\set q_complaint '''select description from public.complaints where id = (select id from complaint)'''
\set q_complaints '''select (public.complaints_list(''''{"mine": true}'''')::text ~ (select id::text from complaint))::text'''
\set q_photos '''select (public.complaint_photos((select id from complaint)) is not null)::text'''
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_lead), pg_temp.ask(:u_all, :q_leads), pg_temp.ask(:u_all, :q_complaint), pg_temp.ask(:u_all, :q_complaints),
                    pg_temp.ask(:u_all, :q_photos)),
          'Own Lead, true, OWN-COMPLAINT, true, true', 'without a limit they see the lead and the complaint they gave themselves');
select pg_temp.limit_to(:u_all, 'leads', 'jobs');
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_lead), pg_temp.ask(:u_all, :q_leads)), ', false', 'with Leads off, a lead they gave themselves is closed');
select pg_temp.login_as(:u_all);
select is((select app.leads_can_work(l) from public.leads l where l.id = 'd1f00000-0000-4000-8000-0000000008a1'), false, 'and they cannot work on it');
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_complaint), pg_temp.ask(:u_all, :q_complaints)), ', false', 'with Orders off, a complaint they gave themselves is closed');
select is(pg_temp.ask(:u_all, :q_photos), 'false', 'and so are its photos');
select is(pg_temp.save(:u_all, format('select app.complaints_add_note(%L::jsonb)::text',
            jsonb_build_object('request_key', gen_random_uuid(), 'complaint_id', (select id from complaint), 'note', 'x'))),
          'refused: not_found', 'and a note on it');
set local session_replication_role = replica;
update public.leads set created_by = :u_all where id = 'd1f00000-0000-4000-8000-0000000008a1';
set local session_replication_role = origin;
select is(pg_temp.ask(:u_all, :q_lead), 'Own Lead', 'a lead they entered themselves stays theirs');
select pg_temp.login_as(:u_all);
select is((select app.leads_can_work(l) from public.leads l where l.id = 'd1f00000-0000-4000-8000-0000000008a1'), true, 'and they can work on it');
set local session_replication_role = replica;
update public.leads set created_by = :a_owner where id = 'd1f00000-0000-4000-8000-0000000008a1';
set local session_replication_role = origin;
-- Somebody who cannot hand work out can only have got it from another person: it stays theirs. (Today a
-- complaint is only given to people who hold that right, so this is for a right that was taken away later.)
update public.role_permissions set is_granted = false where role_id = :r_all and permission_key in ('leads.import_assign', 'jobs.manage_complaints');
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_lead), pg_temp.ask(:u_all, :q_leads), pg_temp.ask(:u_all, :q_complaint)),
          'Own Lead, true, OWN-COMPLAINT', 'a lead or a complaint another person gave them stays theirs, also with the area off');
update public.role_permissions set is_granted = true where role_id = :r_all and permission_key in ('leads.import_assign', 'jobs.manage_complaints');

-- ================================================================================ amounts inside something else
-- A payment made on a phone without a connection, which the office has to look at.
insert into public.offline_conflicts (tenant_id, branch_id, job_id, client_change_id, change_kind, winning_value, overwritten_value,
                                      changed_offline_at, synced_at, created_by)
select :tenant_a, :a_branch_parent, id, gen_random_uuid(), k.kind, '{}', jsonb_build_object('amount', '48613.17'), now(), now(), :a_field2
from o, (values ('payment'), ('note')) k(kind);
insert into public.offline_changes (tenant_id, branch_id, job_id, client_change_id, change_kind, payload, changed_offline_at, outcome, outcome_key, created_by)
select :tenant_a, :a_branch_parent, id, gen_random_uuid(), k.kind, '{"amount": "48613.17"}', now(), 'refused', 'job_ended', :a_field2 from o, (values ('payment'), ('note')) k(kind);
\set q_conflicts '''select string_agg(change_kind, '''' '''' order by change_kind) from public.offline_conflicts where job_id = (select id from o)'''
\set q_changes '''select string_agg(change_kind, '''' '''' order by change_kind) from public.offline_changes where job_id = (select id from o)'''
select pg_temp.limit_to(:u_all, '');
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_conflicts), pg_temp.ask(:u_all, :q_changes)), 'note payment, note payment', 'without a limit they see what a phone could not save');
select pg_temp.limit_to(:u_all, 'money');
select is(concat_ws(', ', pg_temp.ask(:u_all, :q_conflicts), pg_temp.ask(:u_all, :q_changes)), 'note, note', 'with Money off, not the payments among them');
select is(pg_temp.save(:u_all, format('select app.offline_review_conflict(%L::jsonb)::text',
            jsonb_build_object('conflict_id', (select id from public.offline_conflicts where change_kind = 'payment' and job_id = (select id from o))))),
          'refused: not_allowed', 'and they cannot mark such a payment as looked at');
select is(pg_temp.ask(:a_field2, :q_conflicts), 'note payment', 'who made the payment still sees it');

-- What is still to pay, in a message to the customer.
select pg_temp.login_as(:u_all);
select is((select app.msg_values(j) ->> 'amount due' from public.jobs j where j.id = (select id from o)), '', 'with Money off, a message does not name what is still to pay');
select pg_temp.limit_to(:u_all, '');
select pg_temp.login_as(:u_all);
select isnt((select app.msg_values(j) ->> 'amount due' from public.jobs j where j.id = (select id from o)), '', 'and it does without a limit');

-- A voucher takes money off the bill.
set local session_replication_role = replica;
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by)
select :tenant_a, :a_branch_parent, v.id, o.id, o.customer_id, 'use', 5, gen_random_uuid(), :a_owner
from o, (select id from public.vouchers where tenant_id = :tenant_a order by id limit 1) v;
set local session_replication_role = origin;
\set q_voucher '''select (v ->> ''''is_open'''') || '''' '''' || coalesce(v -> ''''use'''' ->> ''''discount'''', ''''hidden'''') from public.vouchers_for_job((select id from o)) v'''
select is(pg_temp.ask(:u_all, :q_voucher), 'true 5.00', 'without a limit the order says what its voucher takes off');
select pg_temp.limit_to(:u_all, 'money');
select is(pg_temp.ask(:u_all, :q_voucher), 'false hidden', 'with Money off it names the voucher only, and none can be used');

-- Selling a membership takes a payment.
create temp table sale as
select format('select app.membership_sell(%L::jsonb)::text', jsonb_build_object('request_key', gen_random_uuid(), 'customer_id', (select customer_id from o),
  'package_id', p.id, 'branch_id', b.id,
  'lines', jsonb_build_array(jsonb_build_object('amount', p.price_amount,
    'payment_mode_id', (select m.id from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'cash'))))) as q, b.id = :a_branch_parent as is_clinic
from (select * from public.membership_packages where tenant_id = :tenant_a and is_active order by id limit 1) p,
     public.branches b where b.id in (:a_branch_parent, :a_branch_child);
select is(pg_temp.ask(:u_all, 'select string_agg(b ->> ''id'', '' '') from jsonb_array_elements(public.customer_memberships_read((select customer_id from o)) -> ''branches'') b'),
          :a_branch_child, 'with Money off, the sale is not offered at that location');
select is((select pg_temp.save(:u_all, q) from sale where is_clinic), 'refused: not_allowed', 'with Money off, no membership is sold at that location');
select is((select pg_temp.save(:u_all, q) from sale where not is_clinic), 'saved', 'and it still is at the other');
select pg_temp.limit_to(:u_all, '');
select is((select pg_temp.save(:u_all, q) from sale where is_clinic), 'saved', 'and at both without a limit');

-- ================================================================================ an order somebody else gave them
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) select :tenant_a, id, :u_all, 'accompanying', :a_owner from o;
create temp table collect as
select format('select app.money_record_payment(%L::jsonb)::text', jsonb_build_object('job_id', id, 'request_key', gen_random_uuid(), 'kind', 'advance', 'amount', '10',
  'payment_mode_id', (select m.id from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'cash'))) as q from o;
select pg_temp.limit_to(:u_all, 'money', 'jobs', 'field');
select is((select pg_temp.save(:u_all, q) from collect), 'saved', 'an order somebody else gave them: they collect its money, whatever is off');
set local session_replication_role = replica;
update public.job_assignments set created_by = :u_all where staff_id = :u_all;
set local session_replication_role = origin;
select is((select pg_temp.save(:u_all, q) from collect), 'refused: not_found', 'one they put themselves on: not');
-- The phone's own list leaves it out, and still works for the rest.
update public.tenant_settings set is_offline_mode_on = true where tenant_id = :tenant_a;
select is(pg_temp.ask(:u_all, 'select (public.field_offline_pack() ->> ''enabled'') || '' '' || (public.field_offline_pack()::text ~ (select id::text from o))'),
          'true false', 'the phone''s list leaves that order out, and still answers');
update public.tenant_settings set is_offline_mode_on = false where tenant_id = :tenant_a;
delete from public.job_assignments where staff_id = :u_all;

-- ================================================================================ pay plans
-- A driver who works at the clinic only: whoever runs the plans for the whole company, but not Staff pay there.
update public.staff_branches set is_active = (branch_id = :a_branch_parent) where staff_id = :a_field2;
select pg_temp.login_as(:u_all);
select is(app.driver_pay_can_assign(:tenant_a, :a_field2, null), true, 'without a limit they give any driver a pay plan');
select pg_temp.limit_to(:u_all, 'earnings');
select pg_temp.login_as(:u_all);
select is(app.driver_pay_can_assign(:tenant_a, :a_field2, null), false, 'with Staff pay off, not one who works only there');

-- ================================================================================ the Owner is never limited
select pg_temp.limit_to(:u_all, 'money', 'jobs');
update public.staff_profiles set role_id = (select id from public.roles where tenant_id = :tenant_a and is_built_in and base_key = 'owner') where id = :u_all;
select pg_temp.login_as(:u_all);
select is(app.excluded_branch_ids('money'), '{}'::uuid[], 'limits set before somebody became the Owner count no more');
update public.staff_profiles set role_id = :r_all where id = :u_all;
select pg_temp.login_as(:u_all);
select is(app.excluded_branch_ids('money'), array[:a_branch_parent]::uuid[], 'and they count again when somebody else is');

-- ================================================================================ somebody is always told
-- The Owner does not work at the clinic. Everyone else who would be told has the area switched off.
update public.staff_branches set is_active = false where staff_id = :a_owner and branch_id = :a_branch_parent;
update public.branch_managers set is_active = false where staff_id = :a_owner;
select is((select count(*) from app.job_queue_watchers(:tenant_a, :a_branch_parent) w where w = :a_owner), 0::bigint, 'an Owner who works elsewhere is not told while others are');
set local session_replication_role = replica;
delete from public.day_closes where branch_id = :a_branch_parent;
update public.payments set business_date = app.tenant_today(:tenant_a) where branch_id = :a_branch_parent;
set local session_replication_role = origin;
delete from app.money_reminders_sent;
create temp table told (who text, n bigint);
create function pg_temp.remind(p_who text) returns void language plpgsql as $$
begin
  begin
    perform app.run_money_reminders((app.tenant_today('d1000000-0000-4000-8000-000000000000') + 1)::timestamp at time zone 'Asia/Kolkata' + interval '9 hours');
    raise exception using errcode = 'ZZ999', message = (
      select count(*) filter (where recipient_staff_id = 'd1c00000-0000-4000-8000-000000000001') || ' ' || (count(*) > 0)
      from public.notifications where event_key = 'money.day_not_closed');
  exception when sqlstate 'ZZ999' then
    insert into told values (p_who || ': ' || sqlerrm, 0);
  end;
end;
$$;
delete from public.notifications where event_key = 'money.day_not_closed';
select pg_temp.remind('others');
select pg_temp.limit_to(id, 'money', 'jobs') from public.staff_profiles where tenant_id = :tenant_a and id <> :a_owner;
select pg_temp.remind('nobody else');
-- Since DL-5726 the Owner always hears of a day not closed, wherever they work, once.
select is((select string_agg(who, ', ' order by who desc) from told), 'others: 1 true, nobody else: 1 true',
          'a day that nobody closed: the people of the location and the Owner are told, also when everyone else is limited');
select is((select array_agg(w) from app.job_queue_watchers(:tenant_a, :a_branch_parent) w), array[:a_owner]::uuid[], 'a waiting order: the same');
-- Cash that waits with the one person who still has Money: that person alone does not count as told.
set local session_replication_role = replica;
update public.payments set is_desk_collection = false, collected_by_staff_id = :u_all, created_at = now() - interval '10 days'
where branch_id = :a_branch_parent and is_cash_like;
update public.staff_branches set is_active = false where staff_id = :u_all and branch_id <> :a_branch_parent;
set local session_replication_role = origin;
select pg_temp.limit_to(:u_all, '');
delete from public.notifications where event_key = 'money.cash_overdue';
delete from app.money_reminders_sent;
select app.run_money_reminders(now() + interval '3 days');
select is((select string_agg(case recipient_staff_id when :a_owner then 'Owner' when :u_all then 'holder' else 'other' end, ' ' order by recipient_staff_id)
           from public.notifications where event_key = 'money.cash_overdue' and record_id = :u_all), 'Owner holder', 'cash that waits: the holder and the Owner are told');
update public.staff_module_exclusions set is_active = false;
select is((select count(*) from app.owners_instead(:tenant_a, :a_branch_parent, 'money')), 0::bigint, 'where nobody is limited, nothing changes');

-- ================================================================================ who may call the helpers
select is((select string_agg(p.proname, ' ' order by p.proname) from pg_proc p
           where p.pronamespace = 'app'::regnamespace and p.proname in ('my_field_job_ids', 'owners_instead', 'own_work_off_branch_ids')
             and has_function_privilege('authenticated', p.oid, 'execute')), 'own_work_off_branch_ids', 'only the one that the row rules use is open to a signed-in person');

select * from finish();
rollback;
