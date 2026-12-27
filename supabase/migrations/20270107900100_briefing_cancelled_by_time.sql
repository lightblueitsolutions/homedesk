-- The morning briefing (DL-5749): yesterday's cancelled orders are found by their time first.
--
-- For each location the question went through every cancelled order there ever was, asked of each whether it was only a
-- lead that went cold, and looked at the day last. That was over half of the briefing's time on Home, and it grew with
-- every cancelled order. The day is now asked first. The rule and the counts are unchanged. No row is touched.
CREATE OR REPLACE FUNCTION app.briefing_orders(p_tenant_id uuid, p_branch_ids uuid[], p_day date)
 RETURNS TABLE(branch_id uuid, completed bigint, late bigint, cancelled bigint, planned bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with t as (
    select (p_day - 1)::timestamp at time zone ts.time_zone as from_at, p_day::timestamp at time zone ts.time_zone as to_at
    from public.tenant_settings ts where ts.tenant_id = p_tenant_id)
  select b.id,
    (select count(*) from app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id
       and o.is_completed and o.completed_at >= (select t.from_at from t) and o.completed_at < (select t.to_at from t)),
    (select count(distinct a.job_id) from t, app.delay_alerts_sent a join app.fig_orders o on o.tenant_id = a.tenant_id and o.job_id = a.job_id
       where a.tenant_id = p_tenant_id and a.branch_id = b.id and o.branch_id = b.id and a.started_at >= t.from_at and a.started_at < t.to_at),
    (select count(*) from app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id
       and o.cancelled_at >= (select t.from_at from t) and o.cancelled_at < (select t.to_at from t)),
    (select count(*) from app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id and o.is_open and o.due_on = p_day)
  from unnest(p_branch_ids) b(id)
$function$;
