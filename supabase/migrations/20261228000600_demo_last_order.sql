-- M2, card TC-P21M2-09 (DL-5420). The demo loader writes its orders straight into the table, so "Last
-- order" stayed empty on the customer list of a demo company. After each load the customers of that demo
-- company get the date of their newest order. Real companies are never touched: the loader only runs for a
-- company marked as a demo. Nothing else in the function changes.
create or replace function app.run_demo_refresh(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_t     record;
  v_count integer := 0;
begin
  -- Audit CON-05: the made-up day is loaded without the advance-hold check (transaction only).
  perform set_config('app.demo_loading', 'on', true);
  for v_t in
    select b.tenant_id, ts.time_zone from public.demo_sandboxes b
    join public.tenant_settings ts on ts.tenant_id = b.tenant_id
    where b.is_on and app.tenant_status(b.tenant_id) = 'active'
      and (p_now at time zone ts.time_zone)::time >= time '00:05'
      and not exists (select 1 from public.demo_refresh_days r
                      where r.tenant_id = b.tenant_id and r.business_date = (p_now at time zone ts.time_zone)::date)
  loop
    begin
      perform app.demo_refresh(v_t.tenant_id, p_now);
      update public.customers c set last_job_at = j.newest
      from (select o.customer_id, max(o.created_at) as newest from public.jobs o
            where o.tenant_id = v_t.tenant_id group by o.customer_id) j
      where c.tenant_id = v_t.tenant_id and c.id = j.customer_id and c.status = 'active'
        and (c.last_job_at is null or c.last_job_at < j.newest);
      v_count := v_count + 1;
    exception when others then
      -- One company's failure never stops another's; the next run tries again.
      raise warning 'Demo refresh failed for %: %', v_t.tenant_id, sqlerrm;
      perform app.note_job_failure('homedesk-demo-refresh', 'company', v_t.tenant_id, sqlstate, sqlerrm);
      update public.demo_sandboxes set last_run_at = p_now, last_error = left(sqlerrm, 300) where tenant_id = v_t.tenant_id;
    end;
  end loop;
  perform set_config('app.demo_loading', 'off', true);
  -- The refresh back-dates what it adds, so the every-minute run is told to look again in full.
  if v_count > 0 then
    update app.every_minute_state set pending_full_at = null, delay_full_at = null where id;
  end if;
  return v_count;
end;
$function$;
