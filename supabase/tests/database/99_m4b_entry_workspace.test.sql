-- M4B (DL-5937). A first entry names only the company's own workspaces. Sent with any other one it is
-- refused, and nothing is made: no order, no customer, no trip, no address.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_other '''e2a00000-0000-4000-8000-000000000001'''
\set ws_none '''99999999-0000-4000-8000-000000000009'''

create function pg_temp.entry_as(p_user uuid, p_workspaces jsonb, p_mobile text) returns text
language plpgsql as $$
declare v_hint text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform public.jobs_action(v_session, '198.51.100.77'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', p_workspaces,
                       'mobile', p_mobile, 'customer_name', 'Entry Person', 'order_source', 'phone',
                       'needs_text', 'Workspace test', 'location_kind', 'typed',
                       'new_address', jsonb_build_object('address_text', '12 Lake Road', 'pin_code', '682020'))));
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.counts() returns text language sql as $$
  select concat_ws(',', (select count(*) from public.jobs), (select count(*) from public.customers),
                        (select count(*) from public.trips), (select count(*) from public.customer_addresses))
$$;
select pg_temp.counts() as before \gset

select is(pg_temp.entry_as(:a_reception, jsonb_build_array(:ws_other), '9822300001'), 'workspace_invalid',
  'a workspace of another company is refused');
select is(pg_temp.entry_as(:a_reception, jsonb_build_array(:ws_none), '9822300001'), 'workspace_invalid',
  'a workspace that does not exist gets the same answer');
select is(pg_temp.entry_as(:a_reception, jsonb_build_array(:ws_ls, :ws_other), '9822300001'), 'workspace_invalid',
  'one own workspace beside it does not let it through');
select is(pg_temp.counts(), :'before', 'nothing was made: no order, customer, trip or address');
select is(pg_temp.entry_as(:a_reception, jsonb_build_array(:ws_ls, :ws_ls), '9822300001'), 'ok',
  'the company''s own workspace still works, also when it is named twice');
select is((select count(*)::int from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+919822300001'),
  1, 'and makes one order');

select * from finish();
rollback;
