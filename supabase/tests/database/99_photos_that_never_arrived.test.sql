-- A photo whose sending broke off must not keep one of the order's five places for ever (DL-6216).
begin;
\ir _fixtures.psql

select plan(9);

-- Records one photo through the server's door, as the order page does.
create function pg_temp.add(p_user uuid, p_job uuid, p_name text) returns text
language plpgsql as $$
declare
  v_hint text; v_state text; v_job public.jobs; v_session uuid;
begin
  select * into v_job from public.jobs where id = p_job;
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform public.jobs_action(v_session, '198.51.100.62'::inet, 'add_job_attachment', jsonb_build_object(
    'job_id', p_job, 'purpose', 'job_photo', 'file_name', p_name, 'mime_type', 'image/jpeg', 'size_bytes', 1000,
    'storage_path', v_job.tenant_id || '/customers/' || v_job.customer_id || '/jobs/' || p_job || '/' || p_name));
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

create temp table o as
select j.id from public.jobs j
where j.tenant_id = :tenant_a and j.completed_at is null and j.cancelled_at is null
  and not exists (select 1 from public.attachments a where a.job_id = j.id)
order by j.created_at limit 1;
grant select on o to authenticated;

select is((select string_agg(pg_temp.add(:a_owner, o.id, 'photo' || n || '.jpg'), ' ' order by n) from o, generate_series(1, 5) n),
  'ok ok ok ok ok', 'five photos are recorded');
select is(pg_temp.add(:a_owner, (select id from o), 'six.jpg'), 'photo_limit',
  'a sixth is refused while the five may still be on their way');

select is(pg_temp.read_as(:a_owner, 'select public.job_extras(o.id, false) ->> ''broken_files'' from o'), '[]',
  'none of them is called broken yet, so nobody removes a photo that is about to arrive');

alter table public.attachments disable trigger user; -- time passes
update public.attachments set created_at = now() - interval '11 minutes' where job_id = (select id from o);
alter table public.attachments enable trigger user;
insert into storage.objects (bucket_id, name, metadata)
select 'attachments', a.storage_path, '{"size": 1000}' from public.attachments a
where a.job_id = (select id from o) and a.file_name in ('photo1.jpg', 'photo2.jpg');
select is((select string_agg(pg_temp.add(:a_owner, o.id, 'again' || n || '.jpg'), ' ' order by n) from o, generate_series(1, 4) n),
  'ok ok ok photo_limit', 'three never arrived: three can be sent again, and not one more');

insert into storage.objects (bucket_id, name, metadata)
select 'attachments', a.storage_path, '{"size": 1000}' from public.attachments a
where a.job_id = (select id from o) and a.file_name like 'again%';
alter table public.attachments disable trigger user; -- time passes
update public.attachments set created_at = now() - interval '1 day' where job_id = (select id from o);
alter table public.attachments enable trigger user;
select is(pg_temp.add(:a_owner, (select id from o), 'late.jpg'), 'photo_limit', 'five photos that arrived count for ever');

select is(pg_temp.read_as(:a_owner,
    'select string_agg(a.file_name, '' '' order by a.file_name) from o, public.attachments a
     where a.job_id = o.id and public.job_extras(o.id, false) -> ''broken_files'' ? a.id::text'),
  'photo3.jpg photo4.jpg photo5.jpg', 'the order page is told which photos never arrived');
update public.jobs set driver_staff_id = (select id from public.staff_profiles where user_id = :a_field1) where id = (select id from o);
select is(pg_temp.read_as(:a_field1,
    'select count(*) filter (where not (f ->> ''is_lost'')::boolean) || '' of '' || count(*) from o, jsonb_array_elements(public.field_job(o.id) -> ''files'') f'),
  '5 of 8', 'and so is the phone');
update storage.objects set metadata = '{"size": 999}' where name like '%/photo1.jpg';
select is(pg_temp.read_as(:a_owner,
    'select jsonb_array_length(public.job_extras(o.id, false) -> ''broken_files'')::text from o'), '4',
  'a picture that arrived in part is no picture');
select is((select count(*) from public.attachments where job_id = (select id from o) and deleted_at is not null), 0::bigint,
  'no photo was removed for it');

select * from finish();
rollback;
