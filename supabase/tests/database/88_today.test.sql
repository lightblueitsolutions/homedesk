-- Today board and daily job sheet (Phase 1 section 12, step 11). Every tile shows only what the
-- person may see, only for their branches, and never another company's data: the permission
-- matrix and the two-tenant checks for the two new reads live here. Speed at 20,000 jobs is 89.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_b '''e2a00000-0000-4000-8000-000000000001'''
\set a_address '''d1d10000-0000-4000-8000-000000000001'''
\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set b_customer '''e2d00000-0000-4000-8000-000000000001'''

-- A read as a signed-in user.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A statement as a database role: 'ok' or the error code.
create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  if p_user is not null then perform pg_temp.login_as(p_user); end if;
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.board(p_user uuid, p_branch uuid default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.today_board(%L)', p_branch)) $$;
create function pg_temp.sheet(p_user uuid, p_branch uuid, p_day date default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.today_job_sheet(%L, %L)', p_branch, p_day)) $$;
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
-- The total of one count over every branch row of the stages tile.
create function pg_temp.count_of(p_board jsonb, p_key text) returns integer
language sql as $$ select (p_board -> 'stages' -> 'totals' ->> p_key)::integer $$;
-- Job numbers on the daily sheet, in order. Only this file's jobs and the seed's (numbers in the
-- 900000 range): the shared fixtures add a few jobs of their own.
create function pg_temp.numbers(p_sheet jsonb) returns text
language sql as $$ select string_agg(x ->> 'job_number', ',' order by n)
                   from jsonb_array_elements(p_sheet -> 'jobs') with ordinality t(x, n)
                   where x ->> 'job_number' ~ '-9[0-9]{5}$' $$;

-- The boards before this file adds its jobs, so counts are checked as what the new jobs add.
create temp table before_boards as
select 'owner' as who, pg_temp.board(:a_owner) as b
union all select 'reception', pg_temp.board(:a_reception)
union all select 'cashier', pg_temp.board(:a_cashier)
union all select 'owner_b', pg_temp.board(:b_owner);
create function pg_temp.added(p_board jsonb, p_who text, p_key text) returns integer
language sql as $$ select pg_temp.count_of(p_board, p_key) - pg_temp.count_of((select b from before_boards where who = p_who), p_key) $$;

-- ======================================================================== the day's jobs
-- Seed: PD-900001 (pending lead) and PD-900002 (New), both in the main branch, requested today.
\set today 'app.tenant_today(''d1000000-0000-4000-8000-000000000000'')'
-- Start of the company's day (India time). Jobs completed or cancelled "today" below are never dated
-- before it, so a run in the first minutes after midnight still sees them as today's.
\set sod 'date_trunc(''day'', now() at time zone ''Asia/Kolkata'') at time zone ''Asia/Kolkata'''

-- The seed dates its orders on the day it ran. A run that passes midnight in India between the seed
-- and this file would see them as yesterday's, so this file puts them on its own day.
update public.jobs set requested_on = :today where tenant_id = :tenant_a and job_number in ('PD-900001', 'PD-900002');

-- The pharmacy workspace gets a Verification stage (the company can add one in settings).
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
values (:tenant_a, :ws_pd, 'Prescription check', 'verification', 5);

insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, stage_changed_at, started_at, driver_staff_id,
                         completed_at, completed_by, cancelled_at, cancelled_by, cancel_reason,
                         is_deferred, defer_reason, call_back_on, is_number_pending, first_entry_by, created_by, created_at)
values
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910001', :a_customer, :a_address, 'phone', :today, 'Needs a prescription check',
   pg_temp.stage(:ws_pd, 'verification'), now() - interval '20 minutes', null, null, null, null, null, null, null,
   false, null, null, false, :a_reception, :a_reception, now() - interval '50 minutes'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910002', :a_customer, :a_address, 'phone', :today, 'Out for delivery',
   pg_temp.stage(:ws_pd, 'in_progress'), now() - interval '10 minutes', now() - interval '10 minutes', :a_field1,
   null, null, null, null, null, false, null, null, false, :a_reception, :a_reception, now() - interval '2 hours'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910003', :a_customer, :a_address, 'phone', :today, 'Delivered this morning',
   pg_temp.stage(:ws_pd, 'completed'), greatest(now() - interval '5 minutes', :sod), null, null,
   greatest(now() - interval '5 minutes', :sod), :a_owner,
   null, null, null, false, null, null, false, :a_reception, :a_reception, now() - interval '3 hours'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910004', :a_customer, :a_address, 'phone', :today - 3, 'Delivered days ago',
   pg_temp.stage(:ws_pd, 'completed'), now() - interval '3 days', null, null, now() - interval '3 days', :a_owner,
   null, null, null, false, null, null, false, :a_reception, :a_reception, now() - interval '3 days 2 hours'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910005', :a_customer, :a_address, 'phone', :today, 'Cancelled today',
   pg_temp.stage(:ws_pd, 'cancelled'), greatest(now() - interval '1 minute', :sod), null, null, null, null,
   greatest(now() - interval '1 minute', :sod), :a_manager, 'customer_cancelled', false, null, null, false, :a_reception, :a_reception,
   now() - interval '1 hour'),
  (:tenant_a, :a_branch_child, :ws_ls, 'LS-910006', :a_customer, :a_address, 'phone', :today, 'Call back next week',
   pg_temp.stage(:ws_ls, 'new'), now() - interval '30 minutes', null, null, null, null, null, null, null,
   true, 'will_call_back', :today + 7, false, :a_reception, :a_reception, now() - interval '30 minutes'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910007', :a_customer, :a_address, 'phone', :today - 1, 'Left over from yesterday',
   pg_temp.stage(:ws_pd, 'new'), now() - interval '1 day', null, null, null, null, null, null, null,
   false, null, null, true, :a_reception, :a_reception, now() - interval '1 day');

insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values
  (:tenant_a, pg_temp.job('PD-910002'), :a_field1, 'assigned', :a_manager),
  (:tenant_a, pg_temp.job('PD-910002'), :a_field2, 'accompanying', :a_manager);

-- Where the delivery is now (the phone's latest point).
insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, accuracy_m, recorded_at)
values (:tenant_a, pg_temp.job('PD-910002'), :a_branch_parent, :a_field1, true, 11.258753, 75.780411, 15, now() - interval '30 seconds');

-- Bills: 500 on today's completed job, corrected by -50; 999 on the job completed days ago.
insert into public.invoice_rows (id, tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by)
values ('d1fa0000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, pg_temp.job('PD-910003'), pg_temp.job('PD-910003'),
        'invoice', 'INV-T1', 500, :today, gen_random_uuid(), :a_reception),
       ('d1fa0000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, pg_temp.job('PD-910004'), pg_temp.job('PD-910004'),
        'invoice', 'INV-T2', 999, :today - 3, gen_random_uuid(), :a_reception);
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                 business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('PD-910003'), pg_temp.job('PD-910003'), 'correction', -50,
        'd1fa0000-0000-4000-8000-000000000001', 'Discount given', :today, gen_random_uuid(), :a_cashier);

-- Cash: the field person collected 200 in cash on the delivery that is out now.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, pg_temp.job('PD-910002'), pg_temp.job('PD-910002'), 'advance', m.id, true, 200,
       :a_field1, false, :today, gen_random_uuid(), :a_field1
from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'cash';

-- The other company: one delivery out now and one completed today with a bill of 7,777.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, started_at, completed_at, completed_by, first_entry_by, created_by)
values
  (:tenant_b, :b_branch, :ws_b, 'TD-910001', :b_customer, 'phone', app.tenant_today(:tenant_b), 'Other company out now',
   pg_temp.stage(:ws_b, 'in_progress'), now(), null, null, :b_owner, :b_owner),
  (:tenant_b, :b_branch, :ws_b, 'TD-910002', :b_customer, 'phone', app.tenant_today(:tenant_b), 'Other company done',
   pg_temp.stage(:ws_b, 'completed'), null, now(), :b_owner, :b_owner, :b_owner);
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by)
values (:tenant_b, :b_branch, pg_temp.job('TD-910002'), pg_temp.job('TD-910002'), 'invoice', 'INV-B1', 7777,
        app.tenant_today(:tenant_b), gen_random_uuid(), :b_owner);
insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, recorded_at)
values (:tenant_b, pg_temp.job('TD-910001'), :b_branch, :b_field, true, 12.9, 77.6, now());

-- A deferred job whose call-back day was yesterday and is still open: carried over from its
-- call-back day, not from the day it was first asked for (review S1).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, is_deferred, defer_reason, call_back_on,
                         first_entry_by, created_by, created_at)
values (:tenant_a, :a_branch_parent, :ws_pd, 'PD-910008', :a_customer, :a_address, 'phone', :today - 5,
        'Called back yesterday', pg_temp.stage(:ws_pd, 'new'), true, 'will_call_back', :today - 1,
        :a_reception, :a_reception, now() - interval '5 days');

-- Ratings (messaging module): one today on the completed delivery (product 4, driver 2), one in
-- the other company, and one from three days ago that does not count.
insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at) values
  ('d1fb0000-0000-4000-8000-000000000001', :tenant_a, pg_temp.job('PD-910003'), :a_branch_parent,
   extensions.digest('today-test-a', 'sha256'), now() + interval '7 days'),
  ('d1fb0000-0000-4000-8000-000000000002', :tenant_a, pg_temp.job('PD-910004'), :a_branch_parent,
   extensions.digest('today-test-a-old', 'sha256'), now() + interval '7 days'),
  ('e2fb0000-0000-4000-8000-000000000001', :tenant_b, pg_temp.job('TD-910002'), :b_branch,
   extensions.digest('today-test-b', 'sha256'), now() + interval '7 days');
insert into public.ratings (tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars, created_at) values
  (:tenant_a, pg_temp.job('PD-910003'), :a_branch_parent, 'd1fb0000-0000-4000-8000-000000000001', 'product_delivery', 4, 2, now()),
  (:tenant_a, pg_temp.job('PD-910004'), :a_branch_parent, 'd1fb0000-0000-4000-8000-000000000002', 'product_delivery', 5, 5, now() - interval '3 days'),
  (:tenant_b, pg_temp.job('TD-910002'), :b_branch, 'e2fb0000-0000-4000-8000-000000000001', 'product_delivery', 1, 1, now());

create temp table boards as
select 'owner' as who, pg_temp.board(:a_owner) as b
union all select 'manager', pg_temp.board(:a_manager)
union all select 'reception', pg_temp.board(:a_reception)
union all select 'cashier', pg_temp.board(:a_cashier)
union all select 'verifier', pg_temp.board(:a_verifier)
union all select 'field', pg_temp.board(:a_field1)
union all select 'owner_b', pg_temp.board(:b_owner);
grant select on boards to authenticated;
create function pg_temp.b(p_who text) returns jsonb language sql as $$ select b from boards where who = p_who $$;

-- ======================================================================== the shape and the door
select is((select prosecdef from pg_proc where oid = 'public.today_board(uuid)'::regprocedure), false,
  'the Today board reads as the signed-in person (row level security applies to every row)');
select is((select prosecdef from pg_proc where oid = 'public.today_job_sheet(uuid,date)'::regprocedure), false,
  'the daily job sheet reads as the signed-in person too');
select is(pg_temp.as_role(null, 'anon', 'select public.today_board(null)'), '42501',
  'someone not signed in cannot call the Today board');
select is(pg_temp.as_role(null, 'anon', format('select public.today_job_sheet(%L, null)', :a_branch_parent)), '42501',
  'someone not signed in cannot call the daily job sheet');
select ok((pg_temp.b('owner') ->> 'server_time') is not null and (pg_temp.b('owner') ->> 'today')::date = :today,
  'the board carries the database time and the company''s today');

-- ======================================================================== who sees which tile [12]
-- Tile: OW, BM, RC, CA see jobs by stage; OW, BM out now and sales; Level 2 cash; VE, BM, OW verification.
select results_eq(
  $$ select who, (b -> 'can' ->> 'stages')::boolean, (b -> 'can' ->> 'pending')::boolean, (b -> 'can' ->> 'out_now')::boolean,
            (b -> 'can' ->> 'sales')::boolean, (b -> 'can' ->> 'cash')::boolean, (b -> 'can' ->> 'verification')::boolean
     from boards where who <> 'owner_b' order by who $$,
  $$ values ('cashier', true, true, false, false, true, false),
            ('field', false, false, false, false, false, false),
            ('manager', true, true, true, true, true, true),
            ('owner', true, true, true, true, true, true),
            ('reception', true, true, false, false, false, false),
            ('verifier', true, true, false, false, false, true) $$,
  'each role sees exactly the tiles of Phase 1 section 12 (DL-150)');
select is((select count(*)::integer from boards b, lateral (values ('stages'), ('pending'), ('out_now'), ('sales'), ('cash'), ('verification'), ('ratings')) k(key)
           where (b.b -> 'can' ->> k.key)::boolean is false and b.b -> k.key <> 'null'::jsonb), 0,
  'a tile the person may not see carries no data at all, not just a hidden flag');
select is(pg_temp.b('field') -> 'branches', '[]'::jsonb,
  'a field person without "View queue" gets no branch list either');

-- ======================================================================== jobs today by stage
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'new'), 1, 'New counts the confirmed new jobs (the deferred one apart)');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'deferred'), 2, 'deferred jobs are counted as Deferred (one per branch here)');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'verification'), 1, 'Verification is counted');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'in_progress'), 1, 'In progress is counted');
select is(pg_temp.count_of(pg_temp.b('owner'), 'pending_leads'),
          (select count(*)::integer from public.jobs where tenant_id = :tenant_a and is_pending_lead and cancelled_at is null),
  'pending leads are counted on their own');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'number_pending'), 1, 'open jobs still without a mobile are counted');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'completed_today'), 1, 'only jobs completed today count as completed today');
select is(pg_temp.added(pg_temp.b('owner'), 'owner', 'cancelled_today'), 1, 'cancelled today is counted');
select is(jsonb_array_length(pg_temp.b('owner') -> 'stages' -> 'branches'), 2, 'the Owner sees a row per branch');
select is(jsonb_array_length(pg_temp.b('reception') -> 'stages' -> 'branches'), 1,
  'the receptionist sees only the branch they work in');
select is(pg_temp.added(pg_temp.b('reception'), 'reception', 'deferred'), 1,
  'only their own branch''s deferred job, not the other branch''s');
select is(jsonb_array_length(pg_temp.b('manager') -> 'stages' -> 'branches'), 2,
  'the branch manager sees the branch they manage and its child branch');

-- ======================================================================== pending leads (Ibrahim's requirement 3)
select is((pg_temp.b('owner') -> 'pending' ->> 'count')::integer,
          (select count(*)::integer from public.jobs where tenant_id = :tenant_a and is_pending_lead and cancelled_at is null),
  'the pending leads tile counts every waiting lead');
select is((pg_temp.b('owner') -> 'pending' ->> 'oldest_at')::timestamptz,
          (select min(created_at) from public.jobs where tenant_id = :tenant_a and is_pending_lead and cancelled_at is null),
  'and gives when the oldest one came in, for its live timer');
select is(pg_temp.b('owner') -> 'pending' -> 'workspaces' -> 0 ->> 'workspace_id', :ws_pd::text,
  'with a link target per workspace');

-- ======================================================================== out now
select is(jsonb_array_length(pg_temp.b('owner') -> 'out_now'), 1, 'out now lists the one job in progress');
select is(pg_temp.b('owner') -> 'out_now' -> 0 ->> 'job_number', 'PD-910002', 'it is the delivery that started');
select is((pg_temp.b('owner') -> 'out_now' -> 0 -> 'point' ->> 'latitude')::numeric, 11.258753,
  'with where the phone is now, for the map');
select ok(pg_temp.b('owner') -> 'out_now' -> 0 ->> 'person_name' is not null
          and pg_temp.b('owner') -> 'out_now' -> 0 ->> 'entered_at' is not null
          and pg_temp.b('owner') -> 'out_now' -> 0 ->> 'stage_changed_at' is not null,
  'with who is on it and both timer start times (Ibrahim''s requirement 4)');
select is(jsonb_array_length(pg_temp.b('manager') -> 'out_now'), 1, 'the branch manager sees it too');

-- ======================================================================== recorded sales today
select is((pg_temp.b('owner') -> 'sales' ->> 'total')::numeric, 450.00,
  'sales today = invoice rows of jobs completed today, corrections included');
select is((pg_temp.b('owner') -> 'sales' ->> 'jobs')::integer, 1, 'from one completed job');
select is((pg_temp.b('owner') -> 'sales' -> 'workspaces' -> 0 ->> 'total')::numeric, 450.00, 'shown per workspace');
select is(pg_temp.b('owner') ->> 'currency', 'INR', 'in the company''s currency');
select is((pg_temp.b('manager') -> 'sales' ->> 'total')::numeric, 450.00, 'the branch manager sees the same');

-- ======================================================================== cash in hand (Level 2)
select is((pg_temp.b('cashier') -> 'cash' ->> 'total')::numeric
          - coalesce(((select b from before_boards where who = 'cashier') -> 'cash' ->> 'total')::numeric, 0), 200.00,
  'Level 2 sees the total cash in hand (the 200 collected out now is added)');
select is((pg_temp.b('cashier') -> 'cash' ->> 'total')::numeric,
          (select sum((s ->> 'cash_in_hand')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_cashier, 'select public.money_cash_overview(null)') -> 'staff') s),
  'and it is the money module''s own cash in hand, summed');
select ok((select bool_or(s ->> 'staff_id' = :a_field1::text and (s ->> 'cash_in_hand')::numeric >= 200)
           from jsonb_array_elements(pg_temp.b('cashier') -> 'cash' -> 'staff') s),
  'per staff member');
select ok((pg_temp.b('cashier') -> 'cash' ->> 'overdue') is not null, 'and how much of it is overdue');

-- ======================================================================== pending verification
select is((pg_temp.b('verifier') -> 'verification' ->> 'count')::integer, 1, 'the verifier sees how many wait for them');
select is(pg_temp.b('verifier') -> 'verification' -> 'workspaces' -> 0 ->> 'workspace_id', :ws_pd::text,
  'with a link per workspace');

-- ======================================================================== ratings (DL-152)
create function pg_temp.rated(p_who text, p_key text) returns numeric
language sql as $$ select (pg_temp.b(p_who) -> 'ratings' ->> p_key)::numeric
                          - coalesce(((select b from before_boards where who = p_who) -> 'ratings' ->> p_key)::numeric, 0) $$;
select is(pg_temp.rated('owner', 'count'), 1::numeric, 'ratings today counts only today''s ratings (the one from 3 days ago is left out)');
select is((pg_temp.b('owner') -> 'ratings' ->> 'average')::numeric,
          (select round(avg((coalesce(product_stars, 0) + coalesce(driver_stars, 0) + coalesce(service_stars, 0))::numeric
                            / ((product_stars is not null)::int + (driver_stars is not null)::int + (service_stars is not null)::int)), 1)
           from public.ratings where tenant_id = :tenant_a and branch_id in (:a_branch_parent, :a_branch_child)
             and created_at >= (app.tenant_today(:tenant_a)::timestamp at time zone 'Asia/Kolkata')),
  'with the average stars of today''s ratings (each rating at the average of its rows)');
select is(pg_temp.rated('owner', 'low'), 1::numeric, 'and how many had a 1 or 2 star row');
select is((pg_temp.b('manager') -> 'can' ->> 'ratings')::boolean, true, 'the branch manager may view ratings (by role)');
select is((pg_temp.b('reception') -> 'can' ->> 'ratings')::boolean, false, 'the receptionist may not');
select is(pg_temp.b('reception') -> 'ratings', 'null'::jsonb, 'and gets no rating figures');
select is(pg_temp.rated('owner_b', 'count'), 1::numeric, 'company B''s new rating counts only for company B');
select is((pg_temp.b('owner_b') -> 'ratings' ->> 'count')::integer,
          (select count(*)::integer from public.ratings where tenant_id = :tenant_b
             and created_at >= (app.tenant_today(:tenant_b)::timestamp at time zone 'Asia/Kolkata')),
  'and company B sees exactly its own ratings of today');
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
select is(pg_temp.board(:a_manager) -> 'ratings', 'null'::jsonb,
  'under "Named people" a manager who is not named gets no rating figures');
update public.tenant_settings set rating_visibility = 'by_role' where tenant_id = :tenant_a;

-- ======================================================================== pending lead alert (review S4)
select is((pg_temp.b('owner') -> 'pending' ->> 'newest_at')::timestamptz,
          (select max(created_at) from public.jobs where tenant_id = :tenant_a and is_pending_lead and cancelled_at is null),
  'the pending tile gives when the newest lead came in, so a new lead is noticed even if another was confirmed');

-- ======================================================================== workspace home names (review follow-up)
select ok((select bool_and(x ->> 'assigned_name' = 'Demo Field One')
           from jsonb_array_elements(pg_temp.read_as(:a_reception, format('select public.workspace_board(%L, null)', :ws_pd)) -> 'jobs') x
           where x ->> 'job_number' = 'PD-910002'),
  'the receptionist sees who a job is assigned to on the workspace home');

-- ======================================================================== the two companies stay apart
select ok(position('TD-91' in pg_temp.b('owner')::text) = 0, 'company A''s board never shows company B''s jobs');
select ok(position('PD-9' in pg_temp.b('owner_b')::text) = 0 and position('LS-9' in pg_temp.b('owner_b')::text) = 0,
  'company B''s board never shows company A''s jobs');
select is((pg_temp.b('owner_b') -> 'sales' ->> 'total')::numeric, 7777.00, 'company B''s sales are only its own');
select is(jsonb_array_length(pg_temp.b('owner_b') -> 'out_now'), 1, 'company B''s out now is only its own');
select is(pg_temp.board(:a_owner, :b_branch), null, 'asking for the other company''s branch returns nothing');
select is(pg_temp.board(:a_reception, :a_branch_child), null, 'asking for a branch you cannot see returns nothing');
select is(pg_temp.count_of(pg_temp.board(:a_owner, :a_branch_child), 'deferred'), 1, 'one branch at a time works');
select is((pg_temp.board(:a_owner, :a_branch_child) -> 'sales' ->> 'total')::numeric, 0.00,
  'and its sales count only that branch');

-- ======================================================================== the daily job sheet
create temp table sheet_r as select pg_temp.sheet(:a_reception, :a_branch_parent) as s;
grant select on sheet_r to authenticated;
select is(pg_temp.numbers((select s from sheet_r)), 'PD-910007,PD-910008,PD-900002,PD-910001,PD-910002,PD-910003',
  'today''s sheet lists the open jobs left from earlier days first, then the branch''s jobs for today; no pending leads, no cancelled');
select ok((select bool_and((x ->> 'is_carried_over')::boolean = (x ->> 'job_number' in ('PD-910007', 'PD-910008')))
           from jsonb_array_elements((select s from sheet_r) -> 'jobs') x where x ->> 'job_number' ~ '-9[0-9]{5}$'),
  'the jobs left from earlier days are marked as carried over');
select is((select x ->> 'due_on' from jsonb_array_elements((select s from sheet_r) -> 'jobs') x where x ->> 'job_number' = 'PD-910008'),
          (:today - 1)::text,
  'a deferred job is carried over from its call-back day, not the day first asked for (review S1)');
select is((select s from sheet_r) -> 'truncated', 'false'::jsonb, 'the sheet says when it was cut (here it was not)');
select is((select x from jsonb_array_elements((select s from sheet_r) -> 'jobs') x where x ->> 'job_number' = 'PD-910002') ->> 'staff',
          'Demo Field One, Demo Driver Two',
  'each line shows who is on the job');
select ok((select bool_and(x ? 'job_number' and x ? 'customer_name' and x ? 'address' and x ? 'workspace_name'
                           and x ? 'staff' and x ? 'stage_name')
           from jsonb_array_elements((select s from sheet_r) -> 'jobs') x),
  'every line has job number, customer, address, workspace, staff and stage (section 12)');
select ok((select bool_and(x ->> 'address' is not null) from jsonb_array_elements((select s from sheet_r) -> 'jobs') x),
  'with the delivery address');
select is((select s from sheet_r) -> 'branch' ->> 'id', :a_branch_parent::text, 'it names its branch');
select is(pg_temp.numbers(pg_temp.sheet(:a_owner, :a_branch_parent, :today - 3)), 'PD-910004',
  'a past day lists the jobs requested that day');
select is(pg_temp.numbers(pg_temp.sheet(:a_owner, :a_branch_child, :today + 7)), 'LS-910006',
  'a deferred job is on the sheet of its call-back day');
select is(pg_temp.sheet(:a_field1, :a_branch_parent), null, 'a field person without "View queue" gets no sheet');
select is(pg_temp.sheet(:a_reception, :a_branch_child), null, 'nobody gets the sheet of a branch they cannot see');
select is(pg_temp.sheet(:a_owner, :b_branch), null, 'nobody gets another company''s sheet');
select is(pg_temp.sheet(:b_owner, :a_branch_parent), null, 'in either direction');
select is(pg_temp.numbers(pg_temp.sheet(:b_owner, :b_branch)), 'TD-910001,TD-910002', 'company B sees its own sheet');

-- ======================================================================== out now: also what is on its way (DL-6413)
-- PD-910001 leaves with the driver. The order that is being done comes first, then the one on its way.
select pg_temp.money_settle(:a_manager, pg_temp.job('PD-910001'));
update public.jobs set stage_id = pg_temp.stage(:ws_pd, 'dispatched'), stage_changed_at = now(), dispatched_at = now()
where id = pg_temp.job('PD-910001');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, pg_temp.job('PD-910001'), :a_field2, 'assigned', :a_manager);
create temp table on_way as select pg_temp.board(:a_owner) as b;
select is((select string_agg(x ->> 'job_number', ',' order by n)
           from on_way, jsonb_array_elements(b -> 'out_now') with ordinality t(x, n)),
          'PD-910002,PD-910001', 'out now also lists an order that has left and is on its way');
select ok((select x ->> 'person_name' is not null and x -> 'point' = 'null'::jsonb
           from on_way, jsonb_array_elements(b -> 'out_now') x where x ->> 'job_number' = 'PD-910001'),
  'with who took it, and no place on the map until the phone sends one');
select is((select string_agg(x ->> 'job_number', ',') from jsonb_array_elements(pg_temp.board(:b_owner) -> 'out_now') x),
          'TD-910001', 'the other company''s list stays its own');

select * from finish();
rollback;
