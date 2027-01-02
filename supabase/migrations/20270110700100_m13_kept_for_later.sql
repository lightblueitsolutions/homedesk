-- "Kept for later" ends when the order goes on (DL-5949, findings of 27 December). It was never taken
-- off: an order that was ready, sent out or started still counted as kept for later, so nobody was told
-- that it was late and the nightly close passed it by. Now the first step out of New (On hold and back
-- is no step) ends it. What was agreed (reason, call-back day, offer) stays on the order. It counts for
-- the day it goes on, unless a later day was agreed, and is late from that moment on: else it would be
-- days late in the same minute.
-- Changes no row: an order that went on before this loses the mark with its next step and keeps its day.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$  set stage_id = v_to.id,
      stage_changed_at = now(),
$find$,
$put$  set stage_id = v_to.id,
      stage_changed_at = now(),
      is_deferred = is_deferred and v_to.tag in ('new', 'on_hold'),
      requested_on = case when is_deferred and v_base.tag = 'new' and v_to.tag not in ('new', 'on_hold')
                          then greatest(requested_on, app.tenant_today(tenant_id)) else requested_on end,
$put$);

-- When an order that was kept for later went on: the first time it came to a stage after New.
create function app.kept_until(p_tenant_id uuid, p_job_id uuid) returns timestamptz
language plpgsql stable
set search_path = ''
as $$
begin
  return (select min(h.created_at) from public.job_stage_history h
          join public.workspace_stages s on s.tenant_id = h.tenant_id and s.id = h.to_stage_id
          where h.tenant_id = p_tenant_id and h.job_id = p_job_id and s.tag not in ('new', 'on_hold'));
end;
$$;
revoke all on function app.kept_until(uuid, uuid) from public, anon, authenticated;

select pg_temp.change_function(x.f::regprocedure,
$find$greatest(app.delay_new_at(o.tenant_id, o.id, o.created_at),$find$,
$put$greatest(app.delay_new_at(o.tenant_id, o.id, o.created_at),
                    case when o.defer_reason is not null then app.kept_until(o.tenant_id, o.id) end,$put$)
from unnest(array['app.delay_alert_due(timestamptz)', 'app.delay_alert_next_due(timestamptz)']) x (f);

drop function pg_temp.change_function(regprocedure, text, text, integer);
