-- M2, card TC-P21M2-04 (DL-5415). The customer's tracking page printed "Last updated" in the time
-- zone of the phone that opened it. It now follows the branch that sends the order: its own time
-- zone and clock when it has them, else the company's. The page gets only those two values, and only
-- while it shows an order on its way. Nothing else in the answer changes, and no row is touched.
create or replace function public.tracking_page(p_token text, p_ip inet default null, p_count_map boolean default false)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  if p_token ~ '^[A-Za-z0-9_-]{22,64}$' and app.tenant_paused(
       (select l.tenant_id from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256'))) then
    return jsonb_build_object('state', 'not_found');
  end if;
  v := app.p4_tracking_page_inner(p_token, p_ip, p_count_map);
  if v ->> 'state' in ('live', 'waiting') then
    v := v || coalesce(
      (select jsonb_build_object(
                'time_zone', coalesce(case when b.uses_own_format then b.override_time_zone end, s.time_zone),
                'time_format', coalesce(case when b.uses_own_format then b.override_time_format end, s.time_format))
       from public.tracking_links l
       join public.jobs j on j.tenant_id = l.tenant_id and j.id = l.job_id
       join public.branches b on b.tenant_id = j.tenant_id and b.id = j.branch_id
       join public.tenant_settings s on s.tenant_id = j.tenant_id
       where l.token_hash = extensions.digest(p_token, 'sha256')), '{}'::jsonb);
  end if;
  return v;
end;
$$;
