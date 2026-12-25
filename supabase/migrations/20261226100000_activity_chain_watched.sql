-- The two activity log jobs (standard 6.1 §10.2, DL-3506) are watched like every other job, and a
-- company whose log fails the daily tamper check is reported at once (DL-5220).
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
  for v_tenant in select distinct c.tenant_id from public.activity_log_chain c loop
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
  return v_bad;
end;
$function$;
revoke execute on function app.run_activity_chain_check() from public, anon, authenticated;
