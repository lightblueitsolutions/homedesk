-- M10, small repairs of the order page (DL-6414, DL-6415). No existing record is changed.
--
-- Functions are changed in their text as it stands, never from a copy; when a line is not found the
-- release stops.
set local lock_timeout = '5s';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'order page repairs: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- 1. Dispatch of a trip takes the orders of the trip in one fixed order, before anything else. Two people
--    who dispatch the same trip at the same second, each from another order of it, then wait for each other's
--    save instead of stopping it.
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', '  v_job := app.jobs_load(p_job_id);',
  '  perform 1 from public.jobs j
  where j.tenant_id = app.current_tenant_id()
    and (j.id = p_job_id or j.trip_id = (select o.trip_id from public.jobs o where o.tenant_id = app.current_tenant_id() and o.id = p_job_id))
  order by j.id for update;
  v_job := app.jobs_load(p_job_id);');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    for update', 'and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    order by j.id for update');

-- 2. A dispatch that is saved again tells only the people for whom something changed: who is new on the order,
--    and who changes between assigned and accompanying.
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'v_had_lead   uuid;', 'v_had_lead   uuid;
  v_were_on    text[];');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', '
    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id',
  '    select coalesce(array_agg(a.assignment_role || '' '' || a.staff_id), ''{}'') into v_were_on from public.job_assignments a
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null;

    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'where m <> v_caller.staff_id;',
  'where m <> v_caller.staff_id
      and not (case when m = v_assigned then ''assigned '' else ''accompanying '' end || m) = any (v_were_on);');

-- 3. The files of an order, for everybody who may see that order. Opening and adding such a file already asked
--    only that; the list on the order page also asked for "View customers", so it stayed empty for a role
--    without it. Files of a complaint and photos of a bill keep their own rules. The files stay closed
--    outside the order.
create function app.job_files(p_job_id uuid) returns setof public.attachments
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return query
    select a.* from public.attachments a
    join public.jobs j on j.tenant_id = a.tenant_id and j.id = a.job_id
    where a.tenant_id = app.current_tenant_id() and a.job_id = p_job_id and a.purpose not in ('complaint_photo', 'invoice_photo')
      and app.can_see_job(j.branch_id, j.id);
end;
$$;
revoke all on function app.job_files(uuid) from public, anon;
grant execute on function app.job_files(uuid) to authenticated, service_role;
comment on function app.job_files(uuid) is
  'The files of one order, for a person who may see that order: the same rule as opening one of them (DL-6415). Used by public.job_sheet.';
select pg_temp.swap('public.job_sheet(uuid)', 'from public.attachments a where a.tenant_id = j.tenant_id and a.job_id = j.id',
  'from (select r.* from public.attachments r where r.tenant_id = j.tenant_id and r.job_id = j.id
                             union select f.* from app.job_files(j.id) f) a where a.tenant_id = j.tenant_id and a.job_id = j.id');

drop function pg_temp.swap(regprocedure, text, text);
