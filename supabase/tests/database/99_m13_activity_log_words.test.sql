-- The activity log keeps ratings and a customer's words apart (DL-6047, card TC-P22M13-15).
begin;
\ir _fixtures.psql

select plan(15);

create function pg_temp.lines(p_user uuid, p_type text) returns setof public.activity_log language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  return query select * from public.activity_log_page(p_record_type => p_type);
  perform set_config('role', 'none', true);
end;
$$;
create function pg_temp.setting(p_how text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  update public.tenant_settings set rating_visibility = p_how where tenant_id = 'd1000000-0000-4000-8000-000000000000';
end;
$$;
-- A rating that comes in now, and a line that was written before with everything in it.
select id as job from public.jobs j where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent and not exists (select 1 from public.ratings r where r.job_id = j.id) order by id limit 1 \gset
insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at)
values ('d7f00000-0000-4000-8000-000000000001', :tenant_a, :'job', :a_branch_parent, extensions.digest('log words test link', 'sha256'), now() + interval '7 days');
delete from public.rating_viewers where tenant_id = :tenant_a;
insert into public.ratings (id, tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars, comment)
values ('d7f00000-0000-4000-8000-000000000002', :tenant_a, :'job', :a_branch_parent, 'd7f00000-0000-4000-8000-000000000001', 'product_delivery', 1, 2, 'Rude at the door');
select app.log_activity(:tenant_a, 'messaging.rating.created', 'ratings', 'd7f00000-0000-4000-8000-000000000003', :a_branch_parent, null, '{"comment": "Rude before", "driver_stars": 1}');

select is((select jsonb_build_object('c', new_values -> 'comment', 'p', new_values -> 'product_stars', 'd', new_values -> 'driver_stars', 'l', coalesce(new_values -> 'lowest_stars', '"[hidden]"'))
           from public.activity_log where record_type = 'ratings' and record_id = 'd7f00000-0000-4000-8000-000000000002'),
  '{"c": "[hidden]", "p": "[hidden]", "d": "[hidden]", "l": "[hidden]"}'::jsonb, 'a new rating is logged without its stars and words');

select pg_temp.setting('by_named_users');
select ok((select count(*) from pg_temp.lines(:a_manager, 'jobs')) > 0, 'a manager reads the activity log of their location');
select is((select count(*) from pg_temp.lines(:a_manager, 'ratings')), 0::bigint, 'but no line of a rating, when ratings are for named people and they are not named');
select ok((select count(*) from pg_temp.lines(:a_owner, 'ratings')) >= 2, 'the Super Admin reads them');
select set_config('request.jwt.claims', '', true);
insert into public.rating_viewers (tenant_id, staff_id, is_enabled) values (:tenant_a, :a_manager, true);
select ok((select count(*) from pg_temp.lines(:a_manager, 'ratings')) >= 2, 'the manager does as soon as they are named');
select set_config('request.jwt.claims', '', true);
update public.rating_viewers set is_enabled = false where tenant_id = :tenant_a and staff_id = :a_manager;
select is((select count(*) from pg_temp.lines(:a_manager, 'ratings')), 0::bigint, 'and no more once that is taken back');
select pg_temp.setting('by_role');
select is((select count(*) > 0 from pg_temp.lines(:a_manager, 'ratings')),
  (select exists (select 1 from public.role_permissions p join public.staff_profiles s on s.role_id = p.role_id where s.id = :a_manager and p.permission_key = 'messaging.view_ratings')),
  'when ratings go by role, the role decides');
select is((select count(*) from pg_temp.lines(:b_owner, 'ratings') where tenant_id = :tenant_a), 0::bigint, 'another company reads none');
-- Without the page: the table itself.
select pg_temp.setting('by_named_users');
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*) from public.activity_log where record_type = 'ratings'), 0::bigint, 'the same when the table is read directly');
reset role;
select set_config('request.jwt.claims', '', true);

-- Every column that is taken away with a person's details is also kept out of the log, except the reasons that DL-052
-- writes out (why a flag, an address or a note was taken away).
create function pg_temp.shown(p_table text, p_columns text) returns text language sql as $$
  select string_agg(c, ' ' order by c) from regexp_split_to_table(p_columns, ' ') c
  where exists (select 1 from pg_trigger t where t.tgrelid = ('public.' || p_table)::regclass and t.tgfoid = 'app.tg_activity_log()'::regprocedure
                  and not c = any (string_to_array(coalesce((string_to_array(encode(t.tgargs, 'escape'), '\000'))[2], ''), ','))) $$;
select is(pg_temp.shown('jobs', 'needs_text requested_window defer_reason_text defer_offer verification_note proof_note cancel_reason_text location_link redo_reason'), null, 'an order''s words');
select is(pg_temp.shown('job_custom_values', 'value_text value_number value_date delete_reason'), null, 'the company''s own fields');
select is(pg_temp.shown('offline_conflicts', 'overwritten_value winning_value'), null, 'what a phone sent late');
select is(concat(pg_temp.shown('leads', 'mobile name area_text pin_code notes closed_reason'), pg_temp.shown('lead_calls', 'reason note'), pg_temp.shown('follow_up_items', 'note')), '', 'leads and calls');
select is(concat(pg_temp.shown('complaints', 'description resolution_note'), pg_temp.shown('referrals', 'cancel_reason'), pg_temp.shown('compensations', 'decline_reason'),
  pg_temp.shown('free_delivery_entitlements', 'reason removed_reason')), '', 'complaints and what was given');
select is(concat(pg_temp.shown('recurring_plans', 'needs_text approval_note end_reason declined_reason_text'), pg_temp.shown('recurring_plan_calls', 'reason_text'), pg_temp.shown('recurring_plan_changes', 'reason'),
  pg_temp.shown('recurring_plan_dates', 'reason'), pg_temp.shown('next_step_answers', 'declined_reason_text')), '', 'recurring orders and answers');

select * from finish();
rollback;
