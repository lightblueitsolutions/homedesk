-- Standard 6.1 §8.7 (DL-3320): the Terminology door. Only the Super Admin saves; every word is
-- checked (2 to 40, never "Brand"); a save changes only the person's own company; it goes
-- through the one-time key door.
begin;
\ir _fixtures.psql

select plan(9);

create function pg_temp.save(p_user uuid, p_words jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  perform public.save_terminology(p_words);
  reset role;
  return 'ok';
exception when others then
  reset role;
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

\set good '''{"branch_label_singular":"Store","branch_label_plural":"Stores","branch_head_label":"Store manager","customer_label_singular":"Patient","customer_label_plural":"Patients","front_desk_label":"Reception"}'''

select is(pg_temp.save(:a_manager, :good::jsonb), 'not_allowed', 'a branch manager cannot change the words');
select is(pg_temp.save(:a_owner, (:good::jsonb) || '{"branch_label_singular":"Brand"}'), 'branch_label_brand',
  'Brand is never a location word');
select is(pg_temp.save(:a_owner, (:good::jsonb) || '{"customer_label_plural":"x"}'), 'customer_label_invalid',
  'a one-letter customer word is refused');
select is(pg_temp.save(:a_owner, (:good::jsonb) - 'front_desk_label'), 'desk_label_invalid',
  'a missing front-desk word is refused');
select is(pg_temp.save(:a_owner, :good::jsonb), 'ok', 'the Super Admin saves all six words');
select is(
  (select array[branch_label_singular, branch_label_plural, branch_head_label, customer_label_singular,
                customer_label_plural, front_desk_label] from public.tenant_settings where tenant_id = :tenant_a),
  array['Store', 'Stores', 'Store manager', 'Patient', 'Patients', 'Reception'],
  'company A has the new words');
select isnt((select branch_label_singular from public.tenant_settings where tenant_id = :tenant_b), 'Store',
  'company B keeps its own words');
select ok('save_terminology' = any (app.request_key_rpc_functions()), 'saves go through the one-time key door');
select ok(not has_function_privilege('anon', 'public.save_terminology(jsonb)', 'execute'),
  'signed-out visitors cannot call it');

select * from finish();
rollback;
