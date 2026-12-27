-- The background jobs and the separation of two companies (M13). Both companies have the same orders,
-- plans, documents and points; every job runs at once and again later in the year. No row a job
-- writes may name anything of the other company, and nobody is told about the other company's work.
-- The list of jobs comes from the database: a new one is walked without a change here.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(6);

-- Work for every job: things that have waited, run out or are due, the same in both companies.
set local session_replication_role = replica;
update public.jobs j set created_at = now() - interval '3 days', stage_changed_at = now() - interval '3 days' from world w where w.name in ('job_lead', 'job_ready', 'job_road') and j.id = w.val::uuid;
update public.recurring_plans p set next_on = app.tenant_today(p.tenant_id), days_ahead = 0 from world w where w.name = 'plan_active' and p.id = w.val::uuid;
update public.staff_documents d set expires_on = app.tenant_today(d.tenant_id) + 7 from world w where w.name = 'doc_there' and d.id = w.val::uuid;
update public.customer_memberships m set starts_on = app.tenant_today(m.tenant_id) - 90, ends_on = app.tenant_today(m.tenant_id) - 1 from world w where w.name = 'member' and m.id = w.val::uuid;
update public.complaints set status = 'open', created_at = now() - interval '30 days' where closed_at is null;
update public.leads set next_call_at = now() - interval '20 minutes', status = 'follow_up' where status in ('new', 'follow_up');
insert into public.vip_settings (tenant_id, auto_vip_sales_amount) select id, 100 from public.tenants on conflict (tenant_id) do update set auto_vip_sales_amount = 100;
update public.tenant_settings set is_auto_close_on = true, is_morning_briefing_on = true, is_push_notifications_on = true;
update public.loyalty_settings set expiry_months = 1;
set local session_replication_role = origin;
select pg_temp.take_ids();
delete from wrote;
-- Nobody is signed in when a job runs.
select set_config('request.jwt.claims', '', true);

create temp table jobs_run (f text, at timestamptz, problem text);
do $$
declare
  r record;
  v_at timestamptz;
begin
  for v_at in select now() + d from unnest(array[interval '0', '1 hour', '1 day 3 hours', '8 days', '32 days', '100 days', '400 days']) d loop
    for r in select p.proname, p.proargnames from pg_proc p where p.pronamespace = 'app'::regnamespace and (p.proname like 'run\_%' or p.proname = 'sms_sweep_stuck') and p.prokind = 'f' order by p.proname = 'run_every_minute' desc, p.proname loop
      begin
        execute format('select app.%I(%s)', r.proname, case when 'p_now' = any (coalesce(r.proargnames, '{}')) then format('p_now => %L', v_at) else '' end);
        insert into jobs_run values (r.proname, v_at, null);
      exception when others then insert into jobs_run values (r.proname, v_at, sqlerrm);
      end;
    end loop;
  end loop;
end;
$$;
select is((select string_agg(distinct f || ': ' || problem, '; ') from jobs_run where problem is not null), null, 'every background job runs to its end');
select is((select string_agg(distinct x[1], ', ') from cron.job c, regexp_matches(c.command, 'app\.([a-z_]+)\(') x where not exists (select 1 from jobs_run r where r.f = x[1])), null, 'and every job on the clock of the database is one of them');
select is((select string_agg(t, ', ' order by t) from unnest(array['complaints', 'customers', 'delay_alerts_sent', 'incentive_lines', 'job_stage_history', 'jobs', 'money_reminders_sent', 'membership_entries', 'notifications', 'staff_documents']) u(t)
           where not exists (select 1 from wrote w where w.t = u.t and w.tenant = :tenant_a)), null, 'there was work for them in the first company');
select is((select string_agg(t, ', ' order by t) from unnest(array['complaints', 'customers', 'delay_alerts_sent', 'job_stage_history', 'jobs', 'money_reminders_sent', 'membership_entries', 'notifications', 'staff_documents']) u(t)
           where not exists (select 1 from wrote w where w.t = u.t and w.tenant = :tenant_b)), null, 'and in the second');
select is((select string_agg(distinct w.t || ' of ' || left(w.tenant::text, 2) || ': ' || pg_temp.others_in(w.tenant, w.new_row), e'\n') from wrote w where w.tenant is not null and pg_temp.others_in(w.tenant, w.new_row) is not null), null, 'no row they wrote names anything of the other company');
select is((select count(*)::int from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id where s.tenant_id <> n.tenant_id), 0, 'every alert went to somebody of its own company');

select * from finish();
rollback;
