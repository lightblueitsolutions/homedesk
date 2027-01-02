-- A location's short name (standard 3.3, DL-5864): 1 to 15 characters, one of a kind in the company, filled from the name
-- when nobody types one, changed by the Owner, and the first 15 characters of the name where none is stored yet.
begin;
\ir _fixtures.psql
select no_plan();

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
create function pg_temp.short(p_id uuid) returns text language sql as $$
  select app.branch_short_name(b.short_name, b.name) from public.branches b where b.id = p_id $$;
create function pg_temp.add(p_tenant uuid, p_name text, p_short text default null) returns uuid language sql as $$
  insert into public.branches (tenant_id, name, short_name, trade_name, address, pin_code, phone)
  values (p_tenant, p_name, p_short, 'B Trade', '1 B Road', '682001', '4840001111') returning id $$;

-- ---------------------------------------------------------------- filled in by itself
select is(app.branch_short_name(null, 'North Marrow Service Centre'), 'North Marrow Se', 'a location saved before reads the first 15 characters of its name');
select is(app.branch_short_name(null, 'Fourteen chars and'), 'Fourteen chars', 'without a space at the end');
select is(app.branch_short_name('NKSC', 'North Marrow Service Centre'), 'NKSC', 'and its own short name once it has one');
select is(pg_temp.short(pg_temp.add(:tenant_b, 'North Marrow Service Centre')), 'North Marrow Se', 'a new location starts with it');
select is(pg_temp.short(pg_temp.add(:tenant_b, 'North Marrow Sea View')), 'North Marrow 2', 'a second one with the same start gets a number');
select is(pg_temp.short(pg_temp.add(:tenant_b, 'North Marrow Seventh')), 'North Marrow 3', 'and a third one the next');
select ok((select short_name is not null from public.branches where tenant_id = :tenant_b and name = 'North Marrow Seventh'), 'it is stored with the location');
select is(pg_temp.short(pg_temp.add(:tenant_a, 'North Marrow Service Centre')), 'North Marrow Se', 'another company is not looked at');

-- ---------------------------------------------------------------- the table refuses what may never be
select is(pg_temp.try($$ select pg_temp.add('e2000000-0000-4000-8000-000000000000', 'Long one', 'Sixteen letters!') $$), '23514', '16 characters are refused');
select is(pg_temp.try($$ select pg_temp.add('e2000000-0000-4000-8000-000000000000', 'Same one', 'north marrow SE') $$), '23505', 'two of one company cannot share it, capital letters or not');
select is(pg_temp.try($$ update public.branches set short_name = null where tenant_id = 'e2000000-0000-4000-8000-000000000000' and name = 'North Marrow Seventh' $$), '23514', 'it cannot be removed');

-- ---------------------------------------------------------------- the location form
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "  Centre  "}')), 'ok', 'the Owner saves a short name');
select is(pg_temp.short(:a_branch_parent), 'Centre', 'kept without the spaces around it');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": ""}')), 'ok', 'an empty box');
select is(pg_temp.short(:a_branch_parent), 'Centre', 'keeps the one it has');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args()), 'ok', 'a page of before, which does not know it,');
select is(pg_temp.short(:a_branch_parent), 'Centre', 'leaves it alone');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "Sixteen letters!"}')), 'short_name_invalid', 'too long says so');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args(jsonb_build_object('short_name', upper(pg_temp.short(:a_branch_child))))), 'short_name_taken', 'one that another location goes by says so, stored or not');
select is(pg_temp.door((select manager from s), 'save_branch', pg_temp.branch_args('{"short_name": "Mine"}')), 'not_allowed', 'a manager of the location cannot change it');
select is(pg_temp.door((select manager from s), 'save_branch', pg_temp.branch_args('{"short_name": "Centre"}')), 'ok', 'but may save the rest with it unchanged');
select is(pg_temp.door((select b_owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "Theirs"}')), 'not_allowed', 'another company cannot reach it');
select ok(exists (select 1 from public.activity_log l where l.tenant_id = :tenant_a and l.record_id = :a_branch_parent and l.new_values ->> 'short_name' = 'Centre'), 'the change stands in the audit trail');
-- Two locations of before, with the same first 15 characters: the form sends the name they go by, and both can be saved.
alter table public.branches disable trigger branches_t_short_name;
update public.branches set short_name = null, name = 'West Marrow Sea Road' where id = :a_branch_parent;
update public.branches set short_name = null, name = 'West Marrow Sea View' where id = :a_branch_child;
alter table public.branches enable trigger branches_t_short_name;
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "West Marrow Sea", "phone": "4840007777"}')), 'ok',
  'a location of before is saved with the short name that the form shows, also when another one starts the same');
select is((select phone || coalesce(short_name, ' none') from public.branches where id = :a_branch_parent), (select phone from public.branches where id = :a_branch_parent) || ' none',
  'and has none of its own yet');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "West Marrow Sea", "name": "East Marrow Road"}')), 'ok',
  'and it can be renamed while its box still shows the start of the old name');
select is(app.branch_short_name(b.short_name, b.name), 'East Marrow Roa', 'then it goes by the start of the new one') from public.branches b where b.id = :a_branch_parent;
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch_args('{"short_name": "NMSC"}')), 'ok', 'until somebody gives it one');

select * from finish();
rollback;
