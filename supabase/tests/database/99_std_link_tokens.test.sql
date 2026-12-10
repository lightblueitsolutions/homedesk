-- Standard v4.1 step 11 (section 1.6): public link codes. Decisions DL-2500 to DL-2506;
-- cards TC-P9M11-01 and TC-P9M11-02.
-- Covers: tracking and rating links made from 32 random bytes; links sent before the change (32
-- characters) still open until they expire; the booking link code is stored only as a hash, shown
-- once when made, never in the settings read, the activity log or to signed-in users; a new code
-- stops the old one; first save makes the link and shows its code once; two companies; a paused
-- company's tracking, rating and booking links answer not_found.
begin;
\ir _fixtures.psql

select plan(35);

create temp table ta as select :tenant_a::uuid as id;
grant select on ta to authenticated;

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- The company's booking door as the server calls it: the answer's data, or the refusal key.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v jsonb;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  v := public.booking_action(pg_temp.sid(), '198.51.100.91'::inet, p_action, p_args) -> 'data';
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
end;
$$;

-- The Super admin's door, as the server calls it.
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb default '{}') returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  reset role;
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  v := public.platform_tenant_action(pg_temp.sid(), '10.1.1.1', p_action, p_tenant, p_values);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- A value as a signed-in user ('error <state>' when refused).
create function pg_temp.val_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    v := 'error ' || sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create function pg_temp.fixture_code(p_tenant uuid) returns text language sql as $$
  select 'fixture-link-' || substr(md5(p_tenant::text), 1, 12) $$;

-- ---------------------------------------------------------------------------
-- 1. Tracking and rating links: 32 random bytes; old 32-character links still open.
-- ---------------------------------------------------------------------------

select ok(pg_get_functiondef('app.field_issue_tracking_link(uuid)'::regprocedure) ~ 'gen_random_bytes\(32\)'
          and pg_get_functiondef('app.field_issue_tracking_link(uuid)'::regprocedure) !~ 'gen_random_bytes\(24\)',
          'tracking link codes are made from 32 random bytes');
select ok(pg_get_functiondef('app.msg_issue_rating_link(public.jobs)'::regprocedure) ~ 'gen_random_bytes\(32\)'
          and pg_get_functiondef('app.msg_issue_rating_link(public.jobs)'::regprocedure) !~ 'gen_random_bytes\(24\)',
          'rating link codes are made from 32 random bytes');
select ok(pg_get_functiondef('app.booking_new_code()'::regprocedure) ~ 'gen_random_bytes\(32\)',
          'booking link codes are made from 32 random bytes');

-- A link sent before the change: a 32-character code (24 bytes), only its hash kept.
create temp table j as
select j.id, j.branch_id from public.jobs j where j.tenant_id = :tenant_a and j.cancelled_at is null
order by j.created_at limit 1;
create temp table old_codes as
select rtrim(translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_'), '=') as track,
       rtrim(translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_'), '=') as rate;
insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, j.id, j.branch_id, extensions.digest(o.track, 'sha256'), now() + interval '12 hours' from j, old_codes o;
insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, j.id, j.branch_id, extensions.digest(o.rate, 'sha256'), now() + interval '7 days' from j, old_codes o;

select is(length((select track from old_codes)), 32, 'an old code has 32 characters');
select isnt(public.tracking_page((select track from old_codes), '203.0.113.60') ->> 'state', 'not_found',
            'a tracking link sent before the change still opens');
select isnt(public.rating_page((select rate from old_codes)) ->> 'state', 'not_found',
            'a rating link sent before the change still opens');
-- And once it has expired it stops, as before.
update public.tracking_links set expires_at = now() - interval '1 minute'
where token_hash = extensions.digest((select track from old_codes), 'sha256');
select isnt(public.tracking_page((select track from old_codes), '203.0.113.60') ->> 'state', 'open',
            'an old tracking link that has expired no longer shows the order');
update public.tracking_links set expires_at = now() + interval '12 hours'
where token_hash = extensions.digest((select track from old_codes), 'sha256');

-- ---------------------------------------------------------------------------
-- 2. Booking link: hash only.
-- ---------------------------------------------------------------------------

select hasnt_column('public', 'booking_links', 'link_code', 'the readable booking link code is gone');
select col_type_is('public', 'booking_links', 'link_code_hash', 'bytea', 'the code''s SHA-256 hash is kept');
select col_not_null('public', 'booking_links', 'link_code_hash', 'every link has a hash');
select ok(not has_column_privilege('authenticated', 'public.booking_links', 'link_code_hash', 'select'),
          'signed-in users cannot read the hash');
select is(pg_temp.val_as(:a_owner, 'select l::text from public.booking_links l limit 1'), 'error 42501',
          'a signed-in select * is refused (only named columns, the hash never)');
select is(pg_temp.val_as(:a_owner, 'select count(is_on)::text from public.booking_links'), '1',
          'the other columns of their own branch''s link stay readable');

-- The fixture link (made with its hash, like a link from before the change) still opens.
select isnt(public.booking_page(pg_temp.fixture_code(:tenant_a), '203.0.113.61') ->> 'state', 'not_found',
            'a booking link shared before the change keeps working');

-- The settings read never carries a code.
select ok(not (pg_temp.val_as(:a_owner, 'select public.booking_settings()::text') ~ '"link_code"'),
          'the settings page read has no link code');

-- Make a new link: the code comes back once, 43 characters, only its hash is stored.
create temp table n1 as
select pg_temp.door(:a_owner, 'new_code', jsonb_build_object('branch_id',
       (select branch_id from public.booking_links where tenant_id = :tenant_a))) as d;
select ok((select d ->> 'link_code' from n1) ~ '^[A-Za-z0-9_-]{43}$', 'a new link code: 43 characters (32 random bytes)');
select is((select l.link_code_hash from public.booking_links l where l.tenant_id = :tenant_a),
          extensions.digest((select d ->> 'link_code' from n1), 'sha256'), 'only its SHA-256 hash is stored');
select ok((select code_made_at from public.booking_links where tenant_id = :tenant_a) is not null, 'the time it was made is kept');
select is(public.booking_page(pg_temp.fixture_code(:tenant_a), '203.0.113.62') ->> 'state', 'not_found',
          'the old code stops working at once');
select isnt(public.booking_page((select d ->> 'link_code' from n1), '203.0.113.62') ->> 'state', 'not_found',
            'the new code opens the page');
select ok(not exists (select 1 from public.activity_log a where a.tenant_id = :tenant_a and a.record_type = 'booking_links'
                      and (a.new_values::text ~ (select d ->> 'link_code' from n1)
                           or a.new_values ->> 'link_code_hash' is distinct from '[hidden]')),
          'the activity log hides the hash and never holds the code');

-- Saving settings afterwards does not show the code again.
select is(pg_temp.door(:a_owner, 'save_link', jsonb_build_object('branch_id',
          (select branch_id from public.booking_links where tenant_id = :tenant_a), 'is_on', true, 'workspace_ids', '[]'::jsonb,
          'booking_ahead_days', 14, 'daily_limit_per_mobile', 3)) -> 'link_code', 'null'::jsonb,
          'saving an existing link never returns its code');

-- A branch with no link yet: the first save makes one and shows its code this once.
create temp table n2 as
select pg_temp.door(:a_owner, 'save_link', jsonb_build_object('branch_id', :a_branch_child::uuid, 'is_on', false,
       'workspace_ids', '[]'::jsonb, 'booking_ahead_days', 14, 'daily_limit_per_mobile', 3)) as d;
select ok((select d ->> 'link_code' from n2) ~ '^[A-Za-z0-9_-]{43}$', 'the first save makes the link and shows its code once');
select is((select l.link_code_hash from public.booking_links l where l.tenant_id = :tenant_a and l.branch_id = :a_branch_child),
          extensions.digest((select d ->> 'link_code' from n2), 'sha256'), 'and stores only its hash');
select is(pg_temp.door(:a_owner, 'save_link', jsonb_build_object('branch_id', :a_branch_child::uuid, 'is_on', false,
          'workspace_ids', '[]'::jsonb, 'booking_ahead_days', 14, 'daily_limit_per_mobile', 3)) -> 'link_code', 'null'::jsonb,
          'the second save does not show it again');

-- Two companies.
select is(pg_temp.door(:b_owner, 'new_code', jsonb_build_object('branch_id', :a_branch_parent::uuid)) ->> 'refused',
          'branch_invalid', 'company B cannot make a new code for company A''s branch');
select isnt(public.booking_page(pg_temp.fixture_code(:tenant_b), '203.0.113.63') ->> 'state', 'not_found',
            'company B''s own link keeps working, untouched by company A''s new code');

-- ---------------------------------------------------------------------------
-- 3. A paused company: every public link answers not_found.
-- ---------------------------------------------------------------------------

-- New-length tracking and rating codes, made the way the issuers make them, on another job (one
-- live tracking link per job).
create temp table j2 as
select j.id, j.branch_id from public.jobs j where j.tenant_id = :tenant_a and j.cancelled_at is null
  and j.id <> (select id from j) order by j.created_at limit 1;
create temp table new_codes as
select rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=') as track,
       rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=') as rate;
insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, j2.id, j2.branch_id, extensions.digest(c.track, 'sha256'), now() + interval '12 hours' from j2, new_codes c;
insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
select :tenant_a, j2.id, j2.branch_id, extensions.digest(c.rate, 'sha256'), now() + interval '7 days' from j2, new_codes c;
select isnt(public.tracking_page((select track from new_codes), '203.0.113.65') ->> 'state', 'not_found',
            'a 43-character tracking link opens');
select isnt(public.rating_page((select rate from new_codes)) ->> 'state', 'not_found', 'a 43-character rating link opens');

select is(pg_temp.act('set_state', :tenant_a, '{"status": "suspended", "reason": "Not paid"}') ->> 'outcome', 'ok',
          'company A is suspended');
select is(public.booking_page((select d ->> 'link_code' from n1), '203.0.113.64') ->> 'state', 'not_found',
          'its booking link answers not_found');
select is(public.tracking_page((select track from old_codes), '203.0.113.64') ->> 'state', 'not_found',
          'its tracking link answers not_found');
select is(public.rating_page((select rate from old_codes)) ->> 'state', 'not_found',
          'its rating link answers not_found');
select is(public.tracking_page((select track from new_codes), '203.0.113.64') ->> 'state', 'not_found',
          'a new-length tracking link answers not_found too');
select is(public.rating_page((select rate from new_codes)) ->> 'state', 'not_found',
          'and a new-length rating link');

select * from finish();
rollback;
