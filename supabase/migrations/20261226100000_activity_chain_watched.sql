-- The activity log seal goes to work (standard 6.1 §10.2, DL-3506). Its two jobs are watched like
-- every other job, and a company whose log fails the daily check is reported at once (DL-5220).
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

-- The fingerprint covers every stored column. ai_app (which AI app acted, standard 6.1 §22) came to
-- the log after the seal was written; a test now fails when a new column is left out (DL-5242).
-- A column added LATER must not change the fingerprint of rows that are already sealed. Add it as
--   || case when l.new_column is null then '[]'::jsonb else jsonb_build_array('new_column', l.new_column) end
-- after the list, never inside it: rows from before it are empty there and keep their fingerprint.
-- A JSON list keeps "empty" and "missing" apart and cannot be confused by any character in a value.
create or replace function app.activity_row_hash(l public.activity_log) returns text
language sql stable
set search_path = ''
as $$
  select encode(extensions.digest(jsonb_build_array(
    l.id, l.tenant_id, (extract(epoch from l.created_at) * 1000000)::bigint, l.created_by, l.actor_user_id,
    l.actor_kind, l.action, l.record_type, l.record_id, l.branch_id, l.old_values, l.new_values,
    host(l.ip_address), masklen(l.ip_address), l.via, l.actor_display_name, l.user_agent, l.ai_app)::text, 'sha256'), 'hex');
$$;
revoke execute on function app.activity_row_hash(public.activity_log) from public, anon, authenticated;

insert into app.job_expectations (job, max_gap) values
  ('homedesk-activity-chain-seal', '45 minutes'),
  ('homedesk-activity-chain-check', '26 hours');

CREATE OR REPLACE FUNCTION app.run_activity_chain_check()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid;
  v_res    public.activity_log_chain_checks;
  v_bad    integer := 0;
begin
  perform app.run_activity_chain_seal(50000);
  -- Also a company whose links are all gone: an earlier check knows it had some.
  for v_tenant in select c.tenant_id from public.activity_log_chain c
                  union select k.tenant_id from public.activity_log_chain_checks k where k.head_seq is not null loop
    v_res := app.activity_chain_check_tenant(v_tenant);
    if not v_res.is_ok then
      v_bad := v_bad + 1;
      perform app.note_job_failure('homedesk-activity-chain-check', 'tampered', v_tenant, v_res.problem, v_res.id::text);
      insert into public.activity_log (tenant_id, actor_kind, action, record_type, record_id, new_values)
      values (v_tenant, 'system', 'access.activity_log.chain_check_failed', 'activity_log_chain_checks', v_res.id,
              jsonb_build_object('problem', v_res.problem, 'first_bad_seq', v_res.first_bad_seq,
                                 'unchained_rows', v_res.unchained_rows));
    end if;
  end loop;
  -- A row put in late has been reported and written down above. It joins the chain now, so it is
  -- guarded too and the same row does not raise the alarm again every night (DL-5242). A changed or
  -- missing row keeps failing: that is never put right by itself.
  perform app.run_activity_chain_seal(50000, now(), null);
  return v_bad;
end;
$function$;
revoke execute on function app.run_activity_chain_check() from public, anon, authenticated;

select cron.schedule('homedesk-activity-chain-seal', '3-59/15 * * * *', $$select app.run_activity_chain_seal()$$);
-- 22:40 UTC = 4:10 AM in India, after the other night runs.
select cron.schedule('homedesk-activity-chain-check', '40 22 * * *', $$select app.run_activity_chain_check()$$);
