-- Today, "Out now" (DL-6413): orders that have left are listed as well as orders being done.
-- The list asked for the "In progress" stage only, so an order in a "Dispatched" stage (the driver
-- has it and is on the way) was missing from the list and from the map. Nothing else changes: the
-- same people see the list, for the same locations, and at most 200 orders are listed.
--
-- The change is made to the text of the function as it stands, never from a copy.
set local lock_timeout = '5s';

do $$
declare
  v_def  text := pg_get_functiondef('public.today_board(uuid)'::regprocedure);
  v_from text := 's.tag = ''in_progress''';
begin
  if (length(v_def) - length(replace(v_def, v_from, ''))) / length(v_from) <> 1 then
    raise exception 'today_board: the "Out now" stage rule was not found once';
  end if;
  execute replace(v_def, v_from, 's.tag in (''in_progress'', ''dispatched'')');
end;
$$;
