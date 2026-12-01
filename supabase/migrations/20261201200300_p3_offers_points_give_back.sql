-- Phase 3 step 7, review B1 of PR 73 (DL-1438): taking the urgent surcharge off a bill that was
-- already paid (partly) with loyalty points gives those points back at once, like a lowered invoice
-- or delivery fee does in the points step (PR 65, DL-1031). Points never leave as money.
--
-- The give-back rule (app.points_give_back_over) comes with the points step (PR 65, on main). It is
-- called directly, so a rename or a changed signature there fails loudly here instead of silently
-- stopping the give-back (re-review 2, S7). 99_offers_points.test.sql checks it.

create or replace function app.tg_urgent_surcharges_points() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  perform app.points_give_back_over(v_job, 'Urgent surcharge taken off: points given back', 'urgent:' || new.id::text);
  return null;
end;
$$;

-- Only a row that takes the mark off can lower the bill.
create trigger urgent_surcharges_points after insert on public.urgent_surcharges
  for each row when (not new.is_urgent)
  execute function app.tg_urgent_surcharges_points();

revoke execute on function app.tg_urgent_surcharges_points() from public, anon, authenticated;
grant execute on function app.tg_urgent_surcharges_points() to service_role;
