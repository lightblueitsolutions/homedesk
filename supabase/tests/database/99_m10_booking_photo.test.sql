-- M10: a customer adds photos to a request on the public booking page (Phase 3 section 9.1, DL-6420,
-- card TC-P22M10-02). A door for strangers: who may use it, how much, what is kept and what is deleted.
begin;
\ir _fixtures.psql

select no_plan();
-- The public page has nobody signed in.
select set_config('request.jwt.claims', '', true);

create temp table k as
select l.id as link_id, 'fixture-link-' || substr(md5(l.tenant_id::text), 1, 12) as code, l.branch_id, l.workspace_ids[1] as ws_id, l.tenant_id
from public.booking_links l where l.tenant_id = :tenant_a;
update public.tenant_settings set is_booking_link_on = true where tenant_id = :tenant_a;
update public.booking_links set is_on = true, daily_limit_per_mobile = 20 where id = (select link_id from k);
update public.workspaces set is_pending_leads_on = false where id = (select ws_id from k);
insert into public.sms_templates (event_key, language, dlt_template_id, body)
values ('otp_booking', 'en', '1107000000000000009', 'Your code to book is {#var#}. Valid 10 minutes. -HomeDesk');
delete from public.branch_pincodes where branch_id = (select branch_id from k);

create function pg_temp.sign_in(p_mobile text) returns text language plpgsql as $$
declare v jsonb; v_code text := (select code from k);
begin
  v := public.booking_send_code(v_code, '203.0.113.5', p_mobile, gen_random_uuid());
  perform public.booking_verify(v_code, '203.0.113.5', (v ->> 'otp_id')::uuid, substring(v ->> 'text' from '([0-9]{6})'));
  perform set_config('app.otp_verified_in_tx', '', true);
  return public.booking_open_session(v_code, '203.0.113.5', (v ->> 'otp_id')::uuid) ->> 'token';
end;
$$;
create function pg_temp.book(p_token text, p_key uuid) returns text language sql as $$
  select public.booking_submit(p_token, '203.0.113.5', jsonb_build_object('request_key', p_key, 'workspace_id', (select ws_id from k),
    'requested_on', app.tenant_today((select tenant_id from k)) + 1, 'name', 'Photo Person',
    'new_address', jsonb_build_object('address_text', 'House 5, Main road', 'pin_code', '682001'))) ->> 'job_number' $$;
create function pg_temp.start(p_token text, p_key uuid, p_ip text default '203.0.113.5') returns jsonb
language sql as $$ select public.booking_photo_start(p_token, p_ip::inet, p_key) $$;
-- The file as the server puts it in the store.
create function pg_temp.store(p_path text, p_size integer default 1000) returns void language sql as $$
  insert into storage.objects (bucket_id, name, metadata) values ('attachments', p_path, jsonb_build_object('size', p_size, 'mimetype', 'image/jpeg')) $$;
create function pg_temp.add(p_token text, p_key uuid) returns text language plpgsql as $$
declare v jsonb := pg_temp.start(p_token, p_key);
begin
  if v ->> 'state' <> 'ok' then return v ->> 'state'; end if;
  perform pg_temp.store(v ->> 'path');
  return public.booking_photo_saved(p_token, (v ->> 'id')::uuid, 1000) ->> 'state';
end;
$$;

create temp table s as select pg_temp.sign_in('+919811206401') as a, pg_temp.sign_in('+919811206402') as b,
  gen_random_uuid() as key_a, gen_random_uuid() as key_a2, gen_random_uuid() as key_b;
create temp table j as select pg_temp.book(s.a, s.key_a) as a, pg_temp.book(s.b, s.key_b) as b from s;
select ok((select a is not null and b is not null from j), 'two customers have sent a request');

-- ================================================================ off until the branch says so
select is(public.booking_page((select code from k), '203.0.113.5') ->> 'photos', 'false', 'photos are off until a branch switches them on');
select is((select pg_temp.start(a, key_a) ->> 'state' from s), 'off', 'and the door is closed then');
create function pg_temp.save_link(p_extra jsonb) returns void language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform public.booking_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.90', 'save_link',
    jsonb_build_object('branch_id', (select branch_id from k), 'is_on', true, 'workspace_ids', '[]'::jsonb,
                       'booking_ahead_days', 14, 'daily_limit_per_mobile', 20) || p_extra);
end;
$$;
select lives_ok($$select pg_temp.save_link('{"photos_on": true}')$$, 'the Owner switches them on');
select is((select is_photo_on from public.booking_links where id = (select link_id from k)), true, 'which is saved');
select pg_temp.save_link('{}');
select is((select is_photo_on from public.booking_links where id = (select link_id from k)), true, 'a save that does not name it leaves it');
select pg_temp.login_as(:a_owner);
select is((select b -> 'link' ->> 'photos_on' from jsonb_array_elements(public.booking_settings() -> 'branches') b where b ->> 'id' = (select branch_id::text from k)),
  'true', 'the settings screen reads it');
select set_config('request.jwt.claims', '', true);
select is(public.booking_page((select code from k), '203.0.113.5') ->> 'photos', 'true', 'and the public page');

-- ================================================================ a photo reaches the order
create temp table t as select pg_temp.start(a, key_a) as d from s;
select is((select d ->> 'state' from t), 'ok', 'the customer who sent the request may add a photo');
select ok((select d ->> 'path' ~ ('^' || (select tenant_id from k) || '/customers/' || jo.customer_id || '/jobs/' || jo.id
                                  || '/[0-9a-f-]{36}\.jpg$') from t, public.jobs jo where jo.job_number = (select a from j) and jo.tenant_id = (select tenant_id from k)),
  'it goes to the private folder of that order under a random name');
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 1000) ->> 'state' from s, t), 'failed', 'a photo that never arrived is not written down');
select pg_temp.store(d ->> 'path', 999) from t;
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 1000) ->> 'state' from s, t), 'failed', 'nor one of another size');
update storage.objects set metadata = '{"size": 1000}' where name = (select d ->> 'path' from t);
select is((select public.booking_photo_saved(b, (d ->> 'id')::uuid, 1000) ->> 'state' from s, t), 'invalid', 'another customer cannot finish it');
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 1000) ->> 'state' from s, t), 'ok', 'then it is on the order');
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 1000) ->> 'state' from s, t), 'ok', 'a second answer changes nothing');
create temp table f as select x.* from public.attachments x join public.jobs jo on jo.id = x.job_id where jo.job_number = (select a from j) and jo.tenant_id = (select tenant_id from k);
select is((select count(*)::integer from f), 1, 'there is one file');
select is((select row(purpose, mime_type, size_bytes, created_by)::text from f), row('order_upload', 'image/jpeg', 1000, null::uuid)::text, 'as a file of the order, from nobody of the staff');

-- ================================================================ limits
select is((select pg_temp.start(b, key_a) ->> 'state' from s), 'invalid', 'nobody adds a photo to another person''s request');
select is((select pg_temp.start(a, gen_random_uuid()) ->> 'state' from s), 'invalid', 'nor to a request that is not there');
select is(pg_temp.start('x', (select key_a from s)) ->> 'state', 'expired', 'nor without a session');
-- One that did not arrive gives its place back at once, so the customer can send it again (DL-6424).
create temp table held as select pg_temp.start(a, key_a) as d, n from s, generate_series(1, 2) n;
select is((select string_agg(d ->> 'state', ',') from held), 'ok,ok', 'two more photos are on their way');
select is((select pg_temp.start(a, key_a) ->> 'state' from s), 'limit', 'and hold their places');
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 4194305) ->> 'state' from s, held where n = 1), 'too_big', 'a photo is at most 4 MB');
select is((select public.booking_photo_saved(a, (d ->> 'id')::uuid, 0) ->> 'state' from s, held where n = 1), 'too_big', 'and not empty');
select public.booking_photo_dropped(b, (d ->> 'id')::uuid) from s, held;
select is((select pg_temp.start(a, key_a) ->> 'state' from s), 'limit', 'another customer cannot take a place away');
select is((select string_agg(public.booking_photo_dropped(a, (d ->> 'id')::uuid) ->> 'state', ',') from s, held), 'dropped,dropped', 'a photo that failed gives its place back');
select is((select count(*)::integer from app.p4_storage_removals r, held where r.path = d ->> 'path'), 2, 'what may be left of them in the store is deleted');
select is((select public.booking_photo_dropped(a, (d ->> 'id')::uuid) ->> 'state' from s, t), 'kept', 'the server hears that a photo is on the order');
select is((select count(*)::integer from booking_private.photos p, t where p.id = (d ->> 'id')::uuid), 1, 'a photo that is on the order stays');
select is((select pg_temp.add(a, key_a) from s), 'ok', 'a second photo');
select is((select pg_temp.add(a, key_a) from s), 'ok', 'a third photo');
select is((select pg_temp.add(a, key_a) from s), 'limit', 'a fourth is refused');
do $$ begin for i in 1..40 loop perform app.booking_note('photo', '203.0.113.77', (select link_id from k)); end loop; end $$;
select is((select pg_temp.start(b, key_b, '203.0.113.77') ->> 'state' from s), 'busy', 'one internet address sends at most 40 an hour');
select is((select pg_temp.start(b, key_b) ->> 'state' from s), 'ok', 'another address goes on');
do $$ begin for i in 1..300 loop perform app.booking_note('photo', ('10.0.' || i % 250 || '.1')::inet, (select link_id from k)); end loop; end $$;
select is((select pg_temp.start(b, key_b) ->> 'state' from s), 'busy', 'one link takes at most 300 a day');
delete from booking_private.events where kind = 'photo';
-- Who tries without end does not use up the photos of everybody else.
create function pg_temp.tries(p_token text, p_key uuid) returns text language plpgsql as $$
declare v jsonb; v_ok integer := 0;
begin
  for i in 1..20 loop
    v := pg_temp.start(p_token, p_key, '10.9.' || i || '.1');
    if v ->> 'state' = 'ok' then
      v_ok := v_ok + 1;
      perform public.booking_photo_dropped(p_token, (v ->> 'id')::uuid);
    end if;
  end loop;
  return v_ok || ' ' || (v ->> 'state');
end;
$$;
savepoint tries;
update booking_private.sessions set photo_tries = 0;
select is((select pg_temp.tries(b, key_b) from s), '12 busy', 'one customer tries at most 12 times in one visit');
rollback to tries;

-- ================================================================ the desk sees it
create function pg_temp.files(p_user uuid, p_job text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.order_uploads((select id from public.jobs where job_number = p_job limit 1));
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
grant select on j to authenticated;
select is(jsonb_array_length(pg_temp.files(:a_owner, (select a from j)) -> 'files'), 3, 'the order page shows them');
select is(pg_temp.files(:a_owner, (select a from j)) ->> 'can_add', 'false', 'also where the work asks for no files, and then none is added there');
update public.workspace_upload_rules set is_on = true where workspace_id = (select ws_id from k);
select is(pg_temp.files(:a_owner, (select a from j)) ->> 'can_add', 'true', 'where it does, the staff add theirs beside them');
select is(jsonb_array_length(pg_temp.files(:a_owner, (select a from j)) -> 'files'), 3, 'with the same photos');
update public.workspace_upload_rules set is_on = false where workspace_id = (select ws_id from k);
select is(pg_temp.files(:a_owner, (select b from j)) ->> 'is_on', 'false', 'an order without files is as before');
select is(pg_temp.files(:b_owner, (select a from j)), null, 'another company sees nothing');

-- ================================================================ a refused request takes its photos along
create function pg_temp.kept(p_job text) returns text language sql as $$
  select count(*) filter (where a.erased_at is null) || ' kept, ' || count(r.id) || ' to delete'
  from public.jobs jo join public.attachments a on a.job_id = jo.id left join public.file_removals r on r.attachment_id = a.id
  where jo.job_number = p_job and jo.tenant_id = (select tenant_id from k) $$;
insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
select jo.tenant_id, jo.customer_id, jo.id, 'order_upload', jo.tenant_id || '/customers/' || jo.customer_id || '/jobs/' || jo.id || '/' || gen_random_uuid() || '.jpg', 'staff.jpg', 'image/jpeg', 5, :a_reception
from public.jobs jo where jo.job_number = (select a from j) and jo.tenant_id = (select tenant_id from k);
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled' where job_number = (select a from j) and tenant_id = (select tenant_id from k);
select is(pg_temp.kept((select a from j)), '1 kept, 3 to delete', 'cancelled before any work: the customer''s photos go, a file of the staff stays');
select is((select pg_temp.start(a, key_a) ->> 'state' from s), 'invalid', 'and no photo can follow');

select is((select pg_temp.add(b, key_b) from s), 'ok', 'the other customer adds a photo');
update public.jobs set stage_id = (select s2.id from public.workspace_stages s2 where s2.workspace_id = (select ws_id from k) and s2.tag is distinct from 'new' and s2.tag is distinct from 'completed' and s2.tag is distinct from 'cancelled' order by s2.sort_order limit 1)
where job_number = (select b from j) and tenant_id = (select tenant_id from k);
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled' where job_number = (select b from j) and tenant_id = (select tenant_id from k);
select is(pg_temp.kept((select b from j)), '1 kept, 0 to delete', 'an order that was already worked on keeps its photos like its other files');

update public.workspaces set is_pending_leads_on = true where id = (select ws_id from k);
create temp table l as select pg_temp.book(s.a, s.key_a2) as n from s;
select is((select pg_temp.add(a, key_a2) from s), 'ok', 'a request that waits as a lead takes a photo too');
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled' where job_number = (select n from l) and tenant_id = (select tenant_id from k);
select is(pg_temp.kept((select n from l)), '0 kept, 1 to delete', 'a lead that is refused loses it');

-- ================================================================ what was never finished
insert into booking_private.photos (tenant_id, job_id, storage_path, size_bytes, created_at)
select jo.tenant_id, jo.id, jo.tenant_id || '/lost/' || n || '.jpg', 10, now() - n * interval '50 minutes'
from public.jobs jo, generate_series(1, 2) n where jo.job_number = (select b from j) and jo.tenant_id = (select tenant_id from k);
select app.run_booking_cleanup();
select is((select string_agg(split_part(path, '/', 3), ',') from app.p4_storage_removals where path like '%/lost/%'), '2.jpg', 'a photo that was never finished is deleted after an hour');
select is((select count(*)::integer from booking_private.photos where storage_path like '%/lost/%'), 1, 'and one on its way is left alone');

-- ================================================================ rights
select ok(not has_function_privilege('anon', f, 'execute') and not has_function_privilege('authenticated', f, 'execute'), f || ' is for the server only')
from unnest(array['public.booking_photo_start(text, inet, uuid)', 'public.booking_photo_saved(text, uuid, integer)', 'public.booking_photo_dropped(text, uuid)']) f;
select ok(not has_table_privilege(r, 'booking_private.photos', 'select'), r || ' cannot read the waiting list') from unnest(array['anon', 'authenticated']) r;

-- ================================================================ the staff's own files (DL-6424)
create temp table own as select jo.* from public.jobs jo where jo.job_number = (select b from j) and jo.tenant_id = (select tenant_id from k);
select ok((select count(*) from public.attachments x join own on own.id = x.job_id where x.purpose = 'order_upload' and x.erased_at is null) > 0, 'the order has photos of the customer');
select is((select app.order_upload_count(tenant_id, id) from own), 0, 'they are not the file the staff must add');
update public.jobs set cancelled_at = null, cancel_reason = null, completed_at = null where id = (select id from own);
update public.workspace_upload_rules set is_on = true, is_mandatory = true, max_files = 1, required_before_stage_id = null where workspace_id = (select ws_id from k);
select is((select string_agg(x ->> 'from_customer', ',') from jsonb_array_elements(pg_temp.files(:a_owner, (select b from j)) -> 'files') x), 'true', 'the order page knows which is which');
create function pg_temp.as_owner(p_sql text) returns text language plpgsql as $$
declare v_hint text; v_err text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  execute p_sql;
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_err = message_text;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(nullif(v_hint, ''), v_err);
end;
$$;
select is((select pg_temp.as_owner(format('select app.add_order_upload(%L, %L, ''bill.jpg'', ''image/jpeg'', 1000)', id, tenant_id || '/customers/' || customer_id || '/jobs/' || id || '/' || n || '0000000-0000-4000-8000-000000000001.jpg')) from own, generate_series(1, 1) n),
  'ok', 'and it takes no place of the staff');
select is((select pg_temp.as_owner(format('select app.add_order_upload(%L, %L, ''bill.jpg'', ''image/jpeg'', 1000)', id, tenant_id || '/customers/' || customer_id || '/jobs/' || id || '/20000000-0000-4000-8000-000000000001.jpg')) from own),
  'upload_limit', 'whose own limit holds');
select pg_temp.store(tenant_id || '/customers/' || customer_id || '/jobs/' || id || '/10000000-0000-4000-8000-000000000001.jpg') from own;
alter table public.jobs disable trigger user;
update public.jobs set completed_at = now() where id = (select id from own);
alter table public.jobs enable trigger user;
select is(pg_temp.files(:a_owner, (select b from j)) ->> 'is_locked', 'true', 'the work is done and keeps the file it needs');
select is((select pg_temp.as_owner(format('select app.remove_order_upload(%L, ''Not needed'')', x.id)) from public.attachments x join own on own.id = x.job_id where x.created_by is not null and x.deleted_at is null and x.erased_at is null),
  'upload_last_needed', 'which nobody removes');
select is((select pg_temp.as_owner(format('select app.remove_order_upload(%L, ''Wrong photo'')', x.id)) from public.attachments x join own on own.id = x.job_id where x.created_by is null and x.deleted_at is null and x.erased_at is null),
  'ok', 'a photo of the customer can be removed');

-- ================================================================ the company leaves
select lives_ok($$select app.p4_remove_tenant_data((select tenant_id from k))$$, 'a company with photos from customers can be removed');
select is((select count(*)::integer from booking_private.photos where tenant_id = (select tenant_id from k)), 0, 'and nothing of them stays');

select * from finish();
rollback;
