-- A recurring order whose last date was made has no next date any more (DL-6045). Until now "no next date" was read as
-- "from the first day", so the dates it had stood still for were looked at again.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void
language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception 'The text to replace in % is not there exactly once.', p_function;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap(p_function => 'app.recurring_point(uuid, date)',
  p_from => $x$from app.recurring_dates(v_plan, p_from, v_plan.ends_on) d$x$,
  p_to => $x$from app.recurring_dates(v_plan, coalesce(p_from, v_plan.ends_on + 1), v_plan.ends_on) d$x$);
drop function pg_temp.swap(regprocedure, text, text);
