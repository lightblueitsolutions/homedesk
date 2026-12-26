-- Standard v4.1 step 7: branch word, head word, branch ID and format, contact email, branch head,
-- "this branch uses a different format" (§3.2-3.6). DL-2760..DL-2771, cards TC-P9M7-01..05.
-- Covers: existing companies keep the word "Branch" and get branch IDs; IDs fill themselves, fit
-- the format, are unique per company only, cannot be removed; the format locks once a branch exists
-- and the Owner's change-format step re-numbers every branch; the branch save keeps who-may-change-
-- what (Owner: ID and head; branch manager: contact email); the Owner's word save refuses "Brand";
-- my_access carries the words; branch formats: Owner or the access.branch_formats permission,
-- company values never copied in, off clears them, state checked against the branch's country;
-- two-company separation throughout.
begin;
\ir _fixtures.psql

select plan(68);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.57'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- A full branch save for the parent branch of tenant A, changed by p_extra.
create function pg_temp.branch_args(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'name', b.name, 'trade_name', b.trade_name,
    'type_label', b.type_label, 'phone', b.phone,
    -- Standard 12.5 (step 6): a branch save sends the address parts.
    'address_line1', b.address_line1, 'city', coalesce(b.city, 'Kochi'),
    'state_code', coalesce(b.state_code, 'IN-KL'), 'country_code', b.country_code, 'postal_code', b.pin_code,
    'workspace_ids', coalesce((select jsonb_agg(bw.workspace_id) from public.branch_workspaces bw
                               where bw.branch_id = b.id and bw.is_enabled), '[]'::jsonb),
    'manager_ids', coalesce((select jsonb_agg(bm.staff_id) from public.branch_managers bm
                             where bm.branch_id = b.id and bm.is_active), '[]'::jsonb),
    'contact_email', 'central@a.test') || p_extra
  from public.branches b where b.id = 'd1b00000-0000-4000-8000-000000000001'
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- existing data (5)
select ok(not exists (select 1 from public.tenant_settings
                      where tenant_id in (:tenant_a, :tenant_b) and branch_label_singular <> 'Branch'),
  'companies that already exist keep the word Branch');
select ok(not exists (select 1 from public.branches where branch_code is null), 'every branch has a branch ID');
select is((select branch_code from public.branches where id = :b_branch), '001', 'company B numbers from 001');
select ok((select count(*) from public.branches where tenant_id = :tenant_a and branch_code = '001') = 1
          and (select count(*) from public.branches where tenant_id = :tenant_b and branch_code = '001') = 1,
  'the same ID in two companies is fine: unique per company only');
select is(pg_temp.try($$ update public.branches set branch_code = (select branch_code from public.branches
          where tenant_id = 'd1000000-0000-4000-8000-000000000000' and id <> 'd1b00000-0000-4000-8000-000000000001' limit 1)
          where id = 'd1b00000-0000-4000-8000-000000000001' $$), '23505',
  'two branches of one company cannot share an ID');

-- ---------------------------------------------------------------- ID rules (9)
-- Standard 6.1 §3.6 (DL-3350): one shape whatever the format: 1 to 15 of A-Z 0-9 - . starting with a letter or digit.
select ok(app.branch_code_fits('numeric', '1') and app.branch_code_fits('numeric', 'KOCHI-01.A')
          and app.branch_code_fits('alphabetic', '000123') and app.branch_code_fits('alphanumeric', 'ABCDEFGHIJKLMNO'),
          'IDs of 1 to 15 letters, digits, hyphens and dots fit in any format');
select ok(not app.branch_code_fits('numeric', 'ABCDEFGHIJKLMNOP') and not app.branch_code_fits('numeric', 'mlp')
          and not app.branch_code_fits('numeric', 'A B'), 'longer than 15, small letters or spaces do not');
select ok(not app.branch_code_fits('numeric', '-') and not app.branch_code_fits('numeric', '.-.')
          and not app.branch_code_fits('numeric', '-1')
          and not app.branch_code_fits('numeric', ''), 'an ID starts with a letter or digit');
select is(app.next_branch_code(:tenant_b, 'alphabetic', 'Malappuram Road'), 'MAL', 'letters come from the name');
select is(app.next_branch_code(:tenant_b, 'alphanumeric', 'Malappuram Road'), 'MAL01', 'letters and a counter');
select is(pg_temp.try($$ update public.branches set branch_code = 'A B' where id = 'e2b00000-0000-4000-8000-000000000001' $$),
  'code_format', 'an ID of the wrong shape is refused, even written directly');
update public.branches set branch_code = '042' where id = :b_branch;
select is(pg_temp.try($$ update public.branches set branch_code = null where id = 'e2b00000-0000-4000-8000-000000000001' $$),
  '23514', 'an ID cannot be removed');
insert into public.branches (id, tenant_id, name, trade_name, address, pin_code, phone)
values ('e2b00000-0000-4000-8000-0000000000f1', :tenant_b, 'Second B', 'B Trade', '1 B Road', '682001', '4840001111');
select is((select branch_code from public.branches where id = 'e2b00000-0000-4000-8000-0000000000f1'), '043',
  'a new branch without an ID gets the next one');
select is(pg_temp.try($$ update public.tenant_settings set branch_code_format = 'alphabetic'
          where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$), 'code_format_locked',
  'the format is locked once the company has a branch');

-- ---------------------------------------------------------------- change format (5)
select is(pg_temp.door((select manager from s), 'change_branch_code_format', '{"format": "alphabetic"}'), 'not_allowed',
  'only the Owner changes the format');
select is(pg_temp.door((select b_owner from s), 'change_branch_code_format', '{"format": "alphanumeric"}'), 'ok',
  'the Owner changes the format');
select is((select string_agg(branch_code, ',' order by created_at, id) from public.branches where tenant_id = :tenant_b),
  'TES01,SEC01', 'every branch of that company gets a new ID in the new format, oldest first');
select is((select branch_code_format from public.tenant_settings where tenant_id = :tenant_a), 'numeric',
  'and the other company is untouched');
select is(pg_temp.door((select b_owner from s), 'change_branch_code_format', '{"format": "hex"}'), 'value_invalid',
  'an unknown format is refused');

-- ---------------------------------------------------------------- branch save (12)
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('branch_code', ' 007 ', 'head_staff_id', :a_manager))), 'ok',
  'the Owner sets the branch ID, contact email and head');
select is((select branch_code || ' ' || contact_email || ' ' || head_staff_id::text from public.branches
           where id = :a_branch_parent), '007 central@a.test ' || :a_manager,
  'stored trimmed, with the email and head');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"branch_code": "C 07"}')),
  'code_invalid', 'the save checks the ID''s shape too');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"branch_code": "kochi-01.a"}')),
  'ok', 'a 1 to 15 character ID with hyphen and dot is kept, in capitals (standard 6.1 §3.6)');
select is((select branch_code from public.branches where id = :a_branch_parent), 'KOCHI-01.A',
  'stored in capitals');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"branch_code": "007"}')),
  'ok', 'and can be changed back');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('branch_code', (select branch_code from public.branches where id = :a_branch_child)))),
  'code_taken', 'an ID another branch has is refused');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('head_staff_id', :b_owner))), 'head_invalid',
  'the head must be staff of this company');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"head_staff_id": null}')), 'ok',
  'the head may be empty');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"contact_email": "not an email"}')),
  'contact_email_invalid', 'a contact email that is sent must be valid');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"contact_email": ""}')),
  'contact_email_invalid', 'and cannot be empty');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args() - 'contact_email'), 'ok',
  'a save that leaves the email out keeps it');
select is(pg_temp.door((select manager from s), 'save_branch', pg_temp.branch_args(
  '{"contact_email": "front@a.test"}')), 'ok', 'the branch''s manager changes the contact email');
select is((select contact_email || ' ' || branch_code from public.branches where id = :a_branch_parent),
  'front@a.test 007', 'the email changed, the ID did not');
select is(pg_temp.door((select manager from s), 'save_branch', pg_temp.branch_args(
  '{"branch_code": "008"}')), 'not_allowed', 'a branch manager cannot change the ID or head');
select is(pg_temp.door((select b_owner from s), 'save_branch', pg_temp.branch_args()), 'not_allowed',
  'another company''s Owner cannot touch this branch');

-- ---------------------------------------------------------------- words (7)
select is(pg_temp.door((select owner from s), 'save_branch_words',
  '{"branch_label_singular": " Store ", "branch_label_plural": "Stores", "branch_head_label": "Store Manager"}'), 'ok',
  'the Owner chooses the words');
select is((select branch_label_singular || '/' || branch_label_plural || '/' || branch_head_label
           from public.tenant_settings where tenant_id = :tenant_a), 'Store/Stores/Store Manager', 'stored trimmed');
select is((select branch_label_singular from public.tenant_settings where tenant_id = :tenant_b), 'Branch',
  'another company''s word is untouched');
select is(pg_temp.door((select owner from s), 'save_branch_words',
  '{"branch_label_singular": "Brand", "branch_label_plural": "Brands", "branch_head_label": "Head"}'),
  'branch_label_brand', 'Brand is never a branch word');
select is(pg_temp.door((select owner from s), 'save_branch_words',
  '{"branch_label_singular": "S", "branch_label_plural": "Stores", "branch_head_label": "Head"}'),
  'branch_label_invalid', 'a word of one letter is refused');
select is(pg_temp.door((select manager from s), 'save_branch_words',
  '{"branch_label_singular": "Site", "branch_label_plural": "Sites", "branch_head_label": "Lead"}'),
  'not_allowed', 'only the Owner changes the words');
select pg_temp.login_as(:a_reception);
select is((public.my_access() -> 'words')::text, '{"head": "Store Manager", "branch": "Store", "branches": "Stores"}',
  'everyone signed in gets the words with who they are');
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- formats (14)
select is(pg_temp.door((select reception from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'date_format', 'DD.MM.YYYY')), 'not_allowed',
  'without the permission a person cannot give a branch its own formats');
select is(pg_temp.door((select owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'country_code', 'AE', 'phone_country_code', '+971',
  'time_zone', 'Asia/Dubai', 'date_format', 'DD.MM.YYYY',
  'time_format', (select time_format from public.tenant_settings where tenant_id = :tenant_a))), 'ok',
  'the Owner switches on a different format');
select is((select concat_ws(',', uses_own_format, override_country_code, override_phone_country_code, override_time_zone,
                  override_date_format, coalesce(override_time_format, 'inherit'))
           from public.branches where id = :a_branch_parent), 't,AE,+971,Asia/Dubai,DD.MM.YYYY,inherit',
  'a value equal to the company''s is stored as nothing (inherited), never copied');
select is(pg_temp.door((select owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'country_code', 'AE', 'state_code', 'IN-KL')),
  'state_invalid', 'a state is checked against the branch''s own country');
select is(pg_temp.door((select owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'country_code', 'AE', 'state_code', 'AE-DU')), 'ok',
  'a state of that country is taken');
select is(pg_temp.door((select owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'time_zone', 'Mars/Base')), 'time_zone_invalid',
  'an unknown time zone is refused');
select is(pg_temp.door((select owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'phone_country_code', '971')), 'phone_code_invalid',
  'a phone code needs its plus');
select is(pg_temp.try($$ update public.branches set uses_own_format = false
          where id = 'd1b00000-0000-4000-8000-000000000001' $$), 'ok', 'switching off directly');
select ok((select override_country_code is null and override_time_zone is null and override_state_code is null
           from public.branches where id = :a_branch_parent), 'clears every override');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select :tenant_a, sp.role_id, 'access.branch_formats', 'full', true from public.staff_profiles sp where sp.id = :a_reception
on conflict (role_id, permission_key) do update set is_granted = true;
select is(pg_temp.door((select reception from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', true, 'number_format', 'dot_comma')), 'ok',
  'a role given access.branch_formats may set them for a branch it sees');
select is(pg_temp.door((select reception from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :b_branch, 'uses_own_format', true, 'number_format', 'dot_comma')), 'not_allowed',
  'but never for another company''s branch');
select is(pg_temp.door((select b_owner from s), 'save_branch_format', jsonb_build_object(
  'branch_id', :a_branch_parent, 'uses_own_format', false)), 'not_allowed',
  'another company''s Owner cannot change this branch''s formats');
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is((select count(*)::int from public.branches where tenant_id = :tenant_a), 0,
  'another company cannot read this company''s branches or their formats');
reset role;
select set_config('request.jwt.claims', '', true);
select is(pg_temp.try($$ insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone,
          head_staff_id) values ('d1000000-0000-4000-8000-000000000000', 'Cross', 'Cross', '1 X Road', '682001',
          '4840002222', 'e2c00000-0000-4000-8000-000000000001') $$), '23503',
  'a head from another company is refused by the database itself');

-- ---------------------------------------------------------------- review fixes (6)
-- A branch whose own ID looks like a change-format placeholder does not stop the change.
update public.branches set branch_code = 'TMP0000001'
where id = (select id from public.branches where tenant_id = :tenant_b order by created_at desc, id desc limit 1);
select is(pg_temp.door((select b_owner from s), 'change_branch_code_format', '{"format": "numeric"}'), 'ok',
  'changing the format works even when a branch ID looks like a placeholder');
select is((select string_agg(branch_code, ',' order by created_at, id) from public.branches where tenant_id = :tenant_b),
  '001,002', 'and every branch gets its new ID');

-- ---------------------------------------------------------------- a new branch with an ID of its own (2)
insert into public.branches (id, tenant_id, name, trade_name, address, pin_code, phone, branch_code)
values ('e2b00000-0000-4000-8000-0000000000f2', :tenant_b, 'Third B', 'B Trade', '1 B Road', '682001', '4840001111', 'kochi-01.abcdef');
select is((select branch_code from public.branches where id = 'e2b00000-0000-4000-8000-0000000000f2'), 'KOCHI-01.ABCDEF',
  'a new branch keeps a typed ID of 15 characters');
select is(app.next_branch_code(:tenant_b, 'numeric', 'Fourth B'), '003', 'and automatic numbers pass over such an ID');
-- A head who has since been disabled does not block other changes; choosing one does.
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('head_staff_id', :a_reception))), 'ok', 'the Owner chooses a head');
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_manager;
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('head_staff_id', :a_manager, 'manager_ids', '[]'::jsonb))), 'head_invalid',
  'a disabled person cannot be made head');
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_reception;
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(
  jsonb_build_object('head_staff_id', :a_reception, 'contact_email', 'desk@a.test',
                     'manager_ids', '[]'::jsonb))), 'ok',
  'a head who left since does not block saving the branch');
-- Only the branch ID index is answered as "ID taken".
-- A stand-in for duplicates, rolled back with the test: another index's duplicate stays a duplicate.
create function public.zz_test_dup() returns trigger language plpgsql as $f$
begin
  if new.name = 'Dup other' then
    raise exception 'dup' using errcode = '23505', constraint = 'branches_tenant_name_key';
  elsif new.name = 'Dup code' then
    raise exception 'dup' using errcode = '23505', constraint = 'branches_tenant_code_key';
  end if;
  return new;
end $f$;
create trigger zz_test_dup before update on public.branches for each row execute function public.zz_test_dup();
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"name": "Dup other"}')), '23505',
  'a duplicate on another index is raised as it was');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"name": "Dup code"}')), 'code_taken',
  'a duplicate on the branch ID index says the ID is taken');
drop trigger zz_test_dup on public.branches;
-- A branch added directly by a signed-in Owner gets its ID; one for another company is refused
-- before anything of that company is read.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is(pg_temp.try(format($$ insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone)
          values (%L, 'Direct', 'Direct', '1 Y Road', '682001', '4840003333') $$, :tenant_a)), 'ok',
  'an Owner adding a branch directly gets the next ID');
select is(pg_temp.try(format($$ insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone,
          branch_code) values (%L, 'Probe', 'Probe', '1 Z Road', '682001', '4840004444', 'zz!') $$, :tenant_b)), '42501',
  'a row for another company is refused before its format is checked');
reset role;
select set_config('request.jwt.claims', '', true);
select ok((select branch_code ~ '^[0-9]{3,}$' from public.branches where tenant_id = :tenant_a and name = 'Direct'),
  'the direct branch''s ID fits the company''s format');

select * from finish();
rollback;
