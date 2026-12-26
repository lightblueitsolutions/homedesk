-- Delay alerts: each location's opening hours and each order's clock start are worked out once per search (DL-5742).
-- The database folded these two steps into the rest of the question and ran them again for every late order: with
-- 3,000 late orders the hours were worked out 6,000 times instead of 4. "Materialized" keeps each step on its own.
-- The rule itself, its answer and its rights are unchanged. No row is touched.
CREATE OR REPLACE FUNCTION app.delay_alert_due(p_now timestamp with time zone DEFAULT now())
 RETURNS TABLE(tenant_id uuid, job_id uuid, kind text, started_at timestamp with time zone, branch_id uuid, stage_id uuid, limit_minutes smallint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with open_jobs as (
    select j.*, s.tag, ts.time_zone, d.dispatch_within_minutes, d.complete_within_minutes
    from public.jobs j
    join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
    join public.tenant_settings ts on ts.tenant_id = j.tenant_id
    join public.delay_alert_settings d on d.tenant_id = j.tenant_id and d.workspace_id = j.workspace_id
    join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id and w.is_active
    join public.branches b on b.tenant_id = j.tenant_id and b.id = j.branch_id and b.is_active
    where j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
      and s.tag not in ('completed', 'cancelled')
      -- Bounded by when the clock can have started, never by when the job was entered (a job booked
      -- months ahead alerts on its day): 60 days is longer than the largest limit (2,880 open
      -- minutes) takes at even 48 open minutes a day (DL-514).
      and (   (j.dispatched_at is null and j.requested_on >= (p_now at time zone ts.time_zone)::date - 60)
           or j.dispatched_at > p_now - interval '60 days')
  ),
  late as materialized (
    -- Not dispatched: confirmed, at the customer's home, not deferred, due today or earlier; the clock
    -- starts when it entered New, or when its requested day began if that is later.
    select o.tenant_id, o.id as job_id, 'not_dispatched'::text as kind,
           greatest(app.delay_new_at(o.tenant_id, o.id, o.created_at),
                    coalesce((o.requested_on::timestamp at time zone o.time_zone), '-infinity'::timestamptz)) as started_at,
           o.branch_id, o.stage_id, o.dispatch_within_minutes as limit_minutes
    from open_jobs o
    where o.dispatched_at is null and o.is_at_customer_home and not o.is_deferred
      and o.tag in ('new', 'verification', 'ready', 'on_hold')
      and (o.requested_on is null or o.requested_on <= (p_now at time zone o.time_zone)::date)
    union all
    -- Not completed: the clock starts at dispatch.
    select o.tenant_id, o.id, 'not_completed', o.dispatched_at, o.branch_id, o.stage_id, o.complete_within_minutes
    from open_jobs o
    where o.dispatched_at is not null
  ),
  candidates as (
    select l.* from late l
    where l.started_at > p_now - interval '60 days'
      and l.started_at >= (select v.live_from from app.delay_alerts_live v)
      -- Open time is never more than wall time: only these can be late.
      and l.started_at <= p_now - make_interval(mins => l.limit_minutes)
      and not exists (select 1 from app.delay_alerts_sent a
                      where a.tenant_id = l.tenant_id and a.job_id = l.job_id and a.kind = l.kind
                        and a.started_at = l.started_at)
  ),
  cutoffs as materialized (
    select c.branch_id, c.limit_minutes, app.branch_open_cutoff(c.branch_id, p_now, c.limit_minutes::bigint * 60) as cut
    from (select distinct branch_id, limit_minutes from candidates) c
  )
  select c.tenant_id, c.job_id, c.kind, c.started_at, c.branch_id, c.stage_id, c.limit_minutes
  from candidates c
  join cutoffs k on k.branch_id = c.branch_id and k.limit_minutes = c.limit_minutes
  where k.cut is not null and c.started_at <= k.cut
$function$;
