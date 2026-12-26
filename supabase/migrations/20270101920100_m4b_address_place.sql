-- M4B, card TC-P22M4-23 (DL-5938). The order page is told how exact the place of its address is, as the field
-- page is, so "Open map" does not take the middle of a PIN code area for the address. No row changes.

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

select pg_temp.change_function('public.job_sheet(uuid)',
$find$'latitude', a.latitude, 'longitude', a.longitude)$find$,
$put$'latitude', a.latitude, 'longitude', a.longitude, 'location_source', a.location_source)$put$);

drop function pg_temp.change_function(regprocedure, text, text, integer);
