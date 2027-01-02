-- The switch for the set-up steps (standard 2.5, DL-5867): the Super Admin can show them again after the start and put
-- them away again; the needed steps still come first, and a company at work is never held in them.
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
    v := public.setup_wizard_mark(v_session, '10.1.1.3', p_step, p_action) ->> 'outcome';
  exception when insufficient_privilege then v := '42501';
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.landing(p_user uuid) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  v := public.my_landing_path();
  perform set_config('role', 'none', true);
  return coalesce(v, '');
end;
$$;
create function pg_temp.shown(p_tenant uuid) returns boolean language sql as $$ select is_setup_shown from public.tenant_settings where tenant_id = p_tenant $$;

-- A company still being set up
insert into public.tenant_setup (tenant_id) values (:tenant_a) on conflict (tenant_id) do update set finished_at = null, done_steps = '{}', skipped_steps = '{}';
select is(pg_temp.mark(:a_owner, null, 'show'), 'ok', 'not finished yet: the steps are on already');
select ok(not pg_temp.shown(:tenant_a), 'and nothing is written down');
select is(pg_temp.mark(:a_owner, null, 'finish'), 'steps_needed', 'they cannot be put away before the needed steps are done');
select is(pg_temp.landing(:a_owner), '/setup', 'the Super Admin still lands in them');

-- A company at work
update public.tenant_setup set finished_at = now() - interval '2 days', done_steps = array['company', 'branch', 'workspaces'], opened_steps = array['company', 'branch', 'workspaces'] where tenant_id = :tenant_a;
create temp table f as select finished_at from public.tenant_setup where tenant_id = :tenant_a;
select is(pg_temp.mark(:a_reception, null, 'show'), '42501', 'only the Super Admin shows them again');
select is(pg_temp.mark(:a_owner, 'staff', 'open'), 'finished', 'put away: nothing can be marked');
select is(pg_temp.mark(:a_owner, null, 'show'), 'ok', 'the Super Admin shows them again');
select ok(pg_temp.shown(:tenant_a), 'and that is kept');
select ok(not pg_temp.shown(:tenant_b), 'for this company only');
select isnt(pg_temp.landing(:a_owner), '/setup', 'but nobody is held in them: the start page stays');
select is(pg_temp.mark(:a_owner, 'staff', 'open') || pg_temp.mark(:a_owner, 'staff', 'done'), 'okok', 'a step can be marked now');
select is(pg_temp.mark(:a_owner, null, 'finish'), 'ok', 'and the steps are put away again');
select ok(not pg_temp.shown(:tenant_a), 'switched off');
select is((select finished_at from public.tenant_setup where tenant_id = :tenant_a), (select finished_at from f), 'the day the company started stays the same');
select ok(exists (select 1 from public.activity_log l where l.tenant_id = :tenant_a and l.record_type = 'tenant_settings' and l.new_values ->> 'is_setup_shown' = 'true'), 'the change stands in the Audit Trail');

-- A company from before the set-up steps existed has no row
alter table public.tenant_setup disable trigger user;
delete from public.tenant_setup where tenant_id = :tenant_b;
alter table public.tenant_setup enable trigger user;
select is(pg_temp.mark(:b_owner, null, 'show'), 'ok', 'a company that was set up by hand can use the steps too');
select isnt(pg_temp.landing(:b_owner), '/setup', 'and is not held in them either');
select is(pg_temp.mark(:b_owner, 'company', 'open') || pg_temp.mark(:b_owner, 'company', 'done'), 'okok', 'its steps can be marked');
select is(pg_temp.mark(:b_owner, null, 'finish'), 'ok', 'and put away with steps left, because it is already at work');

select * from finish();
rollback;
