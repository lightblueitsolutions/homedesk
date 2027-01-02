-- Route batches know the day (DL-5950, findings of 27 December). An order asked for a later day stood
-- among today's without a word, and a batch could mix the two. Now it carries its day and comes after
-- the orders that go now, so a long list never pushes those out. An order whose cancellation waits for
-- an answer cannot leave, and is not offered. Changes no row.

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

select pg_temp.change_function('public.route_batch_candidates(uuid)',
$find$    select jsonb_agg(x order by x.created_at) from (
$find$,
$put$    select jsonb_agg(x order by x.later_day nulls first, x.created_at) from (
$put$);
select pg_temp.change_function('public.route_batch_candidates(uuid)',
$find$w.display_name as workspace_name, j.requested_window,
$find$,
$put$w.display_name as workspace_name, j.requested_window,
             case when j.requested_on > (now() at time zone ts.time_zone)::date then j.requested_on end as later_day,
$put$);
select pg_temp.change_function('public.route_batch_candidates(uuid)',
$find$      from public.jobs j
$find$,
$put$      from public.jobs j
      join public.tenant_settings ts on ts.tenant_id = j.tenant_id
$put$);
select pg_temp.change_function('public.route_batch_candidates(uuid)',
$find$j.completed_at is null and j.cancelled_at is null
      order by j.created_at
$find$,
$put$j.completed_at is null and j.cancelled_at is null
        and j.cancel_requested_at is null
      order by later_day nulls first, j.created_at
$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
