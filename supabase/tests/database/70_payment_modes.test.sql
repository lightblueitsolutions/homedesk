-- Payment modes (Phase 1 section 5.5 and 5.8; Tier C list item 9; assumption 17).
--   built-in modes per tenant, fixed names and cash-like flag, Loyalty Points locked off until
--   Phase 3, Pay Later unlocked by Phase 2 step 5 but off until the Owner's Pay Later switch, custom modes, "Manage settings" only, a used mode can never be removed and its
--   cash-like flag can never change, activity log.
-- Separation (G6) for payment_modes is covered by 10_separation.test.sql: every tenant has built-in
-- rows from the seed, so the table is probed in both directions automatically.
begin;
\ir _fixtures.psql

select plan(86);

-- ---------------------------------------------------------------------------
-- Built-in modes
-- ---------------------------------------------------------------------------

select has_table('public', 'payment_modes', 'payment_modes table exists');

select results_eq(
  format($$select base_key, name, is_cash_like, is_active, is_locked
           from public.payment_modes where tenant_id = %L and is_built_in order by sort_order$$, :tenant_a),
  $$values ('cash', 'Cash', true, true, false), ('upi', 'UPI', false, true, false),
           ('card', 'Card', false, true, false), ('loyalty_points', 'Loyalty Points', false, false, false),
           ('prepaid_balance', 'Prepaid Balance', false, false, false), ('pay_later', 'Pay Later', false, false, false)$$,
  'tenant A has the six built-in modes; only Cash is cash-like; Loyalty Points, Prepaid Balance and Pay Later off (Phase 3 steps 3 and 5, Phase 2 step 5)');

select is((select count(*) from public.payment_modes where tenant_id = :tenant_b and is_built_in), 6::bigint,
          'tenant B has the six built-in modes too');

-- A tenant created later gets them at once, and creating them twice does not double them.
select app.create_tenant('f3000000-0000-4000-8000-000000000000', 'Later Tenant Private Limited', 'Later Tenant');
select is((select count(*) from public.payment_modes where tenant_id = 'f3000000-0000-4000-8000-000000000000'), 6::bigint,
          'a new tenant gets the six built-in modes');
select lives_ok($$select app.create_builtin_payment_modes('f3000000-0000-4000-8000-000000000000')$$,
                'creating the built-in modes again is harmless');
select is((select count(*) from public.payment_modes where tenant_id = 'f3000000-0000-4000-8000-000000000000'), 6::bigint,
          'running it again does not add duplicates');

-- Even a direct tenant insert (super admin path) gets them.
insert into public.tenants (id, legal_name, display_name)
values ('f4000000-0000-4000-8000-000000000000', 'Direct Tenant Private Limited', 'Direct Tenant');
select is((select count(*) from public.payment_modes where tenant_id = 'f4000000-0000-4000-8000-000000000000'), 6::bigint,
          'a tenant inserted directly also gets the six built-in modes');

-- Locked means locked for everyone: the database itself refuses (server key: see below).
select throws_ok(
  format($$update public.payment_modes set is_active = true where tenant_id = %L and base_key = 'pay_later'$$, :tenant_a),
  '42501', null, 'not even the table owner can switch Pay Later on outside the Pay Later settings (step 5)');
-- A later phase's migration (database owner, own connection) is the one way to unlock a mode.
select is(pg_temp.rows_changed($$update public.payment_modes set is_locked = true
                                 where tenant_id = 'f3000000-0000-4000-8000-000000000000' and base_key = 'loyalty_points'$$),
          1::bigint, 'a migration can lock or unlock a mode (Phase 3 step 3 unlocked Loyalty Points, Phase 2 step 5 Pay Later)');
update public.payment_modes set is_locked = false
where tenant_id = 'f3000000-0000-4000-8000-000000000000' and base_key = 'loyalty_points';

-- ---------------------------------------------------------------------------
-- The Owner (has "Manage settings")
-- ---------------------------------------------------------------------------

select pg_temp.login_as(:a_owner);
set local role authenticated;

select is((select count(*) from public.payment_modes), 6::bigint, 'the Owner sees the six modes of their own tenant only');

select throws_ok($$update public.payment_modes set is_active = true where base_key = 'loyalty_points'$$,
  null, null, 'the Owner cannot switch Loyalty Points on here: only the loyalty settings switch does (Phase 3)');
select throws_ok($$update public.payment_modes set is_active = true where base_key = 'pay_later'$$,
  null, null, 'the Owner cannot switch Pay Later on here: only the Pay Later settings switch does (step 5)');
select throws_ok($$update public.payment_modes set is_locked = true where base_key = 'pay_later'$$,
  '42501', null, 'the Owner cannot lock Pay Later again');
select throws_ok($$update public.payment_modes set is_locked = true where base_key = 'loyalty_points'$$,
  '42501', null, 'the Owner cannot change whether Loyalty Points is locked');
select throws_ok($$update public.payment_modes set name = 'Online' where base_key = 'upi'$$,
  '42501', null, 'the Owner cannot rename a built-in mode');
select throws_ok($$update public.payment_modes set is_cash_like = false where base_key = 'cash'$$,
  '42501', null, 'the Owner cannot change whether Cash is cash-like');
select throws_ok($$update public.payment_modes set is_cash_like = true where base_key = 'upi'$$,
  '42501', null, 'the Owner cannot make UPI cash-like');
select throws_ok($$update public.payment_modes set base_key = 'card' where base_key = 'upi'$$,
  '42501', null, 'the Owner cannot change a built-in mode''s fixed key');
select throws_ok($$update public.payment_modes set is_built_in = false where base_key = 'card'$$,
  '42501', null, 'the Owner cannot turn a built-in mode into a custom one');
select throws_ok($$select public.delete_payment_mode((select id from public.payment_modes where base_key = 'card'), 'Not used')$$,
  '42501', null, 'the Owner cannot delete a built-in mode');
select throws_ok($$delete from public.payment_modes where base_key = 'card'$$,
  '42501', null, 'nobody deletes a mode with a direct statement (no reason would be recorded)');

select is(pg_temp.rows_changed($$update public.payment_modes set is_active = false where base_key = 'upi'$$), 1::bigint,
          'the Owner can switch UPI off');
select is(pg_temp.rows_changed($$update public.payment_modes set is_active = true where base_key = 'upi'$$), 1::bigint,
          'the Owner can switch UPI back on');
select is(pg_temp.rows_changed($$update public.payment_modes set is_active = false where base_key = 'cash'$$), 1::bigint,
          'the Owner can switch Cash off');
select is(pg_temp.rows_changed($$update public.payment_modes set sort_order = 5 where base_key = 'card'$$), 1::bigint,
          'the Owner can change the order of a built-in mode');

-- Custom modes.
select lives_ok($$insert into public.payment_modes (id, tenant_id, name, is_cash_like)
                  values ('d1f00000-0000-4000-8000-000000000001', app.current_tenant_id(), 'Cheque', true)$$,
                'the Owner can add a custom cash-like mode (Cheque)');
select lives_ok($$insert into public.payment_modes (id, tenant_id, name)
                  values ('d1f00000-0000-4000-8000-000000000002', app.current_tenant_id(), 'Bank transfer')$$,
                'the Owner can add a custom mode that is not cash-like (Bank transfer)');
select is((select is_cash_like from public.payment_modes where name = 'Bank transfer'), false,
          'a custom mode is not cash-like unless switched on');
select is((select is_active from public.payment_modes where name = 'Bank transfer'), true,
          'a custom mode is active when added');

select throws_ok($$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), '  cheque ')$$,
  '23505', null, 'two modes cannot share a name (ignoring case and spaces)');
select throws_ok($$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), 'CASH')$$,
  '23505', null, 'a custom mode cannot take a built-in mode''s name');
select throws_ok($$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), '   ')$$,
  '23514', null, 'a mode needs a name');
select throws_ok($$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), repeat('x', 41))$$,
  '23514', null, 'a mode name is at most 40 characters');
select throws_ok($$insert into public.payment_modes (tenant_id, name, base_key, is_built_in)
                  values (app.current_tenant_id(), 'Fake points', 'loyalty_points', true)$$,
  '42501', null, 'the Owner cannot create a built-in mode');
select throws_ok($$insert into public.payment_modes (tenant_id, name, is_locked)
                  values (app.current_tenant_id(), 'Locked one', true)$$,
  '42501', null, 'the Owner cannot create a locked mode');
select throws_ok($$insert into public.payment_modes (tenant_id, name, first_used_at)
                  values (app.current_tenant_id(), 'Pre-used', now())$$,
  '42501', null, 'the Owner cannot create a mode that claims to be used already');
select throws_ok(format($$insert into public.payment_modes (tenant_id, name) values (%L, 'Sneaky')$$, :tenant_b),
  '42501', null, 'the Owner cannot add a mode to another tenant');

select is(pg_temp.rows_changed($$update public.payment_modes set name = 'Cheque (bank)', is_cash_like = false
                                 where name = 'Cheque'$$), 1::bigint,
          'an unused custom mode can be renamed and its cash-like flag changed');
select is(pg_temp.rows_changed($$update public.payment_modes set is_cash_like = true where name = 'Cheque (bank)'$$), 1::bigint,
          'and changed back');
select throws_ok($$update public.payment_modes set first_used_at = now() where name = 'Bank transfer'$$,
  '42501', null, 'the Owner cannot mark a mode as used');

reset role;

-- Every change is in the activity log.
select ok(exists (select 1 from public.activity_log
                  where action = 'money.payment_mode.created' and record_id = 'd1f00000-0000-4000-8000-000000000001'
                    and created_by = :a_owner),
          'adding a mode is logged with the Owner as actor');
select ok(exists (select 1 from public.activity_log
                  where action = 'money.payment_mode.updated' and record_id = 'd1f00000-0000-4000-8000-000000000001'
                    and new_values ->> 'name' = 'Cheque (bank)' and old_values ->> 'name' = 'Cheque'),
          'renaming a mode is logged with old and new name');

-- ---------------------------------------------------------------------------
-- Used modes: never removed, cash-like never changes, can still be switched off.
-- A stand-in payments table (rolled back) uses the same foreign key and trigger the money module must use.
-- ---------------------------------------------------------------------------

create table public.zz_test_payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete restrict,
  payment_mode_id uuid not null,
  foreign key (tenant_id, payment_mode_id) references public.payment_modes (tenant_id, id) on delete restrict
);
create index on public.zz_test_payments (tenant_id, payment_mode_id);
create trigger zz_test_payments_mode_used after insert on public.zz_test_payments
  for each row execute function app.tg_payment_mode_used('payment_mode_id');

insert into public.zz_test_payments (tenant_id, payment_mode_id)
values (:tenant_a, 'd1f00000-0000-4000-8000-000000000001');

select isnt((select first_used_at from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000001'), null,
            'recording a payment marks its mode as used');
select is((select first_used_at from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000002'), null,
          'other modes stay unused');
-- (Card: the money fixtures record payments in Cash and UPI.)
select ok((select count(*) from public.payment_modes where tenant_id = :tenant_a and base_key = 'card' and first_used_at is null) = 1,
          'a mode is not marked used until a payment uses it');

select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$select public.delete_payment_mode('d1f00000-0000-4000-8000-000000000001', 'Typing mistake')$$,
  '42501', null, 'the Owner cannot delete a mode that has payments');
select throws_ok($$update public.payment_modes set is_cash_like = false where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'the cash-like flag of a used mode can never change (it would rewrite cash in hand)');
select is(pg_temp.rows_changed($$update public.payment_modes set is_active = false
                                 where id = 'd1f00000-0000-4000-8000-000000000001'$$), 1::bigint,
          'a used mode can still be switched off');
select is(pg_temp.rows_changed($$update public.payment_modes set name = 'Cheque (old)'
                                 where id = 'd1f00000-0000-4000-8000-000000000001'$$), 1::bigint,
          'a used custom mode can still be renamed (the change is logged)');
select throws_ok($$select public.delete_payment_mode('d1f00000-0000-4000-8000-000000000002', ' ')$$,
  '22023', null, 'deleting needs a reason');
select lives_ok($$select public.delete_payment_mode('d1f00000-0000-4000-8000-000000000002', 'Added by mistake')$$,
          'the Owner can delete a custom mode that was never used, with a reason');
select is((select count(*) from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000002'), 0::bigint,
          'the unused mode is gone');
reset role;

select ok(exists (select 1 from public.activity_log
                  where action = 'money.payment_mode.deleted' and record_id = 'd1f00000-0000-4000-8000-000000000002'
                    and old_values ->> 'name' = 'Bank transfer' and new_values ->> 'reason' = 'Added by mistake'
                    and created_by = :a_owner),
          'deleting an unused mode is logged with what was deleted and why');

-- The table owner (the role migrations run as) cannot remove a used mode either.
select throws_ok($$delete from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'not even the table owner can delete a used mode');
select throws_ok($$update public.payment_modes set is_cash_like = false where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'not even the table owner can change the cash-like flag of a used mode');
select throws_ok($$update public.payment_modes set first_used_at = null where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'a used mode can never be marked unused again');
select throws_ok(format($$delete from public.payment_modes where tenant_id = %L and base_key = 'upi'$$, :tenant_a),
  '42501', null, 'not even the table owner can delete a built-in mode');
select throws_ok(format($$update public.payment_modes set name = 'Online' where tenant_id = %L and base_key = 'upi'$$, :tenant_a),
  '42501', null, 'not even the table owner can rename a built-in mode');

-- ---------------------------------------------------------------------------
-- HomeDesk's server code runs as service_role (the server key). Review P7-B1, P7-S2, P7-N1.
-- ---------------------------------------------------------------------------

insert into public.payment_modes (id, tenant_id, name)
values ('d1f00000-0000-4000-8000-000000000003', :tenant_a, 'Spare unused mode');

-- The server role opens no table any more (DL-5945). The right is given back inside this test, so that
-- the guard behind it still has to answer.
grant all on public.payment_modes to service_role;

set local role service_role;
select throws_ok(format($$update public.payment_modes set is_locked = false, is_active = true
                          where tenant_id = %L and base_key = 'pay_later'$$, :tenant_a),
  '42501', null, 'the server key cannot unlock and switch on Pay Later in one statement');
select throws_ok(format($$update public.payment_modes set is_active = true where tenant_id = %L and base_key = 'loyalty_points'$$, :tenant_a),
  '42501', null, 'the server key cannot switch Loyalty Points on (only the loyalty settings switch does)');
select throws_ok(format($$update public.payment_modes set is_locked = true where tenant_id = %L and base_key = 'loyalty_points'$$, :tenant_a),
  '42501', null, 'the server key cannot lock Loyalty Points again');
select throws_ok(format($$update public.payment_modes set is_active = true where tenant_id = %L and base_key = 'pay_later'$$, :tenant_a),
  null, null, 'the server key cannot switch Pay Later on');
select throws_ok(format($$update public.payment_modes set is_locked = true, is_active = false where tenant_id = %L and base_key = 'card'$$, :tenant_a),
  '42501', null, 'the server key cannot lock a mode');
select throws_ok(format($$insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_locked, is_active)
                          values (%L, 'Fake later', 'pay_later', true, true, false)$$, :tenant_b),
  null, null, 'the server key cannot create a built-in or locked mode');
select throws_ok($$delete from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'the server key cannot delete a used mode');
select throws_ok($$update public.payment_modes set is_cash_like = false where id = 'd1f00000-0000-4000-8000-000000000001'$$,
  '42501', null, 'the server key cannot change the cash-like flag of a used mode');
select throws_ok($$update public.payment_modes set first_used_at = now() where id = 'd1f00000-0000-4000-8000-000000000003'$$,
  '42501', null, 'the server key cannot mark a mode as used by hand');
select throws_ok($$delete from public.payment_modes where id = 'd1f00000-0000-4000-8000-000000000003'$$,
  '42501', null, 'the server key cannot delete even an unused mode without a reason');
reset role;
revoke all on public.payment_modes from service_role;
select is((select count(*) from public.payment_modes
           where base_key in ('loyalty_points', 'pay_later') and (is_active or is_locked)),
          0::bigint, 'Loyalty Points and Pay Later are still unlocked and off for every tenant');

-- ---------------------------------------------------------------------------
-- A payment can never be recorded in a locked or switched-off mode (review P7-S1).
-- ---------------------------------------------------------------------------

select throws_ok(format($$insert into public.zz_test_payments (tenant_id, payment_mode_id)
                          select %L, id from public.payment_modes where tenant_id = %L and base_key = 'pay_later'$$, :tenant_a, :tenant_a),
  '23514', null, 'a payment in Pay Later while it is switched off is refused');
select is((select first_used_at from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'), null,
          'and Pay Later is not marked as used');
update public.payment_modes set is_active = false where tenant_id = :tenant_a and base_key = 'upi';
select throws_ok(format($$insert into public.zz_test_payments (tenant_id, payment_mode_id)
                          select %L, id from public.payment_modes where tenant_id = %L and base_key = 'upi'$$, :tenant_a, :tenant_a),
  '23514', null, 'a payment in a switched-off mode is refused');
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'upi';
select lives_ok(format($$insert into public.zz_test_payments (tenant_id, payment_mode_id)
                         select %L, id from public.payment_modes where tenant_id = %L and base_key = 'upi'$$, :tenant_a, :tenant_a),
  'a payment in an active mode is accepted');

-- ---------------------------------------------------------------------------
-- Every table that records a payment mode must block deletes and mark modes as used, including a
-- table whose mode column has no foreign key at all (review P7-S2).
-- ---------------------------------------------------------------------------

create function pg_temp.payment_mode_reference_problems() returns setof text
language sql as $$
  -- Any uuid column whose name mentions a payment mode, outside payment_modes itself.
  with cols as (
    select c.oid as relid, c.relname::text as table_name, a.attname::text as column_name, a.attnum
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relname <> 'payment_modes'
      and a.attnum > 0 and not a.attisdropped and a.attname like '%payment_mode%'
      and a.atttypid = 'uuid'::regtype
  )
  select table_name || '.' || column_name || ': no foreign key to payment_modes that blocks deletes'
  from cols where not exists (
    select 1 from pg_constraint con
    where con.conrelid = cols.relid and con.contype = 'f' and con.confrelid = 'public.payment_modes'::regclass
      and cols.attnum = any (con.conkey) and con.confdeltype in ('r', 'a'))
  union all
  select table_name || '.' || column_name || ': no after-insert row trigger app.tg_payment_mode_used(' || column_name || ')'
  from cols where not exists (
    select 1 from pg_trigger tg join pg_proc p on p.oid = tg.tgfoid
    where tg.tgrelid = cols.relid and p.proname = 'tg_payment_mode_used' and not tg.tgisinternal
      and (tg.tgtype & 1) = 1 and (tg.tgtype & 2) = 0 and (tg.tgtype & 4) = 4
      and tg.tgnargs = 1 and tg.tgargs = convert_to(cols.column_name, 'UTF8') || '\x00'::bytea)
  union all
  -- And any foreign key to payment_modes, whatever the column is called.
  select con.conrelid::regclass::text || ': a reference to payment_modes that does not block deletes'
  from pg_constraint con
  where con.contype = 'f' and con.confrelid = 'public.payment_modes'::regclass and con.confdeltype not in ('r', 'a')
$$;

select is_empty($$select * from pg_temp.payment_mode_reference_problems()$$,
  'every table that records payment modes blocks deleting them and marks them as used');

create table public.zz_bare_mode (id uuid primary key, tenant_id uuid not null, payment_mode_id uuid);
create table public.zz_wrong_trigger (
  id uuid primary key, tenant_id uuid not null, paid_payment_mode_id uuid,
  foreign key (tenant_id, paid_payment_mode_id) references public.payment_modes (tenant_id, id) on delete restrict
);
create trigger zz_wrong_trigger_used after insert on public.zz_wrong_trigger
  for each row execute function app.tg_payment_mode_used('payment_mode_id');
select set_eq($$select * from pg_temp.payment_mode_reference_problems()$$,
  $$values ('zz_bare_mode.payment_mode_id: no foreign key to payment_modes that blocks deletes'),
           ('zz_bare_mode.payment_mode_id: no after-insert row trigger app.tg_payment_mode_used(payment_mode_id)'),
           ('zz_wrong_trigger.paid_payment_mode_id: no after-insert row trigger app.tg_payment_mode_used(paid_payment_mode_id)')$$,
  'the check catches a mode column with no foreign key, and a trigger that names the wrong column');
drop table public.zz_bare_mode;
drop table public.zz_wrong_trigger;
drop table public.zz_test_payments;

-- ---------------------------------------------------------------------------
-- Everyone else: reads modes (needed to record payments), changes nothing.
-- ---------------------------------------------------------------------------

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    get diagnostics v = row_count;
    perform set_config('role', 'none', true);
    return v || ' rows';
  exception when others then
    perform set_config('role', 'none', true);
    return 'refused ' || sqlstate;
  end;
end;
$$;

create function pg_temp.count_as(p_user uuid) returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select count(*) into v from public.payment_modes;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

select ok(pg_temp.count_as(:a_manager) >= 5, 'a Branch Manager can read the modes');
select ok(pg_temp.count_as(:a_cashier) >= 5, 'a Cashier can read the modes');
select ok(pg_temp.count_as(:a_field1) >= 5, 'Field Staff can read the modes');

select isnt(pg_temp.try_as(:a_manager, $$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), 'BM mode')$$),
            '1 rows', 'a Branch Manager cannot add a mode');
select is(pg_temp.try_as(:a_manager, $$update public.payment_modes set is_active = false where base_key = 'upi'$$),
          '0 rows', 'a Branch Manager cannot switch a mode off');
select is(pg_temp.try_as(:a_cashier, $$update public.payment_modes set is_active = false where base_key = 'upi'$$),
          '0 rows', 'a Cashier cannot switch a mode off');
select isnt(pg_temp.try_as(:a_cashier, $$insert into public.payment_modes (tenant_id, name) values (app.current_tenant_id(), 'Cashier mode')$$),
            '1 rows', 'a Cashier cannot add a mode');
select is(pg_temp.try_as(:a_field1, $$select public.delete_payment_mode((select id from public.payment_modes where name = 'Cheque (old)'), 'No reason')$$),
          'refused 42501', 'Field Staff cannot delete a mode');
insert into public.payment_modes (id, tenant_id, name) values ('e2f00000-0000-4000-8000-000000000001', :tenant_b, 'B custom');
select is(pg_temp.try_as(:a_owner, $$select public.delete_payment_mode('e2f00000-0000-4000-8000-000000000001', 'Not mine')$$),
          'refused 42501', 'an Owner cannot delete another tenant''s mode');

-- It follows the permission, not the role name: a Branch Manager given "Manage settings" can.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select sp.tenant_id, sp.role_id, 'access.manage_settings', 'full' from public.staff_profiles sp where sp.id = :a_manager
on conflict (role_id, permission_key) do update set is_granted = true;
select is(pg_temp.try_as(:a_manager, $$update public.payment_modes set is_active = false where base_key = 'card'$$),
          '1 rows', 'with "Manage settings" granted, the same user can switch a mode off');

-- Signed-in users cannot run the server-only functions.
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname in ('create_builtin_payment_modes', 'tg_payment_mode_used')
    and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))
$$, 'signed-in users cannot run the payment mode server functions');

select * from finish();
rollback;
