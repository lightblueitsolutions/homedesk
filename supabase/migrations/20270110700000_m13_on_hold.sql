-- Orders on hold (DL-5948, findings of 27 December). On hold was one more stage in the list, so the way
-- out depended on where the company had put it: an order held at Ready could only be "moved back" to
-- Started, with nobody on it. Now an order on hold keeps its place:
--   * it goes back to the stage it was held at, by whoever may move it (or the person on the road);
--   * every other rule counts from that stage: one step back for the branch manager, Verification that
--     is not skipped, a person and a transport before it leaves;
--   * putting an order on hold asks for the right to move it and a reason, never for the way in between;
--   * Dispatch on the phone and in a route batch takes the order off hold.
-- Changes no row.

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

-- The stage whose place an order has: its own, or for an order on hold the one it was held at. The newest
-- history row that went from another stage to On hold began the hold (a refused cancellation writes rows
-- from On hold to On hold; rows carry the time their change began, so a dispatch that got in between can
-- look newer). An order without such a row counts from New.
create function app.job_place(p_job public.jobs) returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_stage uuid;
begin
  if not exists (select 1 from public.workspace_stages s
                 where s.tenant_id = p_job.tenant_id and s.id = p_job.stage_id and s.tag = 'on_hold') then
    return p_job.stage_id;
  end if;
  select s.id into v_stage
  from public.job_stage_history h
  join public.workspace_stages s on s.tenant_id = h.tenant_id and s.id = h.from_stage_id
  join public.workspace_stages o on o.tenant_id = h.tenant_id and o.id = h.to_stage_id and o.tag = 'on_hold'
  where h.tenant_id = p_job.tenant_id and h.job_id = p_job.id
    and s.workspace_id = p_job.workspace_id and s.tag not in ('on_hold', 'completed', 'cancelled')
  order by h.created_at desc, h.id desc limit 1;
  if v_stage is null then
    select s.id into v_stage from public.workspace_stages s
    where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and s.tag = 'new'
    order by s.sort_order limit 1;
  end if;
  return coalesce(v_stage, p_job.stage_id);
end;
$$;
revoke all on function app.job_place(public.jobs) from public, anon;
grant execute on function app.job_place(public.jobs) to authenticated, service_role;

-- Where an order on hold goes back to: that stage, or when it is hidden since then the last one before it
-- that is used. Null: the order is not on hold.
create function app.job_held_from(p_job public.jobs) returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_place public.workspace_stages;
  v_back  uuid;
begin
  select * into v_place from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.id = app.job_place(p_job);
  if v_place.id is null or v_place.id = p_job.stage_id then
    return null;
  end if;
  if not v_place.is_hidden then
    return v_place.id;
  end if;
  select s.id into v_back from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and not s.is_hidden
    and s.tag not in ('on_hold', 'completed', 'cancelled') and s.sort_order <= v_place.sort_order
  order by s.sort_order desc limit 1;
  return v_back;
end;
$$;
revoke all on function app.job_held_from(public.jobs) from public, anon;
grant execute on function app.job_held_from(public.jobs) to authenticated, service_role;

-- ---------------------------------------------------------------- the move
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$  v_from      public.workspace_stages;
$find$,
$put$  v_from      public.workspace_stages;
  v_base      public.workspace_stages; -- where the rules count from: for an order on hold, the stage it was held at
  v_back      uuid;                     -- and where that order goes back to
$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$  v_from := app.jobs_stage(v_job.tenant_id, v_job.stage_id);
$find$,
$put$  v_from := app.jobs_stage(v_job.tenant_id, v_job.stage_id);
  v_base := app.jobs_stage(v_job.tenant_id, app.job_place(v_job));
  v_back := app.job_held_from(v_job);
$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$  if v_to.sort_order < v_from.sort_order then
    -- Back one step only, by the branch manager or the Owner (Phase 1 section 5.2).
$find$,
$put$  if v_to.tag = 'on_hold' or v_to.id = v_back then
    -- On hold and back again (DL-5948): the order keeps its place, so nothing of the way is asked.
    if not (v_scope = 'full' or (v_scope = 'own' and v_own) or (v_assigned and v_to.tag = 'in_progress')) then
      perform app.jobs_fail('not_allowed', 'You cannot move this job.', '42501');
    end if;
  elsif v_to.sort_order < v_base.sort_order then
    -- Back one step only, by the branch manager or the Owner (Phase 1 section 5.2).
$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$      and s.sort_order < v_from.sort_order
    order by$find$,
$put$      and s.sort_order < v_base.sort_order and s.tag <> 'on_hold'
    order by$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$v_verif.id is not null and v_from.sort_order < v_verif.sort_order$find$,
$put$v_verif.id is not null and v_base.sort_order < v_verif.sort_order$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$    if v_from.tag = 'verification' then
$find$,
$put$    if v_base.tag = 'verification' then
$put$);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$    elsif v_from.tag <> 'verification' then
$find$,
$put$    elsif v_base.tag <> 'verification' then
$put$);
-- What a step back clears counts from the same stage.
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$when v_from.tag = 'dispatched' and v_to.sort_order < v_from.sort_order then null$find$,
$put$when v_base.tag = 'dispatched' and v_to.tag <> 'on_hold' and v_to.sort_order < v_base.sort_order then null$put$, 2);
select pg_temp.change_function('public.move_job_stage(uuid,uuid,text)',
$find$when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null$find$,
$put$when v_base.tag = 'verification' and v_to.tag <> 'on_hold' and v_to.sort_order < v_base.sort_order then null$put$, 4);

-- ---------------------------------------------------------------- Dispatch on the phone and in a route batch
select pg_temp.change_function('app.field_dispatch(uuid,jsonb,text,boolean)',
$find$  v_from  integer;
$find$,
$put$  v_from  integer;
  v_held  uuid;
$put$);
select pg_temp.change_function('app.field_dispatch(uuid,jsonb,text,boolean)',
$find$    select s.sort_order into v_from from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
    if v_stage.id is not null and v_from < v_stage.sort_order then
$find$,
$put$    v_held := app.job_held_from(v_job);
    select s.sort_order into v_from from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.id = coalesce(v_held, v_job.stage_id);
    if v_held is not null and v_from > coalesce(v_stage.sort_order, -1) then
      -- Held after it had left: it goes on from where it was (DL-5948).
      perform public.move_job_stage(v_job.id, v_held, null);
    elsif v_stage.id is not null and (v_held is not null or v_from < v_stage.sort_order) then
$put$);

-- The phone offers "Start" from On hold as from the stage the order was held at.
select pg_temp.change_function('public.field_job(uuid)',
$find$               and (select s.sort_order from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id) < v_next.sort_order
$find$,
$put$               and (select case when v_tag = 'on_hold' then s.tag <> 'verification' and s.sort_order <= v_next.sort_order
                                else s.sort_order < v_next.sort_order end
                    from public.workspace_stages s
                    where s.tenant_id = v_job.tenant_id and s.id = coalesce(app.job_held_from(v_job), v_job.stage_id))
$put$);

select pg_temp.change_function('public.field_job(uuid)',
$find$v_tag is distinct from 'verification' and app.field_can_complete(v_job), false),$find$,
$put$v_tag is distinct from 'verification' and app.field_can_complete(v_job)
                  and not exists (select 1 from public.workspace_stages s where s.tenant_id = v_job.tenant_id
                                  and s.id = app.job_place(v_job) and s.tag = 'verification'), false),$put$);

-- ---------------------------------------------------------------- what others ask of the order's stage
-- Who may be on an order that left.
select pg_temp.change_function('public.set_job_dispatch(uuid,jsonb)',
$find$s.id = v_target.stage_id and s.sort_order >= d.sort_order$find$,
$put$s.id = app.job_place(v_target) and s.sort_order >= d.sort_order$put$);
-- The payment, the photo or file, and the photos of the checklist: asked when an order goes on, not when it
-- goes back to where it stood.
select pg_temp.change_function(x.f::regprocedure,
$find$s.tenant_id = old.tenant_id and s.id = old.stage_id;$find$,
$put$s.tenant_id = old.tenant_id and s.id = app.job_place(old);$put$)
from unnest(array['app.tg_jobs_payment_stage_required()', 'app.tg_jobs_order_upload_required()', 'app.tg_jobs_checklist_required()']) x (f);
-- The advance and the bill before an order leaves: not asked again of one that was held on the road.
select pg_temp.change_function(x.f::regprocedure,
$find$       from (select s.tag from public.job_stage_history h
             join public.workspace_stages s on s.tenant_id = h.tenant_id and s.id = h.from_stage_id
             where h.tenant_id = old.tenant_id and h.job_id = old.id and s.tag <> 'on_hold'
             order by h.created_at desc limit 1) hold_began
       where hold_began.tag in ('dispatched', 'in_progress')) then$find$,
$put$       from public.workspace_stages s
       where s.tenant_id = old.tenant_id and s.id = app.job_place(old) and s.tag in ('dispatched', 'in_progress')) then$put$)
from unnest(array['app.tg_jobs_advance_hold_dispatch()', 'app.tg_jobs_bill_before_dispatch()']) x (f);
-- The last photo or file that the order's stage needs is kept.
select pg_temp.change_function(x.f::regprocedure,
$find$s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;$find$,
$put$s.tenant_id = v_job.tenant_id and s.id = app.job_place(v_job);$put$)
from unnest(array['app.remove_order_upload(uuid,text)', 'app.field_extras_checklist_photo_remove(jsonb)', 'public.order_uploads(uuid)']) x (f);
-- Standing On hold is not having been at the stages before it in the list.
select pg_temp.change_function('app.checklist_applies(uuid,uuid,timestamptz,integer)',
$find$      and hs.sort_order >= p_item_sort)$find$,
$put$      and hs.sort_order >= p_item_sort and hs.tag <> 'on_hold')$put$);
-- The nightly close: Verification.
select pg_temp.change_function('app.auto_close_blocker(public.jobs)',
$find$  v_from := app.jobs_stage(p_job.tenant_id, p_job.stage_id);$find$,
$put$  v_from := app.jobs_stage(p_job.tenant_id, app.job_place(p_job));$put$);

-- ---------------------------------------------------------------- a trip: an order on hold stays, wherever On hold stands
select pg_temp.change_function('app.trip_order_state(public.jobs)',
$find$  if v_at.tag in ('dispatched', 'in_progress') or$find$,
$put$  if v_at.tag = 'on_hold' then
    return 'stays';
  end if;
  if v_at.tag in ('dispatched', 'in_progress') or$put$);

-- ---------------------------------------------------------------- the order page
select pg_temp.change_function('public.job_sheet(uuid)',
$find$    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
$find$,
$put$    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
    'held_from_stage_id', app.job_held_from(j),
$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
