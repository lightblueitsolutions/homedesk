-- Slow-clicks audit, step 9: one every-minute database run instead of three (DL-2832).
--
-- Before: four pg_cron jobs ran every minute (pending lead auto-cancel, pending lead reminders,
-- delay alerts, and the day-end auto-close of orders added by PR 129). Each one starts its own
-- database connection, which loads the catalogue afresh, and together they took 91% of all
-- database time on the sandbox while doing nothing most minutes.
-- Now: one job, one connection, and each run is skipped when nothing could be due:
--   * the two pending lead runs only when an uncancelled pending lead exists;
--   * the delay alert run only when an open order exists;
--   * the auto-close run only when some company has auto-close switched on.
-- The four run functions themselves are unchanged (same 200 ms lock wait, same per-job steps,
-- same rows written), and the order is the old intent: cancel first, then remind, then alerts, then
-- auto-close.
-- If one run fails, the others still run; the failure goes to the database log as a warning.

create or replace function app.run_every_minute(p_now timestamptz default now()) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_out jsonb := '{}'::jsonb;
begin
  if exists (select 1 from public.jobs j where j.is_pending_lead and j.cancelled_at is null) then
    begin
      v_out := v_out || jsonb_build_object('auto_cancel', app.run_pending_lead_auto_cancel(p_now));
    exception when others then
      raise warning 'run_pending_lead_auto_cancel failed: % (%)', sqlerrm, sqlstate;
    end;
    begin
      v_out := v_out || jsonb_build_object('reminders', app.run_pending_lead_reminders(p_now));
    exception when others then
      raise warning 'run_pending_lead_reminders failed: % (%)', sqlerrm, sqlstate;
    end;
  end if;
  if exists (select 1 from public.jobs j
             where j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead) then
    begin
      v_out := v_out || jsonb_build_object('delay_alerts', app.run_delay_alerts(p_now));
    exception when others then
      raise warning 'run_delay_alerts failed: % (%)', sqlerrm, sqlstate;
    end;
  end if;
  -- Day-end auto-close of orders (DL-2520, PR 129): only while some company has it switched on.
  if exists (select 1 from public.tenant_settings ts where ts.is_auto_close_on) then
    begin
      v_out := v_out || jsonb_build_object('auto_close', app.run_order_auto_close(p_now));
    exception when others then
      raise warning 'run_order_auto_close failed: % (%)', sqlerrm, sqlstate;
    end;
  end if;
  return v_out;
end;
$$;

comment on function app.run_every_minute(timestamptz) is
  'Every minute (pg_cron homedesk-every-minute): pending lead auto-cancel, pending lead reminders, delay alerts and the day-end auto-close of orders in one connection, each skipped when nothing could be due (DL-2832).';

revoke execute on function app.run_every_minute(timestamptz) from public, anon, authenticated;

-- Swap the four schedules for the one.
select cron.unschedule(j.jobname)
from cron.job j
where j.jobname in ('homedesk-pending-lead-auto-cancel', 'homedesk-pending-lead-reminders', 'homedesk-delay-alerts',
                    'homedesk-order-auto-close');

select cron.schedule('homedesk-every-minute', '* * * * *', $$select app.run_every_minute()$$);
