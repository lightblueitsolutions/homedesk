-- Phase 3 step 1: the Phase 3 schema (Phase 3 section 17, Tier C list item 1). Decisions DL-900 to DL-919.
-- Covers: default settings rows (new company, workspace, branch workspace), signed-in users cannot
-- write any Phase 3 table, the one-time code hash is never readable, toggle lists only hold the
-- company's own records, settings and business records are never deleted, frozen columns, coupon
-- codes, the SMS balance rule (sum of entries, never below zero, changed only by entries), and the
-- read rules per role (staff documents, SMS ledger, coupon codes, complaints, announcements).
begin;
\ir _fixtures.psql

select plan(58);

create function pg_temp.err(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate;
end;
$$;

-- Error code of a statement as a signed-in user, or 'ok'.
create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A count as a signed-in user.
create function pg_temp.count_as(p_user uuid, p_sql text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- ---------------------------------------------------------------------------
-- Default rows
-- ---------------------------------------------------------------------------

select is((select count(*)::int from public.sms_settings where tenant_id in (:tenant_a, :tenant_b)), 2, 'every company has SMS settings');
select is((select count(*)::int from public.loyalty_settings where tenant_id = :tenant_a and not is_loyalty_on
           and earn_percent = 1 and expiry_months = 12 and not is_voucher_with_points and is_earn_on_pay_later), 1,
          'loyalty starts off, 1% earn, 12 months expiry, no voucher with points (section 4.1)');
select is((select to_ow_hours * 100 + to_bm_hours from public.escalation_settings where tenant_id = :tenant_a), 4824,
          'escalation 24 hours to the branch manager, 48 to the Owner (assumption 03-12)');
select is((select photo_months * 1000 + location_history_days from public.retention_settings where tenant_id = :tenant_a), 12030,
          'retention 12 months photos, 30 days location (section 16)');
select is((select count(*)::int from public.workspaces w where w.tenant_id = :tenant_a
           and not exists (select 1 from public.compensation_settings c where c.workspace_id = w.id)), 0,
          'every workspace has compensation settings');
select is((select count(*)::int from public.compensation_settings where tenant_id = :tenant_a and promised_minutes = 120
           and compensation_kind = 'none' and needs_approval and urgent_surcharge_amount = 0),
          (select count(*)::int from public.workspaces where tenant_id = :tenant_a),
          'compensation defaults: promised 120 minutes, none, needs approval, no surcharge (section 8)');
select is((select count(*)::int from public.branch_workspaces bw where bw.tenant_id = :tenant_a
           and not exists (select 1 from public.appointment_settings s where s.branch_id = bw.branch_id and s.workspace_id = bw.workspace_id)), 0,
          'every branch workspace has appointment settings');
select is((select count(*)::int from public.appointment_settings where tenant_id = :tenant_a and (is_slots_on or slot_minutes <> 60
           or jobs_per_slot <> 2 or booking_ahead_days <> 14)), 0, 'appointments off, 60 minutes, 2 per slot, 14 days (section 9.2)');
select is((select string_agg(label, ',' order by sort_order) from public.choice_lists where tenant_id = :tenant_a and list_key = 'complaint_category'),
          'Late,Quality,Staff behaviour,Billing,Other', 'complaint categories start with the section 10.1 list');
select is((select count(*)::int from public.choice_lists where tenant_id = :tenant_b and list_key = 'staff_document_type'), 4,
          'staff document types start with the section 13 list');

-- A new company, workspace and branch workspace get their rows at once.
select lives_ok($$ select app.create_tenant(gen_random_uuid(), 'Phase Three Test Pvt Ltd', 'P3 Test') $$,
                'a new company can be created');
select is((select count(*)::int from public.tenants t
           join public.sms_settings s on s.tenant_id = t.id join public.loyalty_settings l on l.tenant_id = t.id
           join public.vip_settings v on v.tenant_id = t.id join public.escalation_settings e on e.tenant_id = t.id
           join public.retention_settings r on r.tenant_id = t.id
           where t.display_name = 'P3 Test'), 1, 'a new company gets every Phase 3 settings row');

-- ---------------------------------------------------------------------------
-- No direct writes by signed-in users (every change goes through a reviewed door)
-- ---------------------------------------------------------------------------

select is(pg_temp.err_as(:a_owner, $$ update public.loyalty_settings set is_loyalty_on = true $$), '42501',
          'the Owner cannot switch loyalty on by writing the table');
select is(pg_temp.err_as(:a_owner, format($$ insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points,
            business_date, request_key, job_id) select tenant_id, branch_id, customer_id, 'earn', 1000, current_date, gen_random_uuid(), job_id
            from public.point_entries where tenant_id = %L limit 1 $$, :tenant_a)), '42501',
          'the Owner cannot add points by writing the table');
select is(pg_temp.err_as(:a_owner, $$ insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id, request_key)
            values (app.current_tenant_id(), 'top_up', 1000, 'free', '5a000000-0000-4000-8000-000000000001', gen_random_uuid()) $$), '42501',
          'the Owner cannot give the company SMS credits');
select is(pg_temp.err_as(:super_admin, $$ insert into public.sms_templates (event_key, dlt_template_id, body) values ('rating_link', '1234567', 'Rate us {#var#}') $$),
          '42501', 'even the super admin adds texts only through the door');
select is(pg_temp.err_as(:a_owner, $$ select code_hash from public.sms_otps limit 1 $$), '42501',
          'nobody signed in can read a one-time code''s hash');
select is(pg_temp.count_as(:a_owner, $$ select count(*) from public.sms_otps $$), 1::bigint,
          'the Owner sees the company''s codes (when, to whom, tries) without the hash');

-- ---------------------------------------------------------------------------
-- Toggle lists hold only the company's own records
-- ---------------------------------------------------------------------------

select is(pg_temp.err(format($$ update public.loyalty_settings set no_earn_workspace_ids = array[(select id from public.workspaces
            where tenant_id = %L limit 1)] where tenant_id = %L $$, :tenant_b, :tenant_a)), '23503',
          'a workspace of another company cannot be put in a loyalty list');
select is(pg_temp.err(format($$ update public.vouchers set apply_role_ids = array[(select id from public.roles where tenant_id = %L limit 1)]
            where tenant_id = %L $$, :tenant_b, :tenant_a)), '23503', 'a role of another company cannot apply a voucher');
select is(pg_temp.err(format($$ update public.vouchers set named_customer_ids = array[gen_random_uuid()], audience = 'named'
            where tenant_id = %L $$, :tenant_a)), '23503', 'a customer that does not exist cannot be named on a voucher');
select is(pg_temp.err(format($$ update public.announcements set branch_ids = array[(select id from public.branches where tenant_id = %L limit 1)]
            where tenant_id = %L $$, :tenant_a, :tenant_a)), 'ok', 'own branches can be listed');

-- ---------------------------------------------------------------------------
-- Never deleted; frozen columns
-- ---------------------------------------------------------------------------

select is(pg_temp.err(format($$ delete from public.%I where tenant_id = %L $$, t, :tenant_a)), '42501', format('%s rows are never deleted', t))
from unnest(array['sms_settings', 'loyalty_settings', 'vouchers', 'customer_memberships', 'referrals', 'complaints',
                  'staff_documents', 'retention_settings']) t;
select is(pg_temp.err(format($$ update public.compensation_settings c set workspace_id = (select w.id from public.workspaces w
            where w.tenant_id = c.tenant_id and w.id <> c.workspace_id limit 1) where c.id = (select id from public.compensation_settings
            where tenant_id = %L order by created_at limit 1) $$, :tenant_a)), '42501',
          'compensation settings cannot move to another workspace');
select is(pg_temp.err(format($$ update public.customer_memberships set visits = 50 where tenant_id = %L $$, :tenant_a)), '42501',
          'a sold membership keeps its visits');
select is(pg_temp.err(format($$ update public.customer_memberships set ends_on = ends_on + 30 where tenant_id = %L $$, :tenant_a)), '42501',
          'a sold membership''s end date moves only with an extension entry (step 5, DL-993)');
select is(pg_temp.err(format($$ select set_config('app.membership_extend_writer', 'on', true);
          update public.customer_memberships set ends_on = ends_on + 30 where tenant_id = %L $$, :tenant_a)), 'ok',
          'which the Owner''s "Extend" writes (step 5)');
select is(pg_temp.err(format($$ update public.staff_documents set storage_path = %L || '/x.pdf' where tenant_id = %L $$, :tenant_a, :tenant_a)),
          '42501', 'a staff document''s file path never changes');
select is(pg_temp.err(format($$ update public.voucher_codes set used_at = now() where tenant_id = %L $$, :tenant_a)), 'ok',
          'a coupon code can be marked used');
select is(pg_temp.err(format($$ update public.voucher_codes set used_at = null where tenant_id = %L $$, :tenant_a)), '42501',
          'a used coupon code stays used');
select is(pg_temp.err(format($$ update public.referrals set referrer_customer_id = null where tenant_id = %L $$, :tenant_a)), '42501',
          'who referred a customer never changes');
select is(pg_temp.err(format($$ update public.sms_templates set body = 'Other text {#var#}' where event_key = 'otp_points_redeem' $$)), '42501',
          'a registered SMS text never changes (a new one replaces it)');
select is(pg_temp.err($$ delete from public.sms_templates $$), '42501', 'registered SMS texts are never deleted');

-- Table rules on the new records.
select is(pg_temp.err(format($$ insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, business_date,
            request_key) select tenant_id, branch_id, customer_id, 'redeem', 5, current_date, gen_random_uuid() from public.point_entries
            where tenant_id = %L limit 1 $$, :tenant_a)), '23514', 'a points movement must take from a batch');
select is(pg_temp.err(format($$ insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, business_date,
            request_key, expires_on) select tenant_id, branch_id, customer_id, 'advance', 5, current_date, gen_random_uuid(), current_date + 10
            from public.point_entries where tenant_id = %L limit 1 $$, :tenant_a)), '23514', 'advance points never expire (assumption 03-3)');
select is(pg_temp.err(format($$ insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, valid_from, valid_to)
            values (%L, 'Too much', 'percent_off', 150, '{}', '{}', now(), now() + interval '1 day') $$, :tenant_a)), '23514',
          'a percentage voucher cannot be above 100%');
select is(pg_temp.err(format($$ insert into public.referrals (tenant_id, branch_id, new_customer_id, referrer_customer_id, promoter_id, first_job_id)
            select tenant_id, branch_id, referrer_customer_id, new_customer_id, (select id from public.promoters where tenant_id = %L limit 1), first_job_id
            from public.referrals where tenant_id = %L $$, :tenant_a, :tenant_a)), '23514',
          'a referral names a customer or a promoter, not both');

-- ---------------------------------------------------------------------------
-- SMS balance (section 3.2): the sum of entries, changed only by entries, never below zero
-- ---------------------------------------------------------------------------

select is((select balance_credits from public.sms_settings where tenant_id = :tenant_a),
          (select sum(signed_credits)::int from public.sms_credit_entries where tenant_id = :tenant_a),
          'the balance is the sum of the company''s credit entries');
select is(pg_temp.err(format($$ update public.sms_settings set balance_credits = 99999 where tenant_id = %L $$, :tenant_a)), '42501',
          'the balance cannot be typed, even by the database owner');
select is(pg_temp.err(format($$ update public.sms_settings set is_rating_link_by_sms = true where tenant_id = %L $$, :tenant_a)), 'ok',
          'the SMS switches can change');
select is(pg_temp.err(format($$ insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id,
            corrects_entry_id, request_key) select %L, 'correction_minus', 1000, 'too much', '5a000000-0000-4000-8000-000000000001', id,
            gen_random_uuid() from public.sms_credit_entries where tenant_id = %L limit 1 $$, :tenant_a, :tenant_a)), '23514',
          'no entry can take the balance below zero');
select is((select last_top_up_credits from public.sms_settings where tenant_id = :tenant_a), 50, 'the last top-up size is kept');

-- ---------------------------------------------------------------------------
-- Who reads what
-- ---------------------------------------------------------------------------

select is(pg_temp.count_as(:a_owner, $$ select count(*) from public.staff_documents $$), 1::bigint, 'the Owner sees staff documents');
select is(pg_temp.count_as(:a_manager, $$ select count(*) from public.staff_documents $$), 0::bigint,
          'a branch manager does not see staff documents (section 13: Owner can give)');
select is(pg_temp.count_as(:a_manager, $$ select count(*) from public.sms_credit_entries $$), 0::bigint,
          'a branch manager does not see the SMS ledger');
select is(pg_temp.count_as(:a_manager, $$ select count(*) from public.voucher_codes $$), 0::bigint,
          'a branch manager does not see coupon codes');
select is(pg_temp.count_as(:a_manager, $$ select count(*) from public.point_entries $$), 1::bigint,
          'a branch manager sees customers'' points');
select is(pg_temp.count_as(:a_field1, $$ select count(*) from public.point_entries $$), 0::bigint,
          'field staff do not read the points ledger directly');
select is(pg_temp.count_as(:a_reception, $$ select count(*) from public.complaints $$), 1::bigint,
          'a receptionist (Manage complaints) sees the branch''s complaints');
select is(pg_temp.count_as(:a_field1, $$ select count(*) from public.complaints $$), 0::bigint,
          'field staff do not see complaints they are not part of');
select is(pg_temp.count_as(:a_field1, $$ select count(*) from public.announcements $$), 1::bigint,
          'an announcement to everyone reaches field staff');

select * from finish();
rollback;
