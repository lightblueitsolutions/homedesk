-- M10: the set-up steps of a new company (Phase 4 section 5, DL-6423). A step counts as done only
-- after its screen was opened, so the company step cannot be ticked unseen.
begin;
\ir _fixtures.psql
select no_plan();

create function pg_temp.mark(p_user uuid, p_step text, p_action text) returns text language plpgsql as $$
declare v text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('role', 'service_role', true);
  begin
    v := public.setup_wizard_mark(v_session, '10.1.1.2', p_step, p_action) ->> 'outcome';
  exception when insufficient_privilege then v := '42501';
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.row() returns public.tenant_setup language sql as $$ select s from public.tenant_setup s where s.tenant_id = 'd1000000-0000-4000-8000-000000000000' $$;
update public.tenant_setup set finished_at = null, done_steps = '{}', skipped_steps = '{}' where tenant_id = :tenant_a;

select is(pg_temp.mark(:a_owner, 'company', 'done'), 'open_first', 'the company step cannot be ticked before its screen was opened');
select is((pg_temp.row()).done_steps, '{}'::text[], 'and nothing is saved');
select is(pg_temp.mark(:a_reception, 'company', 'open'), '42501', 'only the Super Admin works on the set-up');
select is(pg_temp.mark(:a_owner, 'nonsense', 'open'), 'invalid', 'only real steps');
select is(pg_temp.mark(:a_owner, 'company', 'open'), 'ok', 'opening it is written down');
select is(pg_temp.mark(:a_owner, 'company', 'open'), 'ok', 'also a second time');
select is((pg_temp.row()).opened_steps, array['company'], 'once');
select is(pg_temp.mark(:a_owner, 'company', 'done'), 'ok', 'then it can be done');
select is(pg_temp.mark(:a_owner, 'workspaces', 'done'), 'open_first', 'the same for every step');
select is(pg_temp.mark(:a_owner, 'staff', 'skip'), 'ok', 'an optional step can be skipped without opening it');
select is((pg_temp.row()).skipped_steps, array['staff'], 'and is written down as skipped');
select is(pg_temp.mark(:a_owner, null, 'finish'), 'steps_needed', 'the needed steps come first');
select is(pg_temp.mark(:a_owner, s, 'open') || pg_temp.mark(:a_owner, s, 'done'), 'okok', s) from unnest(array['branch', 'workspaces']) s;
select is(pg_temp.mark(:a_owner, null, 'finish'), 'ok', 'then the Super Admin starts');
select is(pg_temp.mark(:a_owner, 'company', 'open'), 'finished', 'after that nothing changes any more');
select throws_ok($$ update public.tenant_setup set opened_steps = array['x'] where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$, '23514', null, 'only real steps are kept');

select * from finish();
rollback;
