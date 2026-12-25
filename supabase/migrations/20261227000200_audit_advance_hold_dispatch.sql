-- Audit CON-05 (DL-5340, Ibrahim's recommended answer of 25 Dec 2026): an order marked "Advance"
-- could leave before its advance was paid (DL-859). Each workspace now has a switch, off by
-- default, "Hold dispatch until the advance is paid". With it on, an advance order cannot move to
-- a Dispatched or In progress stage (dispatch, or field Start without dispatch, DL-088) until money
-- has been recorded on its bill. Completing an order is never held: the collect window takes the
-- payment in the same save (DL-858). Moves back, to On hold, to New and to Cancelled are never held.
-- Only the Owner (or the Super admin) changes the switch, like the other payment rules of a
-- workspace (DL-1905). Built as separate triggers; of the earlier functions only app.run_demo_refresh is
-- redefined, to mark its own transaction (last section).

alter table public.workspaces
  add column is_advance_hold_dispatch boolean not null default false;

comment on column public.workspaces.is_advance_hold_dispatch is
  'On: an advance order of this workspace cannot be dispatched or started until money is recorded on its bill. Off (default): it can (DL-859, DL-5340). Owner only.';

-- Not security definer: app.is_untrusted() must see the person's own role (as the other guards do).
create or replace function app.tg_workspaces_advance_hold_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and not coalesce(app.is_owner() or app.is_super_admin(), false)
     and ((tg_op = 'INSERT' and new.is_advance_hold_dispatch)
          or (tg_op = 'UPDATE' and new.is_advance_hold_dispatch is distinct from old.is_advance_hold_dispatch)) then
    raise exception 'Only the Owner can change the payment and job rules of a workspace.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger workspaces_advance_hold_guard before insert or update on public.workspaces
  for each row execute function app.tg_workspaces_advance_hold_guard();

create or replace function app.tg_jobs_advance_hold_dispatch() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_to_tag   text;
  v_from_tag text;
begin
  if new.stage_id is null or new.stage_id is not distinct from old.stage_id or new.cancelled_at is not null then
    return new;
  end if;
  -- The daily demo loader (app.run_demo_refresh, run by the scheduler; the data API gives a signed-in person
  -- no way to set this flag) builds a made-up day
  -- that already includes orders out on the road; it is not held.
  if coalesce(current_setting('app.demo_loading', true), '') = 'on' then
    return new;
  end if;
  select s.tag into v_to_tag from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_to_tag is null or v_to_tag not in ('dispatched', 'in_progress') then
    return new;
  end if;
  select s.tag into v_from_tag from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
  -- Already out of the door (Dispatched to In progress, or back and forth between them): not held again.
  if v_from_tag in ('dispatched', 'in_progress') then
    return new;
  end if;
  -- Put On hold while it was out, and now resuming: not held again. The stage history decides, not
  -- dispatched_at or started_at: started_at is never cleared, so an order brought back to Ready would
  -- slip through. An order brought back to Ready or New is checked again when it next leaves.
  if v_from_tag = 'on_hold' and exists (
       -- The last row that left a stage other than On hold is the one that began this hold; a refused
       -- cancellation or a move between two On hold stages writes rows from On hold to On hold.
       select 1
       from (select s.tag from public.job_stage_history h
             join public.workspace_stages s on s.tenant_id = h.tenant_id and s.id = h.from_stage_id
             where h.tenant_id = old.tenant_id and h.job_id = old.id and s.tag <> 'on_hold'
             order by h.created_at desc limit 1) hold_began
       where hold_began.tag in ('dispatched', 'in_progress')) then
    return new;
  end if;
  if not coalesce((select w.is_advance_hold_dispatch from public.workspaces w
                   where w.tenant_id = new.tenant_id and w.id = new.workspace_id), false) then
    return new;
  end if;
  if not app.money_job_is_advance(new) then
    return new;
  end if;
  if coalesce((select t.paid_amount from app.money_bill_totals(new.tenant_id, app.money_bill_id(new)) t), 0) > 0 then
    return new;
  end if;
  perform app.jobs_fail('advance_unpaid', 'Take the advance before this order leaves.');
  return new;
end;
$$;

create trigger jobs_advance_hold_dispatch before update of stage_id on public.jobs
  for each row execute function app.tg_jobs_advance_hold_dispatch();

revoke execute on function app.tg_workspaces_advance_hold_guard(), app.tg_jobs_advance_hold_dispatch()
from public, anon, authenticated;


-- The scheduled demo loader marks its own transaction so the hold above lets its made-up orders
-- leave. Copied from 20261226000000_job_health.sql; only the two set_config lines are new.
CREATE OR REPLACE FUNCTION app.run_demo_refresh(p_now timestamp with time zone DEFAULT now())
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
