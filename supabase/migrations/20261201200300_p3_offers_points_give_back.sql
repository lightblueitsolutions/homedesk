-- Phase 3 step 7, review B1 of PR 73 (DL-1438): taking the urgent surcharge off a bill that was
-- already paid (partly) with loyalty points gives those points back at once, like a lowered invoice
-- or delivery fee does in the points step (PR 65, DL-1031). Points never leave as money.
--
-- The give-back rule (app.points_give_back_over) comes with the points step. This trigger calls it
-- only when it exists, so the two pieces of work can reach main in either order; once both are on
-- main it always runs. 99_offers_points.test.sql checks it whenever the points step is present.

create or replace function app.tg_urgent_surcharges_points() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  if to_regprocedure('app.points_give_back_over(public.jobs, text, text)') is null then
    return null;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  execute 'select app.points_give_back_over($1, $2, $3)'
    using v_job, 'Urgent surcharge taken off: points given back', 'urgent:' || new.id::text;
  return null;
end;
$$;

-- Only a row that takes the mark off can lower the bill.
create trigger urgent_surcharges_points after insert on public.urgent_surcharges
  for each row when (not new.is_urgent)
  execute function app.tg_urgent_surcharges_points();

revoke execute on function app.tg_urgent_surcharges_points() from public, anon, authenticated;
grant execute on function app.tg_urgent_surcharges_points() to service_role;
