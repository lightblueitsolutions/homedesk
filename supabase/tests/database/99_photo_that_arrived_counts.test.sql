-- Only a photo whose picture arrived is a proof or a verification photo (DL-6217).
begin;
\ir _fixtures.psql
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

select plan(15);

-- As the server's door calls it for this person.
create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare
  v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.order_in(p_ws uuid, p_number text, p_tag text) returns uuid
language sql as $$
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                           needs_text, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_number,
          'd1d00000-0000-4000-8000-000000000001', 'phone', current_date, 'One box',
          (select s.id from public.workspace_stages s where s.workspace_id = p_ws and s.tag = p_tag),
          'd1c00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000001')
  returning id
$$;
-- The record of a file, as the phone makes it before it sends the picture; the picture follows or not.
create function pg_temp.record(p_job uuid, p_purpose text, p_name text) returns uuid
language sql as $$
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes)
  select j.tenant_id, j.customer_id, j.id, p_purpose, j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/' || p_name,
         p_name, 'image/jpeg', 1000
  from public.jobs j where j.id = p_job returning id
$$;
create function pg_temp.arrives(p_file uuid) returns void language sql as $$
  insert into storage.objects (bucket_id, name, metadata)
  select 'attachments', a.storage_path, jsonb_build_object('size', a.size_bytes) from public.attachments a where a.id = p_file
$$;
create function pg_temp.has_blocker(p_job uuid, p_key text) returns boolean language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  return p_key = any (app.job_completion_blockers(p_job));
end;
$$;

-- ---------------------------------------------------------------- proof of delivery
create temp table o as select pg_temp.order_in(:ws_pd, 'PD-880001', 'new') as id;
grant select on o to authenticated;
update public.workspaces set proof_of_delivery = 'photo' where id = :ws_pd;
update public.jobs set driver_staff_id = (select id from public.staff_profiles where user_id = :a_field1), proof_note = null
where id = (select id from o);

select ok(pg_temp.has_blocker((select id from o), 'proof_needed'), 'no photo: the proof is missing');
create temp table f as select pg_temp.record((select id from o), 'proof_of_delivery', 'p1.jpg') as one, null::uuid as two;
grant select on f to authenticated;
select ok(pg_temp.has_blocker((select id from o), 'proof_needed'), 'a photo that is only announced is no proof');
select is(pg_temp.read_as(:a_field1, 'select string_agg(x ->> ''has_arrived'', '','') from o, jsonb_array_elements(public.field_job(o.id) -> ''files'') x'),
  'false', 'the phone is told that it has not arrived');
select is(pg_temp.read_as(:a_owner, 'select (public.job_extras(o.id, false) -> ''arriving_files'' ? f.one::text)::text from o, f'), 'true',
  'and so is the order page');
insert into storage.objects (bucket_id, name, metadata)
select 'attachments', a.storage_path, '{"size": 400}' from public.attachments a where a.id = (select one from f);
select ok(pg_temp.has_blocker((select id from o), 'proof_needed'), 'half a picture is no proof either');
update storage.objects set metadata = '{"size": 1000}' where name like '%/p1.jpg';
select ok(not pg_temp.has_blocker((select id from o), 'proof_needed'), 'once the picture is there, it is');
select is(pg_temp.read_as(:a_owner, 'select public.job_extras(o.id, false) ->> ''arriving_files'' from o'), '[]', 'nothing is on its way any more');

update public.workspaces set proof_of_delivery = 'photo_or_note' where id = :ws_pd;
delete from f; insert into f select (select a.id from public.attachments a where a.job_id = (select id from o)), null;
update storage.objects set metadata = '{"size": 400}' where name like '%/p1.jpg';
update public.jobs set proof_note = 'Handed to the customer' where id = (select id from o);
select ok(not pg_temp.has_blocker((select id from o), 'proof_needed'), 'where a note is enough, nobody waits for the picture');

-- A finished order stands on a picture that is there: one that never came does not replace it.
update storage.objects set metadata = '{"size": 1000}' where name like '%/p1.jpg';
update public.workspaces set proof_of_delivery = 'photo' where id = :ws_pd;
update public.jobs set completed_at = now(), completed_by = :a_owner,
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'completed') where id = (select id from o);
update f set two = pg_temp.record((select id from o), 'proof_of_delivery', 'p2.jpg');
create function pg_temp.remove(p_user uuid, p_file uuid) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform app.remove_job_file(p_file, 'Blurred');
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;
select is(pg_temp.remove(:a_owner, (select one from f)), 'photo_last_needed', 'the picture stays while its replacement has not arrived');
select is(pg_temp.remove(:a_owner, (select two from f)), 'ok', 'the one that never came can be taken off');

-- ---------------------------------------------------------------- verification
update public.workspaces set is_verification_required = true where id = :ws_ls;
create temp table v as select pg_temp.order_in(:ws_ls, 'LS-880001', 'verification') as id;
create temp table w as select pg_temp.record((select id from v), 'verification_photo', 'v1.jpg') as one;
grant select on v, w to authenticated;
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, true)', (select id from v))), 'photo_required',
  'nobody approves a photo that has not arrived');
select is((select verification_decision from public.jobs where id = (select id from v)), null, 'and nothing is written');
select pg_temp.arrives((select one from w));
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, true)', (select id from v))), 'ok', 'with the picture it is approved');
select is((select verification_decision from public.jobs where id = (select id from v)), 'approved', 'the decision is kept');
select is(pg_temp.remove(:a_owner, (select one from w)), 'photo_last_needed', 'and the picture it stands on stays');

select * from finish();
rollback;
