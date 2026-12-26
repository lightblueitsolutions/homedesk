-- Photos of the bill (DL-5730 to DL-5735, card TC-P22M3-05): who adds and opens them, the limit, what is kept
-- after completion, and the automatic check, which is off until a company's Super Admin switches it on (DL-5741).
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.97'::inet, p_action,
                                jsonb_build_object('request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state || ' ' || sqlerrm end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    perform set_config('role', 'none', true);
    return to_jsonb('error: ' || sqlerrm);
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.billed(p_number text) returns numeric
language sql as $$ select app.money_job_invoice_amount(j.tenant_id, j.id) from public.jobs j where j.job_number = p_number $$;
create function pg_temp.first_row(p_number text) returns uuid
language sql as $$ select id from public.invoice_rows where job_id = pg_temp.job(p_number) and row_kind = 'invoice' order by created_at, id limit 1 $$;
create function pg_temp.new_job(p_number text, p_ws uuid, p_tag text default 'ready', p_field uuid default null) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_number,
          'd1d00000-0000-4000-8000-000000000001',
          (select a.id from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000001' limit 1),
          false, current_date, 'Bill rules test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  insert into public.job_custom_values (tenant_id, job_id, field_id, value_bool)
  select f.tenant_id, v, f.id, true from public.workspace_custom_fields f
  where f.workspace_id = p_ws and f.required_before_stage_id is not null;
  if p_field is not null then
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    values ('d1000000-0000-4000-8000-000000000000', v, p_field, 'assigned', 'd1c00000-0000-4000-8000-000000000003');
  end if;
  return v;
end;
$$;

-- The stage move itself, whatever screen or job makes it: ok, or the reason it is refused.
create function pg_temp.move(p_number text, p_tag text) returns text
language plpgsql as $$
declare v_hint text;
begin
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = p_tag
                                       order by s.sort_order limit 1)
  where j.job_number = p_number;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.bill(p_number text, p_invoice text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'invoice_number', p_invoice, 'amount', p_amount) $$;
create function pg_temp.collect(p_number text, p_pays jsonb, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'payments', p_pays,
                            'expected_balance', coalesce(pg_temp.due(p_number), 0)::text) || p_extra
$$;
create function pg_temp.cash(p_amount text) returns jsonb
language sql as $$ select jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', p_amount)) $$;

create function pg_temp.photo(p_number text, p_ext text default 'jpg', p_mime text default 'image/jpeg', p_size integer default 200000) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', j.id, 'file_name', 'bill.' || p_ext, 'mime_type', p_mime, 'size_bytes', p_size,
    'storage_path', j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/' || gen_random_uuid() || '.' || p_ext)
  from public.jobs j where j.job_number = p_number
$$;
create function pg_temp.photos(p_user uuid, p_number text) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.money_bill_photos(%L)', pg_temp.job(p_number))) $$;
create function pg_temp.last_photo(p_number text) returns public.attachments
language sql as $$ select a.* from public.attachments a where a.job_id = pg_temp.job(p_number) and a.purpose = 'invoice_photo' and a.deleted_at is null order by a.created_at desc, a.id desc limit 1 $$;
create function pg_temp.may_open(p_user uuid, p_path text) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select to_jsonb(app.can_use_attachment_path(%L))', p_path)) $$;

-- ======================================================================== who adds one
select pg_temp.new_job('PD-998001', :ws_pd, 'ready', :a_field1);
select pg_temp.new_job('LS-998001', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001')), 'ok', 'the office adds a photo of a product''s bill');
select is(pg_temp.m(:a_field1, 'add_bill_photo', pg_temp.photo('PD-998001')), 'office_bills', 'the driver does not');
select is(pg_temp.m(:a_field1, 'add_bill_photo', pg_temp.photo('LS-998001')), 'ok', 'the person doing a service adds theirs');
select is(pg_temp.m(:a_field2, 'add_bill_photo', pg_temp.photo('LS-998001')), 'not_found', 'someone who is not on the order does not');
select is(pg_temp.m(:b_owner, 'add_bill_photo', pg_temp.photo('LS-998001')), 'not_found', 'nor another company');
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001', 'pdf', 'application/pdf')), 'ok', 'a PDF is accepted');
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001', 'svg', 'image/svg+xml')), 'file_type_invalid', 'other files are not');
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001', 'jpg', 'image/jpeg', 5242881)), 'file_too_big', 'nor more than 5 MB');
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001') || jsonb_build_object('storage_path', pg_temp.photo('LS-998001') ->> 'storage_path')),
  'path_invalid', 'nor a place outside this order''s folder');
select pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001')) from generate_series(1, 3);
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001')), 'photo_limit', 'five at most');

-- ======================================================================== who sees them
select is(jsonb_array_length(pg_temp.photos(:a_reception, 'PD-998001') -> 'photos'), 5, 'the office sees the five');
select is(pg_temp.photos(:a_reception, 'PD-998001') ->> 'can_add', 'false', 'and that no more fit');
select is(jsonb_array_length(pg_temp.photos(:a_field1, 'PD-998001') -> 'photos'), 5, 'the driver sees them');
select is(pg_temp.photos(:a_field1, 'PD-998001') ->> 'can_add', 'false', 'without adding');
select is(pg_temp.photos(:a_field2, 'PD-998001'), null, 'someone else sees nothing');
select is(pg_temp.photos(:b_owner, 'PD-998001'), null, 'nor does another company');
select is(pg_temp.may_open(:a_field1, (pg_temp.last_photo('PD-998001')).storage_path), 'true'::jsonb, 'the driver may open the file');
select is(pg_temp.may_open(:b_owner, (pg_temp.last_photo('PD-998001')).storage_path), 'false'::jsonb, 'another company may not');
select isnt(pg_temp.read_as(:a_manager, $$select to_jsonb(count(*)) from public.attachments where purpose = 'invoice_photo'$$), '0'::jsonb, 'the manager sees the file records, also before a bill is entered');
-- (The person who made the entry keeps their own order; the manager did not.)
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_parent, 'money');
select is(pg_temp.photos(:a_manager, 'PD-998001'), null, 'with Money off at this location a person sees no bill photo');
select is(pg_temp.may_open(:a_manager, (pg_temp.last_photo('PD-998001')).storage_path), 'false'::jsonb, 'and opens none');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.job_sheet(%L)', pg_temp.job('PD-998001'))) -> 'files') f
  where f ->> 'purpose' = 'invoice_photo'), 0::bigint, 'also not among the order''s other files');
select is(pg_temp.read_as(:a_manager, $$select to_jsonb(count(*)) from public.attachments where purpose = 'invoice_photo'$$), '0'::jsonb, 'nor in the file records');
delete from public.staff_module_exclusions where staff_id = :a_manager and area = 'money';

-- ======================================================================== taking one away
select is(pg_temp.m(:a_reception, 'remove_bill_photo', jsonb_build_object('attachment_id', (pg_temp.last_photo('PD-998001')).id)), 'reason_required', 'removing needs a reason');
select is(pg_temp.m(:a_field1, 'remove_bill_photo', jsonb_build_object('attachment_id', (pg_temp.last_photo('PD-998001')).id, 'reason', 'x')), 'office_bills', 'and is not for the driver');
create temp table gone as select (pg_temp.last_photo('PD-998001')).id as id;
select is(pg_temp.m(:a_reception, 'remove_bill_photo', jsonb_build_object('attachment_id', (select id from gone), 'reason', 'Wrong bill')), 'ok', 'the office removes one with a reason');
select ok((select deleted_at is not null and delete_reason = 'Wrong bill' from public.attachments where id = (select id from gone)), 'it is marked removed and stays on record');
select is((select count(*) from public.recycle_bin where record_id = (select id from gone)), 0::bigint, 'outside the general recycle bin, whose readers may not all see money');
select is(jsonb_array_length(pg_temp.photos(:a_reception, 'PD-998001') -> 'photos'), 4, 'four are left');

-- A person in the field takes away only a photo they added (DL-5730).
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('LS-998001')), 'ok', 'the office adds a photo of a service''s bill too');
select is((select string_agg(p ->> 'can_remove', ',' order by p ->> 'by') from jsonb_array_elements(pg_temp.photos(:a_field1, 'LS-998001') -> 'photos') p
           where p ->> 'by' is not null), (select string_agg(case when a.created_by = :a_field1 then 'true' else 'false' end, ',' order by s.full_name)
  from public.attachments a join public.staff_profiles s on s.id = a.created_by where a.job_id = pg_temp.job('LS-998001') and a.purpose = 'invoice_photo'),
  'the person is offered to remove only their own');
select is(pg_temp.m(:a_field1, 'remove_bill_photo', jsonb_build_object('attachment_id', a.id, 'reason', 'x')), 'not_your_bill', 'and cannot remove the office''s')
from public.attachments a where a.job_id = pg_temp.job('LS-998001') and a.created_by = :a_reception and a.purpose = 'invoice_photo';
select is(pg_temp.m(:a_field1, 'remove_bill_photo', jsonb_build_object('attachment_id', a.id, 'reason', 'Blurred')), 'ok', 'their own goes with a reason')
from public.attachments a where a.job_id = pg_temp.job('LS-998001') and a.created_by = :a_field1 and a.purpose = 'invoice_photo';

-- ======================================================================== after completion (P1A-227)
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-998001', 'INV-998', '900')), 'ok', 'the order is billed');
select pg_temp.move('PD-998001', 'in_progress');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-998001', pg_temp.cash('900'))), 'ok', 'paid and completed');
select is(jsonb_array_length(pg_temp.photos(:a_reception, 'PD-998001') -> 'photos'), 4, 'the bill photos are still there');
select is(pg_temp.photos(:a_reception, 'PD-998001') ->> 'can_add', 'true', 'and the office may add one that came late');
select is(pg_temp.m(:a_reception, 'add_bill_photo', pg_temp.photo('PD-998001')), 'ok', 'which works');

-- ======================================================================== the automatic check
create function pg_temp.verdict(p_number text, p_answer text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('attachment_id', (pg_temp.last_photo(p_number)).id, 'answer', p_answer, 'read_amount', p_amount, 'number_seen', true) $$;
select is((select count(*) from public.tenant_settings where is_bill_photo_check_on), 0::bigint, 'the automatic check is off for every company');
select is(pg_temp.photos(:a_reception, 'PD-998001') ->> 'is_check_on', 'false', 'the page is told so');
select is(pg_temp.m(:a_reception, 'check_bill_photo', pg_temp.verdict('PD-998001', 'differs', '850')), 'check_off', 'and an answer sent anyway is refused');
-- The switch itself (DL-5741): the Super Admin saves it as themselves, nobody else can, and it is logged.
create function pg_temp.switch_as(p_user uuid, p_on boolean) returns text
language sql as $$
  select pg_temp.read_as(p_user, format('update public.tenant_settings set is_bill_photo_check_on = %L where tenant_id = %L returning to_jsonb(is_bill_photo_check_on)',
                                        p_on, 'd1000000-0000-4000-8000-000000000000')) #>> '{}'
$$;
select is(pg_temp.switch_as(:a_manager, true), null, 'a manager cannot switch the check on');
select is(pg_temp.switch_as(:a_field1, true), null, 'nor can a field person');
select is(pg_temp.switch_as(:b_owner, true), null, 'nor can another company');
select is((select count(*) from public.tenant_settings where is_bill_photo_check_on), 0::bigint, 'and nothing changed');
select is(pg_temp.switch_as(:a_owner, true), 'true', 'the Super Admin can');
select is((select string_agg(tenant_id::text, ',') from public.tenant_settings where is_bill_photo_check_on), :tenant_a, 'for their own company only');
select is((select count(*) from public.activity_log l where l.tenant_id = :tenant_a and l.record_type = 'tenant_settings'
             and l.actor_user_id = :a_owner and l.new_values ->> 'is_bill_photo_check_on' = 'true'), 1::bigint, 'the Audit Trail says who did it');
select is(pg_temp.m(:a_reception, 'check_bill_photo', pg_temp.verdict('PD-998001', 'nonsense', '850')), 'value_invalid', 'only the three answers are taken');
select is(pg_temp.m(:a_field1, 'check_bill_photo', pg_temp.verdict('PD-998001', 'matches', '900')), 'office_bills', 'from those who may add the photo');
-- The fixtures' own example is looked at first, so the list starts empty.
select is((select string_agg(distinct pg_temp.m(:a_manager, 'bill_photo_looked_at', jsonb_build_object('attachment_id', c.attachment_id)), ',')
  from public.bill_photo_checks c where c.tenant_id = :tenant_a and c.answer = 'differs'), 'ok', 'the list is emptied by looking');
select is(pg_temp.m(:a_reception, 'check_bill_photo', pg_temp.verdict('PD-998001', 'unread', null)), 'ok', 'could not read');
select is(pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)), '[]'::jsonb, 'puts nothing on the list');
select is(pg_temp.m(:a_reception, 'check_bill_photo', pg_temp.verdict('PD-998001', 'differs', '850')), 'ok', 'a photo that shows 850');
create temp table tc as select pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)) as v;
select is((select v -> 0 ->> 'job_number' || ' ' || (v -> 0 ->> 'bill_amount') || ' ' || (v -> 0 ->> 'read_amount') from tc), 'PD-998001 900.00 850.00', 'puts the order on "Bills to check" with both amounts');
select is(pg_temp.billed('PD-998001'), 900.00::numeric, 'the bill itself does not change');
select is(pg_temp.read_as(:a_field1, format('select public.money_bills_to_check(%L)', :a_branch_parent)), null, 'a field person cannot open the list');
select is(pg_temp.m(:a_manager, 'bill_photo_looked_at', jsonb_build_object('attachment_id', (pg_temp.last_photo('PD-998001')).id)), 'ok', 'someone in the office looks at it');
select is(pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)), '[]'::jsonb, 'and it leaves the list');
select is((select count(*) from public.bill_photo_checks where job_id = pg_temp.job('PD-998001')), 3::bigint, 'every answer is kept');
select throws_ok($$update public.bill_photo_checks set answer = 'matches'$$, null, null, 'and never changes');

-- With the switch off again nothing of the check is left on any page.
update public.tenant_settings set is_bill_photo_check_on = false where tenant_id = :tenant_a;
select is(pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)), '[]'::jsonb, 'switched off, the list is empty');
select is((select count(*) from jsonb_array_elements(pg_temp.photos(:a_reception, 'PD-998001') -> 'photos') p where p -> 'check' <> 'null'), 0::bigint, 'and no photo carries an answer');

select * from finish();
rollback;
